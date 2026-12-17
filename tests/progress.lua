local root = assert((vim.env.XDG_DATA_HOME or ""):match("^(.*/inkread%.[%w]+)/data$"))
assert(vim.env.XDG_STATE_HOME == root .. "/state")
vim.opt.rtp:prepend(".")
local r = require("inkread")
local decoder = require("inkread.weread.decoder")
local raw = "<head>隐藏</head>\r\n<p>甲😀&amp;乙</p><img src='x'/><p>中文位置</p>"
local pos = vim.fn.strchars(raw:match("^(.-)位置"))
local account = "A"
local cloud = { chapter = "3", offset = pos, time = os.time() - 30 }
local toc = { { id = "1", title = "一" }, { id = "2", title = "二" }, { id = "3", title = "三" } }
local asked = 0
local p = {
  account = function()
    return account
  end,
  shelf = function(cb)
    cb(nil, { { id = "book", title = "书" } })
  end,
  toc = function(_, cb)
    cb(nil, toc)
  end,
  progress = function(_, cb)
    asked = asked + 1
    cb(nil, cloud)
  end,
  chapter = function(_, uid, cb)
    local rows, image, map = decoder.lines(raw, true)
    cb(nil, rows, image, map)
  end,
}
local function cursor()
  return vim.api.nvim_win_get_cursor(0)
end
local function chapter(n)
  r.directory()
  assert(vim.fn.line(".") == n, "expected chapter " .. n)
  r.directory()
end
local legacy = vim.fn.stdpath("state") .. "/inkread.json"
vim.fn.mkdir(vim.fn.stdpath("state"), "p")
local content = '{"last":"book","books":{"book":{"chapter":"2","view":{"lnum":1}}}}'
vim.fn.writefile({ content }, legacy)
r.setup(p)
r.shelf()
r.select()
assert(asked == 1, "选书未查云进度")
assert(vim.deep_equal(cursor(), { 2, 6 }), "中文位置")
chapter(3)
r.hide()
assert(vim.fn.readfile(legacy)[1] == content)
r.resume()
chapter(3)
r.chapter(1)
vim.api.nvim_win_set_cursor(0, { 1, 3 })
r.hide()
r.open("book")
chapter(1)
assert(cursor()[2] == 3)
r.hide()
account = "B"
cloud = nil
r.resume()
assert(vim.fn.getline(1) == "书", "账号最近阅读串用")
r.select()
chapter(1)
assert(cursor()[2] == 0)
r.hide()
account = "A"
p.progress = function(_, cb)
  cb("offline")
end
r.open("book")
chapter(1)
assert(cursor()[2] == 3)
local late
p.progress = function(_, cb)
  late = cb
end
r.open("book")
r.chapter(2)
late(nil, { chapter = "3", offset = pos, time = os.time() })
chapter(2)
r.open("book")
r.hide()
late(nil, { chapter = "3", offset = pos, time = os.time() })
assert(not r.visible())
local position = require("inkread.position")
local rows, _, map = decoder.lines(raw, true)
local fallback, exact = position.restore(rows, map, { offset = 9999, summary = "中文位置" })
assert(not exact and fallback.lnum == 2)
assert(not position.restore(rows, map, { offset = 9999 }))
for _, point in ipairs({ { 1, 0 }, { 1, 3 }, { 1, 7 }, { 1, 8 }, { 2, 6 } }) do
  local offset = position.offset(rows, map, { lnum = point[1], col = point[2] })
  local v, exact = position.restore(rows, map, { offset = offset })
  assert(exact and v.lnum == point[1] and v.col == point[2])
end
local text, _, plain = decoder.lines("A\r\n\n中文😀", false)
assert(position.restore(text, plain, { offset = 6 }).col == 6)
local a = { chapter = "3", time = 1700000000 }
local b = { chapter = "1", time = 1700000001000 }
local choice
local function pick(v)
  choice = v
end
position.choose(toc, a, b, pick)
assert(choice == b)
position.choose({ toc[3] }, a, b, pick)
assert(choice == a)
local conflicts = 0
vim.ui.select = function(items, _, cb)
  conflicts = conflicts + 1
  cb(items[2], 2)
end
for _, t in ipairs({ 1700000000, 0 }) do
  b.time = t
  position.choose(toc, a, b, pick)
  assert(choice == b)
end
assert(conflicts == 2)
account = "C"
r.open("book")
account = "D"
late(nil, { chapter = "3", offset = pos })
assert(not r.visible())
local timeout
local defer = vim.defer_fn
vim.defer_fn = function(cb, ms)
  assert(ms == 4500)
  timeout = cb
end
account = "A"
r.open("book")
timeout()
vim.defer_fn = defer
chapter(2)
late(nil, cloud)
chapter(2)
r.hide()
account = "E"
p.progress = function(_, cb)
  cb(nil, nil)
end
r.open("book")
chapter(1)
vim.fn.confirm = function()
  return 1
end
r.import()
chapter(2)
r.hide()
assert(vim.fn.readfile(legacy)[1] == content)
account = "F"
r.open("book")
chapter(1)
r.hide()
print("progress OK")
