local root = assert((vim.env.XDG_DATA_HOME or ""):match("^(.*/inkread%.[%w]+)/data$"))
assert(vim.env.XDG_STATE_HOME == root .. "/state")
vim.opt.runtimepath:prepend(".")
vim.cmd("runtime plugin/inkread.lua")
assert(vim.fn.exists(":InkreadLogin") == 2)
local api = vim.api
local home = api.nvim_get_current_win()
local system = vim.system
local scenario = "success"
local notifications = {}
local path = vim.fn.stdpath("data") .. "/inkread/session.json"
local function wait(pred)
  assert(vim.wait(2500, pred, 10), scenario)
end
vim.notify = function(msg)
  assert(not msg:find("mock%-"))
  table.insert(notifications, msg)
end
local delayed
local rendered = 0
local asked = false
vim.fn.inputsecret = function()
  asked = true
  return "123456"
end
vim.system = function(args, opts, done)
  assert(not table.concat(args, " "):find("mock%-"))
  if args[1] == "qrencode" then
    assert(opts.stdin == "https://weread.qq.com/web/confirm?uid=mock-uid")
    rendered = rendered + 1
    return system(args, opts, done)
  end
  assert(args[1] == "curl")
  local input = opts.stdin
  local answer
  if input:find("/r/weread-skills", 1, true) and not input:find("/api/", 1, true) then
    answer = "HTTP/2 200\r\nSet-Cookie: init=mock-init; Secure\r\n\r\n<html/>"
  elseif input:find("getLoginUid", 1, true) then
    assert(input:find("init=mock-init", 1, true))
    answer = '{"uid":"mock-uid"}'
  elseif input:find("getLoginInfo", 1, true) then
    assert(input:find("uid=mock-uid", 1, true))
    assert(api.nvim_get_current_win() ~= home)
    assert(not vim.bo.buflisted and not vim.bo.modifiable and vim.fn.line("$") > 10)
    if scenario == "cancel" then
      delayed = done
      return { kill = function() end }
    end
    if scenario == "success" and not input:find("otp=123456", 1, true) then
      answer = '{"logicCode":"NEED_OTP"}'
    elseif scenario == "expired" then
      answer = '{"logicCode":"LOGIN_TIMEOUT"}'
    else
      answer = '{"succeed":1,"webLoginVid":"123","accessToken":"mock-web"}'
    end
  elseif input:find("apikeyGet", 1, true) then
    assert(input:find("mock-web", 1, true))
    answer = scenario == "missing" and "{}" or '{"apikey":"mock-skill"}'
  elseif args[#args]:find("gateway", 1, true) then
    assert(input:find("mock-skill", 1, true))
    assert(not input:find("mock-web", 1, true))
    answer = '{"books":[{"bookId":1,"title":"示例"}]}'
  elseif args[#args]:find("/web/reader/", 1, true) then
    assert(input:find("wr_skey=mock-web", 1, true) and not input:find("mock-skill", 1, true))
    answer = "<html/>"
  else
    error("unexpected request")
  end
  done({ code = 0, stdout = answer })
  return {}
end
vim.cmd("InkreadLogin")
wait(function()
  return vim.fn.filereadable(path) == 1
end)
assert(asked and vim.fn.getfperm(path) == "rw-------" and api.nvim_get_current_win() == home)
local saved = vim.fn.readfile(path)
local result
require("inkread.weread.client").shelf(function(_, rows)
  result = rows
end)
wait(function()
  return result ~= nil
end)
assert(result[1].title == "示例")
local error_message
require("inkread.weread.client").chapter("1", "2", function(err)
  error_message = err
end)
wait(function()
  return error_message ~= nil
end)
assert(error_message:find("阅读会话"))
for _, case in ipairs({ "expired", "missing", "cancel" }) do
  scenario = case
  local n = #notifications
  vim.cmd("InkreadLogin")
  if case == "cancel" then
    wait(function()
      return delayed ~= nil
    end)
    api.nvim_feedkeys("q", "x", false)
    delayed({ code = 0, stdout = '{"webLoginVid":"456","accessToken":"mock-late"}' })
    vim.wait(30)
  else
    wait(function()
      return #notifications > n
    end)
  end
  assert(api.nvim_get_current_win() == home and vim.deep_equal(saved, vim.fn.readfile(path)))
end
assert(rendered == 4)
print("login OK")
