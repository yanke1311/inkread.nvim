local reader = require("inkread.reader")

function reader.login()
  require("inkread.weread.login").start()
end

function reader.bind(buf)
  local function map(key, action, label)
    vim.keymap.set("n", key, action, { buffer = buf, desc = label })
  end
  map("q", reader.hide, "隐藏")
  map("gS", reader.shelf, "书架")
  map("<CR>", reader.select, "打开")
  map("<Tab>", reader.directory, "目录或返回正文")
  map("[[", function()
    reader.turn(-1)
  end, "上一章")
  map("]]", function()
    reader.turn(1)
  end, "下一章")
  map("?", require("inkread.window").help, "快捷键帮助")
end

return reader
