local api = vim.api
local width = vim.fn.strdisplaywidth
local position = require("inkread.position")
local ns = api.nvim_create_namespace("inkread.ui")
local M = {}
local key = "%#InkreadKey#"
local muted = "%#InkreadMuted#"
local normal = "%#Normal#"

function M.colors()
  local light = vim.o.background == "light"
  api.nvim_set_hl(
    0,
    "InkreadKey",
    { fg = light and "#285597" or "#a7ccff", ctermfg = light and 25 or 111, bold = true }
  )
  api.nvim_set_hl(0, "InkreadMuted", { fg = light and "#475974" or "#b5c4d9", ctermfg = light and 60 or 146 })
end

local function fit(s, limit)
  if limit <= 0 then
    return ""
  end
  if width(s) <= limit then
    return s
  end
  local count, high = 0, limit
  while count < high do
    local mid = math.ceil((count + high) / 2)
    if width(vim.fn.strcharpart(s, 0, mid, true) .. "…") <= limit then
      count = mid
    else
      high = mid - 1
    end
  end
  return vim.fn.strcharpart(s, 0, count, true) .. "…"
end

local function ring(percent)
  local symbols = { "○", "◔", "◑", "◕", "●" }
  local index = percent == 0 and 1
    or percent == 100 and 5
    or math.max(2, math.min(4, math.floor(percent / 25 + 0.5) + 1))
  return symbols[index] .. " " .. percent .. "%"
end

local function progress(page)
  if page.image then
    return ""
  end
  local cursor = api.nvim_win_get_cursor(0)
  local percent = position.book_percent(page, { lnum = cursor[1], col = cursor[2] })
  if percent then
    return "全书 " .. ring(percent)
  end
  local line = page.lines[cursor[1]]
  if not line then
    return ""
  end
  local col = vim.str_utfindex(line, "utf-32", cursor[2], false)
  local portion = col / math.max(1, vim.fn.strchars(line) - 1)
  return "本章 " .. ring(math.floor(100 * (cursor[1] - 1 + portion) / #page.lines))
end

local hints = {
  shelf = { { "Enter", "阅读" }, { "/", "搜索" }, { "q", "隐藏" } },
  toc = { { "Enter", "跳转" }, { "Tab", "返回" } },
  read = {},
}

-- 只有这里生成 winbar 格式串。外部标题和百分号都必须按字面显示。
local function escape(s)
  return (s:gsub("%%", "%%%%"))
end

function M.bar(page)
  if not page then
    return ""
  end
  local room = api.nvim_win_get_width(0) - 2
  local title, detail
  if page.kind == "shelf" then
    title = "我的书架"
    detail = #page.books .. " 本"
  elseif page.kind == "toc" then
    title = page.reading.title or ""
    detail = "目录"
  else
    title = page.toc[page.index].title
    detail = progress(page)
  end
  title = title:gsub("%c", " ")
  local right = ""
  local space = room - math.min(width(title), 16) - width(detail) - 4
  if space >= 6 then
    local keys = {}
    space = space - 6
    for _, pair in ipairs(hints[page.kind]) do
      local size = width(pair[1] .. " " .. pair[2] .. "  ")
      if space < size then
        break
      end
      keys[#keys + 1] = key .. pair[1] .. muted .. " " .. pair[2] .. "  "
      space = space - size
    end
    right = table.concat(keys) .. key .. "?" .. muted .. " 帮助"
    room = math.min(width(title), 16) + width(detail) + 2 + space
  elseif room >= width(detail) + 8 then
    right = key .. "?"
    room = room - 3
  end
  if width(detail) + 4 > room and page.kind ~= "toc" then
    detail = ""
  end
  local label = escape(fit(title, room - width(detail) - (detail == "" and 0 or 2)))
  if page.kind == "read" then
    if right ~= "" and detail ~= "" then
      right = "  " .. right
    end
    right = muted .. escape(detail) .. right
  else
    label = label .. muted .. (label ~= "" and "  " or "") .. fit(detail, room)
  end
  return normal .. " " .. label .. normal .. "%=" .. right .. " "
end

local function recent(value)
  local stamp = position.time(value)
  if not stamp then
    return ""
  end
  local today = os.date("*t")
  local day = os.date("%F", stamp)
  if day == os.date("%F") then
    return "今天"
  end
  today.day = today.day - 1
  today.hour, today.isdst = 12, nil
  if day == os.date("%F", os.time(today)) then
    return "昨天"
  end
  return os.date(os.date("%Y", stamp) == os.date("%Y") and "%m-%d" or "%Y-%m-%d", stamp)
end

function M.decorate(buf, win, page)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if page.kind == "read" then
    return
  end
  local size = api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
  local shelf = page.kind == "shelf"
  local items = page.books or page.toc
  local digits = #tostring(#items)
  for i, item in ipairs(items) do
    local reading = not shelf and page.reading.index == i
    local prefix = reading and "▎ " or "  "
    if shelf and size >= 12 then
      prefix = string.format(" %" .. digits .. "d  ", i)
    end
    api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
      virt_text = { { prefix, reading and "InkreadKey" or "InkreadMuted" } },
      virt_text_pos = "inline",
    })
    local suffix = ""
    if shelf then
      local percent = tonumber(item.progress)
      if size >= 34 and percent and percent >= 0 and percent <= 100 then
        suffix = ("%4s"):format(math.floor(percent) .. "%")
      end
      if size >= 48 then
        local date = recent(item.read_time)
        suffix = suffix .. string.rep(" ", 13 - width(date)) .. date
      end
    elseif reading and size >= 21 then
      suffix = "阅读中"
    end
    local limit = size - width(prefix) - width(suffix) - 3
    if limit > 1 and width(item.title) > limit then
      local cut = fit(item.title, limit)
      local column = width(prefix) + width(cut) - width("…")
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
        virt_text = { { "…" .. string.rep(" ", size - column - 1), "InkreadMuted" } },
        virt_text_win_col = column,
        priority = 20,
      })
    end
    if suffix ~= "" then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
        virt_text = { { suffix .. " ", reading and "InkreadKey" or "InkreadMuted" } },
        virt_text_pos = "right_align",
        priority = 60,
      })
    end
  end
