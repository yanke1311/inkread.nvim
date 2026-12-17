assert((vim.env.XDG_STATE_HOME or ""):match("/inkread%.[%w]+/state$"))
vim.env.XDG_STATE_HOME = vim.env.XDG_STATE_HOME .. "-ui"
vim.opt.runtimepath:prepend(".")
local api = vim.api
local r = require("inkread")
local code = api.nvim_get_current_buf()
vim.bo[code].filetype = "lua"
vim.wo.number = true
vim.wo.relativenumber = true
vim.wo.winbar = "code"
vim.o.laststatus = 2
local now = os.time()
local title = "海风 100% %=%#Error#"
local chapter = "第二章 100% 的潮声"
local long = string.rep("山川行记与夜航", 12) .. "尾声"
local list = {
  { id = "7", title = title, progress = 42, read_time = now },
  { id = "8", title = long, progress = 9, read_time = now - 86400 },
  { id = "9", title = "花与树" },
}
local toc = {
  { id = "a", title = "第一章 远岸", words = 50 },
  { id = "b", title = chapter, words = 50 },
  {
    id = "c",
    title = long,
    words = 100,
  },
}
local body = "<p>天光渐亮。</p><p>小船驶入港湾。</p><p>岸边的灯熄灭了。</p>"
local selected, requests = nil, 0
r.setup({
  shelf = function(cb)
    requests = requests + 1
    cb(nil, list)
  end,
  toc = function(id, cb)
    selected = id
    cb(nil, toc)
  end,
  chapter = function(_, uid, cb)
    cb(nil, require("inkread.weread.decoder").lines(body, true))
  end,
  progress = function(_, cb)
    requests = requests + 1
    cb(nil, { chapter = "b", offset = vim.fn.strchars(body:match("^(.-)驶入")), time = now - 10 })
  end,
})
local function key(k)
  api.nvim_feedkeys(vim.keycode(k), "x", false)
end
local function screen()
  vim.cmd.redraw()
  local rows = {}
  for i = 1, vim.o.lines do
    local line = {}
    local x = 1
    while x <= vim.o.columns do
      local c = vim.fn.screenstring(i, x)
      line[#line + 1] = c
      x = x + math.max(1, vim.fn.strdisplaywidth(c))
    end
    rows[i] = table.concat(line):gsub("%s+$", "")
  end
  return table.concat(rows, "\n")
end
local function show()
  local s = screen()
  if vim.env.INKREAD_PREVIEW then
    print(s)
  end
  return s
end
local function help(close, expected)
  local win = api.nvim_get_current_win()
  local v = vim.fn.winsaveview()
  key("?")
  assert(api.nvim_get_current_win() ~= win and not vim.bo.buflisted)
  assert(show():find(expected, 1, true))
  key(close)
  assert(api.nvim_get_current_win() == win and vim.fn.line(".") == v.lnum and vim.fn.col(".") == v.col + 1)
end
local first_type
api.nvim_create_autocmd("BufWinEnter", {
  once = true,
  callback = function(ev)
    first_type = vim.bo[ev.buf].filetype
  end,
})
r.shelf()
assert(first_type == "inkread" and vim.bo.filetype == "inkread", "首次展示书架时应已设置 filetype")
local shelf = show()
assert(shelf:find("我的书架") and shelf:find("42%%") and shelf:find("今天") and shelf:find("昨天"))
assert(not vim.wo.number and not vim.wo.relativenumber and requests == 1)
assert(vim.fn.getline(2) == long and shelf:find("…"))
local buf = api.nvim_get_current_buf()
key("/尾声<CR>")
assert(vim.fn.line(".") == 2 and screen():find("尾声"))
key("gg0")
vim.cmd("nohlsearch")
help("q", "阅读选中的书")
key("<CR>")
local text = show()
assert(
  selected == "7" and requests == 2 and text:find(chapter, 1, true) and text:find("全书") and text:find("帮助")
)
assert(vim.wo.number and vim.wo.relativenumber)
assert(vim.fn.line(".") == 2 and vim.fn.col(".") == 7)
assert(vim.fn.getline(2) == "小船驶入港湾。")
local original = api.nvim_buf_get_lines(buf, 0, -1, false)
local function bar()
  return api.nvim_eval_statusline(vim.wo.winbar, { winid = api.nvim_get_current_win(), use_winbar = true }).str
end
local first = bar()
key("G$")
assert(bar() ~= first)
key("2G0ll")
help("<Esc>", "查看目录")
key("<Tab>")
local directory = show()
assert(directory:find(title, 1, true) and directory:find("阅读中") and directory:find("▎"))
assert(directory:find("第一章 远岸", 1, true))
assert(vim.fn.line(".") == 2 and not vim.wo.number)
key("k")
assert(screen():find("▎ 第二章", 1, true) and vim.fn.line(".") == 1)
help("?", "跳转到选中章节")
key("<Tab>")
assert(vim.fn.line(".") == 2 and vim.fn.col(".") == 7)
assert(vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), original))
assert(#api.nvim_buf_get_extmarks(buf, api.nvim_get_namespaces()["inkread.ui"], 0, -1, {}) == 0)
for _, mode in ipairs({ "inline", "float", "bottom" }) do
  r.show(mode)
  assert(vim.bo.filetype == "inkread" and vim.bo[code].filetype == "lua")
  assert(api.nvim_get_current_buf() == buf and show():find(chapter, 1, true))
  help("q", "查看目录")
  if mode == "float" then
    api.nvim_win_set_width(0, 28)
    assert(bar():find("全书") and not bar():find("帮助"))
    api.nvim_exec_autocmds("VimResized", {})
    assert(api.nvim_win_get_width(0) == math.floor(vim.o.columns * 0.8))
  end
  key("<Tab>")
  assert(vim.bo.filetype == "inkread" and show():find("阅读中"))
  key("<Tab>")
  assert(vim.bo.filetype == "inkread")
  r.hide()
  assert(vim.bo.filetype == "lua" and vim.bo[buf].filetype == "inkread")
  assert(api.nvim_get_current_buf() == code and vim.wo.winbar == "code" and vim.wo.number and vim.wo.relativenumber)
end
r.show()
key("<Tab>j<CR>")
assert(vim.fn.getline(1) == "天光渐亮。" and bar():find("山川") and bar():find("…"))
key("gS")
assert(vim.bo.filetype == "inkread")
assert(screen():find("53%%") and list[1].progress == 42)
local side = api.nvim_open_win(code, false, { split = "right", win = 0 })
api.nvim_win_set_width(0, 22)
api.nvim_exec_autocmds("WinResized", {})
local narrow = show()
assert(narrow:find("我的书架") and not narrow:find("今天") and not narrow:find("42%%"))
api.nvim_win_close(side, false)
api.nvim_exec_autocmds("WinResized", {})
assert(show():find("今天"))
assert(requests == 3)
for _, theme in ipairs({ "light", "dark" }) do
  vim.o.background = theme
  vim.cmd("colorscheme default")
  local hl = api.nvim_get_hl(0, { name = "InkreadKey" })
  assert(hl.bold and hl.fg == (theme == "light" and 0x285597 or 0xa7ccff))
  assert(screen():find("我的书架"))
end
r.hide()
print("ui OK")
