local root = assert((vim.env.XDG_DATA_HOME or ""):match("^(.*/inkread%.[%w]+)/data$"))
assert(vim.env.XDG_STATE_HOME == root .. "/state", "请在独立的临时目录中测试")
vim.opt.runtimepath:prepend(".")
local fixtures = vim.json.decode(table.concat(vim.fn.readfile("tests/shards.json"), "\n"))
local decode = require("inkread.weread.decoder").decode
local markup =
  [[<?xml version="1.0"?><!DOCTYPE html><html><head><style>p {}</style></head><body>甲<br/>乙</body></html>]]
assert(vim.deep_equal(require("inkread.weread.decoder").lines(markup, true), { "甲", "乙" }))
local lines = require("inkread.weread.decoder").lines
local mixed, image_only = lines("<p>序言<img src='example'/></p>", true)
assert(not image_only and mixed[1] == "序言")
local blank, placeholder = lines("<head><img/></head><p> </p>", true)
assert(not placeholder and #blank == 0)
for _, fixture in pairs(fixtures) do
  assert(decode(fixture.shards) == fixture.plain)
end
local md5 = require("inkread.weread.md5")
assert(md5("") == "d41d8cd98f00b204e9800998ecf8427e")
assert(md5("abc") == "900150983cd24fb0d6963f7d28e17f72")
local clock, random = os.time, math.random
os.time = function()
  return 1712345678
end
math.random = function()
  return 27
end
local page, params = require("inkread.weread.protocol").session("123", "42")
assert(page == "https://weread.qq.com/web/reader/2023270027b202cb962a56fka1d32a6022aa1d0c6e83eb4")
assert(params("test", true).s == "57391422" and params("test", false).s == "57391222")
os.time, math.random = clock, random
local calls, notices = {}, {}
local scenario = "epub"
local selected = {}
local delayed
vim.notify = function(message)
  table.insert(notices, message)
end
local read = vim.fn.readfile
vim.fn.readfile = function(path)
  assert(path == vim.fn.stdpath("data") .. "/weread/credentials.json")
  return { '{"api_key":"offline-only"}' }
end
vim.system = function(args, opts, done)
  local url = args[#args]
  assert(not table.concat(args, " "):find("offline-only", 1, true))
  table.insert(calls, url)
  local result
  if url == "https://i.weread.qq.com/api/agent/gateway" then
    assert(opts.stdin:find("offline-only", 1, true))
    assert(opts.stdin:find("1.0.7", 1, true))
    if opts.stdin:find("/shelf/sync", 1, true) then
      result = '{"upgrade_info":{},"books":[{"bookId":123,"title":"书"}]}'
      if scenario == "sort" then
        result = vim.json.encode({
          books = {
            { bookId = 1, title = "缺失", isTop = 1 },
            { bookId = 2, title = "同一", readUpdateTime = "9" },
            { bookId = 3, title = "最近", readUpdateTime = 100 },
            { bookId = 4, title = "无效", readUpdateTime = "bad" },
            { bookId = 5, title = "同二", readUpdateTime = 9 },
            { bookId = 6, title = "次新", readUpdateTime = "20" },
          },
        })
      end
    elseif opts.stdin:find("/book/getprogress", 1, true) then
      result = '{"book":{}}'
      if scenario == "sort" then
        selected.progress = opts.stdin:find([[\"bookId\":\"6\"]], 1, true)
        result = '{"book":{"chapterUid":42,"chapterOffset":0,"updateTime":1700000000}}'
      end
    else
      assert(opts.stdin:find("/book/chapterinfo", 1, true))
      result = '{"chapters":[{"chapterUid":42,"title":"章"}]}'
      if scenario == "sort" then
        selected.toc = opts.stdin:find([[\"bookId\":\"6\"]], 1, true)
        result =
          '{"chapters":[{"chapterUid":40,"title":"前","readUpdateTime":1},{"chapterUid":42,"title":"后","readUpdateTime":2}]}'
      elseif scenario == "cover" then
        result = '{"chapters":[{"chapterUid":1,"title":"封面","wordCount":1},{"chapterUid":2,"title":"第二章"}]}'
      elseif scenario == "empty" then
        result = '{"chapters":[]}'
      end
    end
  else
    assert(url:find("^https://weread%.qq%.com/web/"))
    assert(not (opts.stdin or ""):find("offline-only", 1, true))
    if url:find("/reader/", 1, true) then
      result = '{"psvts":"test"}'
    else
      local key = url:match("chapter/(.*)$")
      local x = fixtures.xhtml.shards
      if scenario == "cover" and opts.stdin:find(require("inkread.weread.protocol").encode("1"), 1, true) then
        x = fixtures.cover.shards
      end
      result = ({ e_0 = x[1], e_1 = x[2], e_3 = x[3] })[key]
      if scenario == "txt" then
        result = ({ e_0 = '{"chapterUid":42}', t_0 = fixtures.txt.shards[1], t_1 = fixtures.txt.shards[2] })[key]
      end
      if scenario == "short" then
        result = ({ e_0 = '{"chapterUid":42}', t_0 = fixtures.very_short.shards[1], t_1 = "{}" })[key]
      end
      if scenario == "bad" and key == "e_1" then
        result = "broken"
      end
      if scenario == "denied" then
        result = '{"errCode":-2012}'
      end
    end
  end
  assert(result, url)
  if url:match("/e_1$") then
    delayed = function()
      done({ code = 0, stdout = result })
    end
  else
    done({ code = 0, stdout = result })
    if delayed then
      delayed()
      delayed = nil
    end
  end
  return {}
end
local r = require("inkread")
r.setup()
assert(#calls == 0)
r.shelf()
local function wait_for(fn)
  assert(vim.wait(1500, fn, 5), scenario)
end
wait_for(function()
  return vim.fn.getline(1) == "书"
end)
assert(#notices == 1)
r.open("123")
wait_for(function()
  return vim.fn.getline(1) == "山间 清晨"
end)
assert(#calls == 7)
assert(vim.fn.getline(2) == "雾从松林散开。☀")
local p = require("inkread.weread.client")
for _, name in ipairs({ "txt", "short", "bad", "denied" }) do
  scenario = name
  local finished, problem, lines
  p.chapter("123", "42", function(err, data)
    finished, problem, lines = true, err, data
  end)
  wait_for(function()
    return finished
  end)
  if name == "txt" then
    assert(lines[1] == "渡口")
  elseif name == "short" then
    assert(lines[1] == "早")
  else
    assert(problem and not lines)
  end
end
r.open("123")
wait_for(function()
  return #notices == 2
end)
assert(vim.fn.getline(1) == "山间 清晨")
scenario = "empty"
r.shelf()
wait_for(function()
  return vim.fn.getline(1) == "书"
end)
r.select()
wait_for(function()
  return #notices == 3
end)
assert(vim.fn.getline(1) == "书")
scenario = "cover"
local start = #calls
r.open("456")
wait_for(function()
  return #notices > 3 or vim.fn.getline(1) == "山间 清晨"
end)
assert(vim.fn.getline(1) == "山间 清晨", "纯图封面后应进入第二章")
assert(#calls == start + 10 and notices[3]:find("目录"))
r.directory()
assert(vim.fn.line(".") == 2 and vim.fn.getline(1) == "封面")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
r.select()
wait_for(function()
  return vim.fn.getline(1):find("仅含图片")
end)
r.turn(1)
wait_for(function()
  return vim.fn.getline(1) == "山间 清晨"
end)
scenario = "sort"
r.shelf()
wait_for(function()
  return vim.fn.line("$") == 6
end)
assert(
  vim.deep_equal(
    vim.api.nvim_buf_get_lines(0, 0, -1, false),
    { "最近", "次新", "同一", "同二", "缺失", "无效" }
  ),
  "书架顺序"
)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
r.select()
wait_for(function()
  return vim.fn.getline(1) == "山间 清晨"
end)
assert(selected.toc and selected.progress)
r.directory()
assert(vim.fn.line(".") == 2 and vim.fn.getline(1) == "前" and vim.fn.getline(2) == "后")
r.hide()
vim.fn.readfile = read
print("provider OK")
