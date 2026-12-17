local digest = require("inkread.weread.md5")
local bit = require("bit")
local M = {}

-- 尾部字节的各个二进制位展开到偶数位，再按十进制窗口选取交换位置。
local function spread(byte)
  local n = 0
  for shift = 0, 7 do
    n = n + bit.band(bit.rshift(byte, shift), 1) * 4 ^ shift
  end
  return tostring(n)
end

local function unpack_text(s)
  local size = #s
  if size < 4 then
    return s
  end
  local chars = {}
  for pos = 1, size do
    chars[pos] = s:sub(pos, pos)
  end
  local function undo(x, y)
    chars[x + 2], chars[y + 2] = chars[y + 2], chars[x + 2]
    chars[x + 1], chars[y + 1] = chars[y + 1], chars[x + 1]
  end
  if size <= 10 then
    undo(0, 2)
  else
    local count = math.min(4, math.ceil(size / 10))
    local limit = size - count - 2
    local digits = ""
    for offset = 0, count - 1 do
      digits = digits .. spread(s:byte(size - offset))
    end
    local width = #tostring(limit)
    local pairs = math.min(5, math.floor((#digits - 1) / width))
    for pair = pairs - 1, 0, -1 do
      local start = pair * width + 1
      local x = tonumber(digits:sub(start, start + width - 1)) % limit
      local y = tonumber(digits:sub(start + 1, start + width)) % limit
      undo(x, y)
    end
  end
  return table.concat(chars)
end

local function valid(text)
  local i = 1
  while i <= #text do
    local b = text:byte(i)
    if b < 128 then
      if b < 32 and b ~= 9 and b ~= 10 and b ~= 13 then
        return false
      end
      i = i + 1
    else
      if b < 194 or b > 244 then
        return false
      end
      local n = b < 224 and 1 or b < 240 and 2 or 3
      local second = text:byte(i + 1)
      if
        not second
        or b == 224 and second < 160
        or b == 237 and second >= 160
        or b == 240 and second < 144
        or b == 244 and second >= 144
      then
        return false
      end
      for j = i + 1, i + n do
        local c = text:byte(j)
        if not c or c < 128 or c > 191 then
          return false
        end
      end
      i = i + n + 1
    end
  end
  return true
end

function M.decode(parts)
  local pieces = {}
  local min, max = math.huge, 0
  for i, part in ipairs(parts) do
    local payload = part:sub(33)
    if payload == "" or part:sub(1, 32) ~= digest(payload):upper() then
      return nil
    end
    pieces[i] = payload
    min, max = math.min(min, #part), math.max(max, #part)
  end
  if #parts == 3 and max - min > 2 then
    return nil
  end
  local encoded = unpack_text(table.concat(pieces):sub(2)):gsub("%s", ""):gsub("[-_]", { ["-"] = "+", ["_"] = "/" })
  local ok, text = pcall(vim.base64.decode, encoded .. ("="):rep(-#encoded % 4))
  if ok and valid(text) then
    return text
  end
end

local entities = {
  lt = "<",
  gt = ">",
  amp = "&",
  quot = '"',
  apos = "'",
  nbsp = " ",
  emsp = " ",
  ensp = " ",
  hellip = "…",
  ldquo = "“",
  rdquo = "”",
  lsquo = "‘",
  rsquo = "’",
  ndash = "–",
  mdash = "—",
  middot = "·",
  laquo = "«",
  raquo = "»",
  deg = "°",
  times = "×",
  copy = "©",
  reg = "®",
  trade = "™",
}
local function entity(name)
  if entities[name] then
    return entities[name]
  end
  local value = tonumber(name:match("^#(%d+)$") or "", 10) or tonumber(name:match("^#[xX](%x+)$") or "", 16)
  if value and value > 0 and value <= 0x10ffff and (value < 0xd800 or value > 0xdfff) then
    return vim.fn.nr2char(value)
  end
end

local boundary = { p = true, div = true, br = true, li = true, tr = true, section = true, blockquote = true }
function M.lines(text, xml)
  local result, map = {}, { rows = {}, size = 0, xml = xml }
  local chars, offsets = {}, {}
  local hidden, has_image
  local function newline()
    local line = table.concat(chars)
    if line:find("%S") then
      result[#result + 1] = line
      map.rows[#map.rows + 1] = offsets
    end
    chars, offsets = {}, {}
  end
  local function append(c)
    if c == "\r" or c == "\n" then
      newline()
    else
      chars[#chars + 1] = c
      offsets[#offsets + 1] = map.size
    end
  end
  -- 所有源字符都推进偏移，包括不显示的标签、注释和实体。
  local i = 1
  while i <= #text do
    local byte = text:byte(i)
    local finish
    if xml and byte == 60 then
      if text:sub(i, i + 3) == "<!--" then
        local _, last = text:find("-->", i + 4, true)
        finish = last
      else
        local _, last, closing, tag = text:find("^<(/?)([%w:!?]+)[^>]*>", i)
        if tag then
          finish = last
          tag = tag:lower()
          if hidden then
            if tag == hidden and closing == "/" then
              hidden = nil
            end
          elseif tag == "head" or tag == "style" or tag == "script" then
            if closing == "" then
              hidden = tag
            end
          elseif tag == "img" or tag == "image" then
            has_image = true
          elseif boundary[tag] or tag:match("^h%d$") then
            newline()
          end
        end
      end
    elseif xml and byte == 38 and not hidden then
      local _, last, name = text:find("^&([#%w]+);", i)
      local decoded = name and entity(name)
      if decoded then
        append(decoded)
        finish = last
      end
    end
    if finish then
      map.size = map.size + vim.fn.strchars(text:sub(i, finish))
      i = finish + 1
    else
      local length = byte < 128 and 1 or byte < 224 and 2 or byte < 240 and 3 or 4
      if not hidden then
        append(text:sub(i, i + length - 1))
      end
      map.size = map.size + 1
      i = i + length
    end
  end
  newline()
  if has_image and #result == 0 then
    return { "本章仅含图片，按 Tab 选择其他章节。" }, true
  end
  return result, false, map
end

return M
