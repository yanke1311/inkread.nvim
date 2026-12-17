local root = assert((vim.env.XDG_DATA_HOME or ""):match("^(.*/inkread%.[%w]+)/data$"))
assert(vim.env.XDG_STATE_HOME == root .. "/state")
vim.env.XDG_DATA_HOME = root .. "/cookie-data"
vim.opt.runtimepath:prepend(".")
local s = require("inkread.weread.session")
local client = require("inkread.weread.client")
local fixtures = vim.json.decode(table.concat(vim.fn.readfile("tests/shards.json"), "\n"))
vim.fn.mkdir(vim.fs.dirname(s.path), "p", 448)
vim.fn.writefile({ '{"api_key":"fake","cookie":"wr_vid=123; wr_skey=old; wr_rt=mock%2B; extra=1"}' }, s.path)
local initial = s.load()
local owner, key = client.account()
local raw, changes = s.response(
  "HTTP/2 103\r\nSet-Cookie: fake=invalid\r\n\r\nHTTP/2 200\r\nsEt-CoOkIe: wr_skey=next==; Path=/; Secure; HttpOnly\r\nSet-Cookie: extra=deleted; Max-Age=0\r\nSet-Cookie: bad=1; Domain=outside.invalid\r\n\r\nbody"
)
assert(raw == "body" and s.update(initial, changes))
assert(s.load().cookie == "wr_rt=mock%2B; wr_skey=next==; wr_vid=123")
assert(vim.fn.getfperm(s.path) == "rw-------")
assert(select(2, client.account()) == key)
assert(s.update(initial, { wr_skey = "stale", wr_ql = "0" }))
assert(s.load().cookie:find("wr_skey=next==", 1, true) and s.load().cookie:find("wr_ql=0", 1, true))
assert(not s.update(s.load(), { wr_vid = "987", wr_skey = "other" }))
local requests, renewals = 0, 0
local writes = 0
local held
local mode = "renew"
vim.system = function(args, opts, done)
  local url = args[#args]
  assert(not table.concat(args, " "):find("mock", 1, true))
  assert(vim.tbl_contains(args, "--include"))
  requests = requests + 1
  local response
  if url:find("/reader/", 1, true) then
    if (mode == "deleted" or mode == "expired") and opts.stdin:find("wr_skey=next", 1, true) then
      done({
        code = 0,
        stdout = "HTTP/2 200\r\nSet-Cookie: wr_vid=; Path=/\r\nSet-Cookie: wr_skey=; Max-Age=0\r\n\r\nexpired",
      })
      return {}
    end
    if mode == "hold" then
      held = done
      return {}
    end
    response = '{"psvts":"test","token":"mock"}'
  elseif url:find("/web/book/read", 1, true) then
    if opts.stdin:find("sg", 1, true) then
      writes = writes + 1
      response = '{"errCode":-2012}'
    else
      response = '{"succ":1}'
    end
  elseif url:find("/login/renewal", 1, true) then
    renewals = renewals + 1
    if mode == "expired" then
      done({ code = 0, stdout = "HTTP/2 200\r\nSet-Cookie: wr_skey=; Path=/\r\n\r\nexpired" })
      return {}
    end
    if mode == "reject" then
      done({ code = 0, stdout = 'HTTP/2 200\r\nSet-Cookie: wr_skey=bad\r\n\r\n{"succ":0}' })
      return {}
    end
    assert(opts.stdin:find("wr_rt=mock%2B", 1, true))
    response = 'Set-Cookie: wr_skey=renewed; Path=/\r\nSet-Cookie: wr_rt=mock2; Path=/\r\n\r\n{"succ":1}'
    done({ code = 0, stdout = "HTTP/2 200\r\n" .. response })
    return {}
  else
    local part = url:match("chapter/([et]_%d)$")
    local index = assert(({ e_0 = 1, e_1 = 2, e_3 = 3 })[part])
    if mode == "reject" or (mode == "renew" and index > 1 and not opts.stdin:find("wr_skey=renewed", 1, true)) then
      done({ code = 0, stdout = index == 2 and "HTTP/2 401\r\n\r\n" or 'HTTP/2 200\r\n\r\n{"errCode":-2012}' })
      return {}
    end
    response = fixtures.xhtml.shards[index]
  end
  done({ code = 0, stdout = "HTTP/2 200\r\n\r\n" .. response })
  return {}
end
local result, problem
local function read()
  result, problem = nil, nil
  client.chapter("a", "b", function(err, rows)
    result, problem = rows, err
  end)
end
local original = vim.fn.readfile(s.path)
mode = "expired"
read()
assert(vim.wait(1000, function()
  return problem ~= nil
end, 5))
assert(problem:find(":InkreadLogin", 1, true) and requests == 2 and renewals == 1)
assert(vim.deep_equal(original, vim.fn.readfile(s.path)))
requests, renewals = 0, 0
mode = "deleted"
read()
assert(vim.wait(1000, function()
  return result or problem
end, 5))
assert(result and #result == 2 and renewals == 1 and requests == 6, problem)
assert(s.load().identity == key)
vim.fn.writefile(original, s.path)
mode, requests, renewals = "renew", 0, 0
read()
assert(vim.wait(1000, function()
  return result or problem
end, 5))
assert(result and #result == 2 and renewals == 1 and requests == 7)
assert(s.load().cookie:find("wr_rt=mock2", 1, true))
assert(select(2, client.account()) == key)
local stored = vim.fn.readfile(s.path)
local save = s.save
s.save = function()
  return false
end
assert(not s.update(s.load(), { wr_skey = "failed" }))
s.save = save
mode = "reject"
read()
assert(vim.wait(1000, function()
  return problem ~= nil
end, 5))
assert(renewals == 2 and vim.deep_equal(stored, vim.fn.readfile(s.path)))
local outcome
client.report(
  {
    id = "a",
    toc = { { id = "b", words = 100, idx = 1 } },
    index = 1,
    lines = { "demo" },
    view = { lnum = 1 },
    map = {
      size = 4,
    },
  },
  0,
  12,
  function(send)
    send(function()
      return true
    end, function() end)
  end,
  function(_, _, kind)
    outcome = kind
  end
)
assert(vim.wait(1000, function()
  return outcome ~= nil
end, 5))
assert(outcome == "rejected" and writes == 1 and renewals == 3)
assert(vim.deep_equal(stored, vim.fn.readfile(s.path)))
mode = "hold"
read()
assert(held)
assert(s.save("fake", { wr_vid = "123", wr_skey = "rescan" }))
assert(select(2, client.account()) ~= key)
held({ code = 0, stdout = 'HTTP/2 200\r\nSet-Cookie: wr_skey=late\r\n\r\n{"psvts":"test"}' })
assert(vim.wait(1000, function()
  return problem ~= nil
end, 5))
assert(s.load().cookie == "wr_skey=rescan; wr_vid=123")
-- 兼容文件始终只读，新值只在本进程中生效。
assert(vim.uv.fs_rename(s.path, s.path .. ".test"))
local dir = vim.fs.dirname(s.jar)
vim.fn.mkdir(dir, "p", 448)
vim.fn.writefile({ '{"api_key":"fake","account":{"user_vid":"123"}}' }, dir .. "/credentials.json")
local jar =
  { "#HttpOnly_.weread.qq.com\tTRUE\t/\tTRUE\t0\twr_vid\t123", ".weread.qq.com\tTRUE\t/\tTRUE\t0\twr_skey\toriginal" }
vim.fn.writefile(jar, s.jar)
assert(s.update(s.load(), { wr_skey = "memory" }))
assert(s.load().cookie == "wr_skey=memory; wr_vid=123")
assert(vim.deep_equal(jar, vim.fn.readfile(s.jar)) and not s.load().own)
print("cookie rotation OK")
