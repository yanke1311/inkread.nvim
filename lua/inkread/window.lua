local api = vim.api
local M = { mode = "bottom" }
local buf, win, host, previous, view
local ui = require("inkread.ui")
local page, defaults

function M.bar()
  return ui.bar(page)
end

function M.help()
  ui.help(page)
end

local function layout()
  if not M.visible() then
    return
  end
  local opts = vim.wo[win][0]
  local reading = page.kind == "read"
  opts.wrap = reading
  opts.linebreak = reading
  opts.number = reading and defaults.number or false
  opts.relativenumber = reading and defaults.relativenumber or false
  opts.signcolumn = reading and defaults.signcolumn or "no"
  opts.foldcolumn = reading and defaults.foldcolumn or "0"
  opts.cursorline = not reading or defaults.cursorline
  opts.winbar = [[%{%v:lua.require'inkread.window'.bar()%}]]
  ui.decorate(buf, win, page)
end

function M.visible()
  return win ~= nil and api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf
end

function M.focused()
  return M.visible() and api.nvim_get_current_win() == win
end

function M.reset()
  M.hide()
  if buf and api.nvim_buf_is_valid(buf) then
    api.nvim_buf_delete(buf, { force = true })
  end
  buf, win, view, page = nil, nil, nil, nil
end

function M.capture()
  if M.visible() then
    view = api.nvim_win_call(win, vim.fn.winsaveview)
    return view
  end
end

function M.hide()
  ui.close_help()
  if not M.visible() then
    return false
  end
  local target = win
  -- BufWinLeave 在切换前保存位置，外部 :close 也走同一路径。
  if M.mode == "inline" or #api.nvim_tabpage_list_wins(api.nvim_win_get_tabpage(target)) == 1 then
    api.nvim_win_set_buf(target, api.nvim_buf_is_valid(previous) and previous or api.nvim_create_buf(true, false))
  else
    api.nvim_win_hide(target)
    if api.nvim_win_is_valid(host) and api.nvim_win_get_tabpage(host) == api.nvim_get_current_tabpage() then
      api.nvim_set_current_win(host)
    end
  end
  win = nil
  return true
end

local function restore()
  api.nvim_win_call(win, function()
    vim.fn.winrestview(view)
  end)
end

local function float_geometry()
  return {
    relative = "editor",
    border = "single",
    row = math.floor(vim.o.lines / 10),
    col = math.floor(vim.o.columns / 10),
    width = math.max(1, math.floor(vim.o.columns * 0.8)),
    height = math.max(1, math.floor(vim.o.lines * 0.75)),
  }
end

function M.show(mode)
  if mode and mode ~= M.mode then
    assert(mode == "float" or mode == "bottom" or mode == "inline", "无效阅读模式")
    M.hide()
    M.mode = mode
  end
  if M.visible() then
    return true
  end
  if not buf or not api.nvim_buf_is_valid(buf) then
    return false
  end
  host = api.nvim_get_current_win()
  previous = api.nvim_get_current_buf()
  local opts = vim.wo[host]
  defaults = {
    number = opts.number,
    relativenumber = opts.relativenumber,
    signcolumn = opts.signcolumn,
    foldcolumn = opts.foldcolumn,
    cursorline = opts.cursorline,
  }
  if M.mode == "inline" then
    api.nvim_win_set_buf(host, buf)
    win = host
  elseif M.mode == "float" then
    win = api.nvim_open_win(buf, true, float_geometry())
    vim.wo[win].winhighlight = "NormalFloat:Normal"
  else
    local height = math.min(16, math.max(10, math.floor(vim.o.lines * 0.28)))
    win = api.nvim_open_win(buf, true, { split = "below", win = host, height = height })
  end
  layout()
  restore()
  return true
end

function M.draw(lines, position, bind, leave, next_page)
  ui.close_help()
  page = next_page
  if not buf or not api.nvim_buf_is_valid(buf) then
    buf = api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "inkread"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].undolevels = -1
    local group = api.nvim_create_augroup("InkreadPosition", { clear = true })
    ui.colors()
    api.nvim_create_autocmd("ColorScheme", { group = group, callback = ui.colors })
    api.nvim_create_autocmd("OptionSet", { group = group, pattern = "background", callback = ui.colors })
    api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
      group = group,
      callback = function(ev)
        if not M.visible() then
          return
        end
        if ev.event == "VimResized" and M.mode == "float" then
          api.nvim_win_set_config(win, float_geometry())
        end
        ui.decorate(buf, win, page)
      end,
    })
    bind(buf)
    api.nvim_create_autocmd("BufWinLeave", { group = group, buffer = buf, callback = leave })
    api.nvim_create_autocmd("VimLeavePre", { group = group, callback = leave })
  end
  view = position or { lnum = 1, col = 0, topline = 1 }
  if page.kind == "toc" then
    view.topline = math.max(1, view.lnum - math.floor(api.nvim_win_get_height(win or 0) / 2))
    view.leftcol = 0
  end
  local opts = vim.bo[buf]
  opts.readonly = false
  opts.modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  opts.modifiable = false
  opts.readonly = true
  if M.visible() then
    layout()
    restore()
  else
    M.show()
  end
end

return M
