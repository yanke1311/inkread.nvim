local root = assert((vim.env.XDG_DATA_HOME or ""):match("^(.*/inkread%.[%w]+)/data$"))
assert(vim.env.XDG_STATE_HOME == root .. "/state")
vim.env.XDG_DATA_HOME = root .. "/sync-data"
vim.env.XDG_STATE_HOME = root .. "/sync-state"
vim.opt.rtp:prepend(".")
local fixtures = vim.json.decode(table.concat(vim.fn.readfile("tests/shards.json"), "\n"))
local api = vim.api
local r = require("inkread")
local t = 100
local hr = vim.uv.hrtime
vim.uv.hrtime = function()
  return t * 1e9
end
local auth = vim.fn.stdpath("data") .. "/inkread/session.json"
vim.fn.mkdir(vim.fs.dirname(auth), "p", 448)
vim.fn.writefile({ '{"api_key":"offline","cookie":"wr_vid=123; wr_skey=mock"}' }, auth)
assert(require("inkread.weread.client").account() == "weread:123")
local first = vim.fn.strchars(fixtures.xhtml.plain:match("^(.-)山间"))
local remote = { chapterUid = 42, chapterOffset = first, updateTime = os.time() - 30 }
local writes, reads, notices = 0, 0, {}
local enters = 0
local sent
vim.notify = function(msg)
  notices[#notices + 1] = msg
end
local outcome, hold, release = "ok", false, nil
local rotation = 0
local expected = "mock"
local _, login_id = require("inkread.weread.client").account()
vim.system = function(args, opts, cb)
  local url = args[#args]
  local data = opts.stdin:match('data%-binary = "(.-)"\n')
  local body = data and vim.json.decode((data:gsub('\\"', '"'):gsub("\\\\", "\\")))
  local raw
  local function rotate(response)
    rotation = rotation + 1
    expected = "mock-" .. rotation
    return "HTTP/2 200\r\nSet-Cookie: wr_skey=" .. expected .. "; Path=/; Secure; HttpOnly\r\n\r\n" .. response
  end
  if url:find("/web/", 1, true) and not opts.stdin:find("wr_skey=" .. expected, 1, true) then
    cb({ code = 0, stdout = "{}" })
    return {}
  end
  if url:find("gateway", 1, true) then
    assert(not opts.stdin:find("wr_skey", 1, true))
    if body.api_name == "/book/getprogress" then
      reads = reads + 1
      assert(body.bookId == "123" and opts.stdin:find("Bearer offline", 1, true))
      raw = vim.json.encode({ book = remote })
    else
      assert(body.api_name == "/book/chapterinfo")
      raw = '{"chapters":[{"chapterUid":42,"chapterIdx":9,"wordCount":55,"title":"测试"}]}'
    end
  elseif url:find("/web/reader/", 1, true) then
    raw = rotate('{"psvts":"mock","token":"test-token"}')
  elseif url:find("/web/book/read", 1, true) then
    if not body.sg then
      assert(body.rt == nil and body.ts == nil and body.rn == nil and body.co and body.s)
      enters = enters + 1
      raw = outcome == "enter_failed" and '{"errCode":-1}' or '{"succ":1}'
      if outcome ~= "enter_failed" then
        remote.chapterOffset = body.co
      end
    else
      writes = writes + 1
      sent = body
      raw = outcome == "unknown" and "{}" or outcome == "rejected" and '{"errCode":-1}' or '{"succ":1}'
    end
    raw = rotate(raw)
  else
    local part = assert(({ e_0 = 1, e_1 = 2, e_3 = 3 })[url:match("chapter/(.*)$")])
    raw = fixtures.xhtml.shards[part]
  end
  if hold and url:find("gateway", 1, true) then
    release = function()
      cb({ code = 0, stdout = raw })
    end
  else
    cb({ code = 0, stdout = raw })
  end
  return {}
end
local function wait(fn)
  assert(vim.wait(2000, fn, 5))
end
local function move(row, col)
  api.nvim_win_set_cursor(0, { row, col })
  api.nvim_exec_autocmds("CursorMoved", {})
end
r.setup(nil, { sync = false })
r.open("123")
wait(r.visible)
assert(select(2, require("inkread.weread.client").account()) == login_id)
move(2, 0)
r.sync()
assert(writes == 0)
r.hide()
r.setup()
r.open("123")
wait(r.visible)
r.sync()
assert(writes == 0 and reads == 2)
move(1, 0)
t = t + 5
api.nvim_exec_autocmds("FocusLost", {})
t = t + 100
api.nvim_exec_autocmds("FocusGained", {})
move(2, 3)
t = t + 4
r.directory()
t = t + 70
r.directory()
move(2, 6)
t = t + 3
r.sync()
r.sync()
wait(function()
  return writes == 1 and notices[#notices] == "进度已发送"
end)
assert(sent.rt == 12 and sent.ci == 9 and sent.co == vim.fn.strchars(fixtures.xhtml.plain:match("^(.-)松林")))
assert(enters == 1, "首次时长上报前缺少进入阅读握手")
assert(sent.sg == vim.fn.sha256(tostring(sent.ts) .. sent.rn .. "test-token"))
assert(type(sent.s) == "string" and sent.ts >= sent.ct * 1000 and sent.ts < sent.ct * 1000 + 1000)
t = t + 40
r.sync()
assert(writes == 1)
move(2, 0)
remote.chapterOffset = 888
remote.updateTime = os.time() + 1
r.sync()
wait(function()
  return notices[#notices]:find("云端位置")
end)
assert(writes == 1)
r.hide()
remote.updateTime = os.time() - 30
remote.chapterOffset = first
r.open("123")
wait(r.visible)
move(1, 0)
move(2, 0)
hold = true
t = t + 7
r.hide()
wait(function()
  return release ~= nil
end)
hold = false
outcome = "unknown"
release()
wait(function()
  return writes == 2 and notices[#notices]:find("未确认")
end)
assert(sent.rt == 7)
r.show()
t = t + 100
r.sync()
vim.wait(25)
assert(writes == 2, "失败后不得重发")
r.hide()
local function read_and_quit(seconds)
  r.show()
  move(1, 0)
  move(2, 3)
  t = t + seconds
  api.nvim_feedkeys("q", "x", false)
  assert(not r.visible())
end
outcome = "enter_failed"
read_and_quit(4)
wait(function()
  return notices[#notices]:find("进入阅读未获确认")
end)
assert(writes == 2)
outcome = "rejected"
read_and_quit(5)
wait(function()
  return notices[#notices]:find("服务端拒绝上报")
end)
assert(writes == 3 and sent.rt == 9)
outcome = "ok"
read_and_quit(6)
wait(function()
  return writes == 4
end)
assert(sent.rt == 15, "只有明确未计入的时长才可重新提交")
vim.wait(25)
r.sync_status()
assert(notices[#notices]:find("服务端已应答"))
-- 以虚拟时钟触发自动同步，网络完全由本地回调替代。
local clock = os.time
os.time = function()
  return 1700000000 + math.floor(t)
end
local defer = vim.defer_fn
local timer
vim.defer_fn = function(fn, ms)
  if ms ~= 60000 then
    return defer(fn, ms)
  end
  timer = fn
  return {
    stop = function()
      timer = nil
    end,
    close = function() end,
  }
end
local owner = "a"
local events = {}
local cloud
local p = {
  account = function()
    return owner
  end,
  toc = function(_, cb)
    cb(nil, { { id = "1", title = "第一章" }, { id = "2", title = "第二章" } })
  end,
  progress = function(_, cb)
    cb(nil, cloud)
  end,
  chapter = function(_, _, cb)
    cb(nil, require("inkread.weread.decoder").lines("<p>第一段</p><p>第二段</p>", true))
  end,
  report = function(page, off, seconds, preflight, done)
    preflight(function()
      table.insert(events, { page.index, seconds })
      cloud = { chapter = page.toc[page.index].id, offset = off, time = os.time() - 1 }
      done(true)
    end)
  end,
}
r.setup(p)
r.open("fake")
assert(not timer and #events == 0)
move(2, 0)
t = t + 60
timer()
assert(vim.deep_equal(events, { { 1, 60 } }))
timer = nil
t = t + 100
move(1, 0)
t = t + 8
r.turn(1)
assert(vim.deep_equal(events[2], { 1, 8 }) and not timer)
move(2, 0)
t = t + 6
r.hide()
assert(vim.deep_equal(events[3], { 2, 6 }) and not timer)
r.show()
move(1, 0)
t = t + 9
api.nvim_exec_autocmds("VimLeavePre", {})
assert(vim.deep_equal(events[4], { 2, 9 }))
r.hide()
assert(#events == 4)
r.show()
move(2, 0)
owner = "b"
r.hide()
assert(#events == 4)
local complete
local function report(page, off, seconds, preflight, done)
  preflight(function()
    table.insert(events, { page.index, seconds })
    local acknowledged = page.changed - 1
    complete = function()
      cloud = { chapter = page.toc[page.index].id, offset = off, time = acknowledged }
      done(true)
    end
  end)
end
p.report = report
cloud = nil
r.open("queued")
move(2, 0)
t = t + 3
r.turn(1)
move(2, 0)
t = t + 4
r.hide()
assert(#events == 5 and vim.deep_equal(events[5], { 1, 3 }))
complete()
assert(#events == 6 and vim.deep_equal(events[6], { 2, 4 }))
complete()
assert(#events == 6)
vim.defer_fn = defer
os.time = clock
vim.uv.hrtime = hr
print("sync mock OK")
