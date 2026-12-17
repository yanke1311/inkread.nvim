assert((vim.env.XDG_STATE_HOME or ""):match("/inkread%.[%w]+/state$"))
vim.env.XDG_STATE_HOME = vim.env.XDG_STATE_HOME .. "-quit"
vim.opt.rtp:prepend(".")
vim.cmd("runtime plugin/inkread.lua")
local r = require("inkread")
local api = vim.api
local t = 0
local base = os.time()
local oldtime, hr = os.time, vim.uv.hrtime
os.time = function()
  return base + t
end
vim.uv.hrtime = function()
  return t * 1e9
end
local notices = {}
vim.notify = function(msg)
  notices[#notices + 1] = msg
end
local cloud = { chapter = "8", offset = 2865, time = base - 1800 }
local outage = false
local writes = {}
local p = {
  account = function()
    return "mock"
  end,
  toc = function(_, cb)
    cb(nil, { { id = "8", title = "测试" } })
  end,
  progress = function(_, cb)
    if outage then
      cb("timeout")
    else
      cb(nil, cloud)
    end
  end,
  chapter = function(_, _, cb)
    cb(nil, require("inkread.weread.decoder").lines("<p>" .. string.rep("字", 5000) .. "</p>", true))
  end,
  report = function(page, offset, seconds, check, done)
    check(function()
      writes[#writes + 1] = { offset, seconds }
      cloud = { chapter = "8", offset = offset, time = os.time() }
      done(true)
    end)
  end,
}
local function move(offset)
  api.nvim_win_set_cursor(0, { 1, (offset - 3) * 3 })
  api.nvim_exec_autocmds("CursorMoved", {})
end
local function quit()
  api.nvim_feedkeys("q", "x", false)
  assert(not r.visible())
end
r.setup(p)
r.open("demo")
move(3098)
t = 23
quit()
assert(vim.deep_equal(writes[1], { 3098, 23 }))
local echoed = cloud
cloud = { chapter = "8", offset = 2865, time = base - 1800 }
vim.cmd("InkreadToggle")
t = t + 10
move(3200)
quit()
assert(#writes == 1 and notices[#notices]:find("暂缓同步"))
cloud = echoed
vim.cmd("InkreadToggle")
t = 183
move(3818)
t = t + 28
outage = true
quit()
assert(#writes == 1)
outage = false
vim.cmd("InkreadToggle")
t = t + 120
move(4381)
t = t + 55
quit()
assert(#writes == 2, "q 后预检失败导致后续同步永久停用")
assert(vim.deep_equal(writes[2], { 4381, 83 }), "未发送的时长应保留")
vim.cmd("InkreadSyncStatus")
assert(notices[#notices]:find("83 秒"))
vim.cmd("InkreadToggle")
-- 服务端时间与本机下一次移动在同一秒，位置仍是刚收到的应答。
move(4499)
t = t + 5
vim.cmd("bwipeout")
assert(#writes == 3 and writes[3][1] == 4499)
r.open("demo")
t = t + 1
move(4500)
t = t + 3
cloud.time = os.time() + 1
quit()
assert(#writes == 3, "同一位置更晚的外部修改仍要拦截")
os.time, vim.uv.hrtime = oldtime, hr
print("quit sync OK")
