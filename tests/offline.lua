assert((vim.env.XDG_STATE_HOME or ""):match("/inkread%.[%w]+/state$"), "请在独立的临时目录中测试")
vim.opt.runtimepath:prepend(".")
vim.cmd("runtime plugin/inkread.lua")
local api = vim.api
local r = require("inkread")
local function globals()
  return {
    vim.o.laststatus,
    vim.o.guicursor,
    vim.o.mousescroll,
    vim.g.colors_name,
    api.nvim_get_hl(0, { name = "Normal" }),
    vim.fn.maparg("<C-`>", "n"),
    vim.fn.maparg("<C-`>", "t"),
  }
end
local old = globals()
local code = api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(code, 0, -1, false, { "unsaved" })
vim.wo.wrap = false
vim.wo.winbar = "code"
local function hint()
  return api.nvim_eval_statusline(vim.wo.winbar, { winid = api.nvim_get_current_win(), use_winbar = true }).str
end
local provider = {
  shelf = function(cb)
    cb(nil, { { id = "a", title = "测试书" } })
  end,
  toc = function(_, cb)
    cb(nil, { { id = "1", title = "上" }, { id = "2", title = "下" } })
  end,
  chapter = function(_, id, cb)
    local lines = {}
    for i = 1, 100 do
      lines[i] = id .. " 第" .. i .. "行"
    end
    cb(nil, lines)
  end,
}
local function key(k)
  vim.api.nvim_feedkeys(vim.keycode(k), "x", false)
end
r.setup(provider)
if vim.env.INKREAD_RESTART == "1" then
  r.resume()
  assert(vim.fn.line(".") == 55 and vim.fn.getline(1) == "2 第1行")
  print("restart OK")
  return
end
vim.cmd("Inkread")
assert(hint():find("我的书架") and hint():find("1 本") and hint():find("Enter"))
key("<CR>")
assert(hint():find("上") and hint():find("本章") and not hint():find("目录"))
local side = api.nvim_open_win(code, false, { split = "right", win = 0 })
api.nvim_win_set_width(0, 22)
assert(hint():find("上") and not hint():find("目录"))
api.nvim_win_close(side, false)
assert(hint():find("帮助"))
local b = api.nvim_get_current_buf()
assert(vim.fn.winlayout()[1] == "col" and vim.fn.winnr() == 2)
assert(not vim.bo.buflisted and vim.bo.readonly and not vim.bo.modifiable)
assert(vim.fn.getline(1) == "1 第1行")
key("]]")
assert(vim.fn.getline(1) == "2 第1行")
key("[[")
key("<Tab>")
assert(hint():find("测试书") and hint():find("目录") and hint():find("返回"))
key("j<CR>")
assert(vim.fn.getline(1) == "2 第1行")
key("55Gzt")
local view = vim.fn.winsaveview()
local fetch_chapter = provider.chapter
provider.chapter = function()
  error("目录返回不应重新请求章节")
end
key("<Tab>")
key("<Tab>")
assert(vim.fn.line(".") == 55 and vim.fn.line("w0") == view.topline)
provider.chapter = fetch_chapter
key("q")
assert(vim.fn.filereadable(vim.fn.stdpath("state") .. "/inkread." .. vim.fn.sha256("custom") .. ".json") == 1)
assert(api.nvim_get_current_buf() == code and not r.visible())
r.toggle()
assert(vim.fn.line(".") == 55 and vim.fn.line("w0") == view.topline)
for _, mode in ipairs({ "inline", "float", "bottom" }) do
  r.show(mode)
  assert(api.nvim_get_current_buf() == b and vim.fn.line(".") == 55)
  assert((api.nvim_win_get_config(0).relative ~= "") == (mode == "float"))
  assert(#api.nvim_list_wins() == (mode == "inline" and 1 or 2))
  r.hide()
  assert(vim.wo.winbar == "code")
  assert(api.nvim_get_current_buf() == code)
  assert(not vim.wo.wrap and vim.bo.modified and vim.fn.getline(1) == "unsaved")
end
assert(#vim.fn.getbufinfo({ buflisted = 1 }) == 1 and #api.nvim_list_tabpages() == 1)
assert(vim.deep_equal(old, globals()))
r.show()
vim.cmd("close")
assert(not r.visible())
r.toggle()
assert(vim.fn.line(".") == 55 and vim.fn.getline(1) == "2 第1行")
local late
provider.chapter = function(_, _, cb)
  late = cb
end
key("[[")
r.hide()
late(nil, { "过期结果" })
assert(not r.visible())
-- 直接执行 README 中的示例，避免文档和实际 API 漂移。
local doc = table.concat(vim.fn.readfile("README.md"), "\n")
local example = assert(doc:match("(local reader_stashed.-)\n```"))
local tools, terminal = true, 0
local toggle = assert(
  loadstring(
    "local hide_tool_windows,show_tool_windows,toggle_horizontal_term=...\n" .. example .. "\nreturn toggle_panel"
  )
)(function()
  local open = tools
  tools = false
  return open
end, function()
  tools = true
  return true
end, function()
  terminal = terminal + 1
end)
r.show()
toggle()
assert(not tools and not r.visible())
toggle()
assert(tools and r.visible() and terminal == 0)
r.hide()
print("offline OK")