end

local help = {
  shelf = { { "Enter", "阅读选中的书" } },
  toc = { { "Enter", "跳转到选中章节" }, { "Tab", "返回原阅读位置" }, { "gS", "回到书架" } },
  read = { { "Tab", "查看目录" }, { "[[ / ]]", "上一章 / 下一章" }, { "gS", "回到书架" } },
}
local popup
function M.close_help()
  if popup and api.nvim_win_is_valid(popup) then
    api.nvim_win_close(popup, true)
  end
  popup = nil
end

function M.help(page)
  if not page then
    return
  end
  local entries = vim.list_extend(vim.list_slice(help[page.kind]), {
    { "j / k", "下移 / 上移" },
    { "/", "搜索" },
    { "n / N", "下一个 / 上一个" },
    { "q", "隐藏阅读窗口" },
    { "? q Esc", "关闭帮助" },
  })
  local lines = {}
  local w = math.min(34, vim.o.columns - 2)
  for i, row in ipairs(entries) do
    lines[i] = fit(("  %-10s%s"):format(row[1], row[2]), w)
  end
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  for i, row in ipairs(entries) do
    if #lines[i] >= 2 + #row[1] then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 2, { end_col = 2 + #row[1], hl_group = "InkreadKey" })
    end
  end
  local h = math.min(#lines, math.max(1, vim.o.lines - vim.o.cmdheight - 2))
  local label = ({ shelf = "书架", toc = "目录", read = "正文" })[page.kind]
  popup = api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.floor((vim.o.lines - h - 2) / 2),
    col = math.floor((vim.o.columns - w - 2) / 2),
    height = h,
    width = w,
    style = "minimal",
    border = "rounded",
    title = " " .. label .. "快捷键 ",
    title_pos = "center",
  })
  vim.wo[popup].winhighlight = "NormalFloat:Normal,FloatBorder:InkreadMuted"
  vim.wo[popup].winbar = ""
  vim.wo[popup].wrap = false
  for _, lhs in ipairs({ "?", "q", "<Esc>" }) do
    vim.keymap.set("n", lhs, M.close_help, { buffer = buf, nowait = true })
  end
  local target = popup
  api.nvim_create_autocmd("WinLeave", {
    buffer = buf,
    once = true,
    callback = vim.schedule_wrap(function()
      if popup == target then
        M.close_help()
      end
    end),
  })
end

return M
