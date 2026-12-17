local M = {}

-- updateTime 为 Unix 秒。毫秒来源先归一，异常时间不参与自动裁决。
function M.time(value)
  local n = tonumber(value)
  if not n then
    return
  end
  if n >= 1e12 then
    n = n / 1000
  end
  if n > 0 and n <= os.time() + 60 then
    return math.floor(n)
  end
end

function M.index(toc, record)
  if type(record) ~= "table" then
    return
  end
  for i, item in ipairs(toc) do
    if item.id == record.chapter then
      return i
    end
  end
end

function M.choose(toc, here, remote, done)
  local a, b = M.index(toc, here), M.index(toc, remote)
  if not a then
    return done(b and remote or nil)
  end
  if not b then
    return done(here)
  end
  local t, u = M.time(here.time), M.time(remote.time)
  if t and u and t ~= u then
    return done(t > u and here or remote)
  end
  if a == b and here.offset ~= nil and here.offset == remote.offset then
    return done(here)
  end
  local function label(source, i, record)
    local stamp = M.time(record.time)
    return source
      .. " · "
      .. toc[i].title
      .. " · "
      .. (stamp and os.date("%F %T", stamp) or "时间未知")
      .. (record.offset and " · 偏移 " .. record.offset or "")
  end
  vim.ui.select(
    { label("本机", a, here), label("云端", b, remote) },
    { prompt = "进度先后不明，选择本次阅读位置" },
    function(_, i)
      if i then
        done(i == 1 and here or remote)
      end
    end
  )
end

local function view(row, col)
  return { lnum = row, col = col, topline = row, leftcol = 0 }
end

-- map.rows 的下标为可见字符序号，值为原文零基 Unicode 码点偏移。
function M.offset(lines, map, v)
  local row = map and map.rows[v.lnum]
  if row and lines[v.lnum] then
    return row[vim.str_utfindex(lines[v.lnum], "utf-32", v.col, false) + 1]
  end
end

function M.restore(lines, map, record)
  if not record then
    return
  end
  local target = tonumber(record.offset)
  local nearest
  local old = record.view
  local clean
  if type(old) == "table" and type(old.lnum) == "number" and lines[old.lnum] then
    clean = {}
    for k in pairs(vim.fn.winsaveview()) do
      local n = old[k]
      if type(n) == "number" and n >= 0 and n < 2147483648 then
        clean[k] = math.floor(n)
      end
    end
    if target and clean.col and M.offset(lines, map, clean) == target then
      return clean, true
    end
  end
  local summary = record.summary
  local match
  if type(summary) == "string" and vim.fn.strchars(summary) >= 4 then
    for i, line in ipairs(lines) do
      local start = line:find(summary, 1, true)
      if start then
        if match or line:find(summary, start + 1, true) then
          match = nil
          break
        end
        match = view(i, start - 1)
      end
    end
  end
  if map and target and target >= 0 and target < map.size then
    for i, row in ipairs(map.rows) do
      if row[#row] >= target then
        for j, n in ipairs(row) do
          if n >= target then
            local cursor = view(i, vim.str_byteindex(lines[i], "utf-32", j - 1))
            if n == target then
              if match and match.lnum ~= i then
                return match, false
              end
              return cursor, true
            end
            nearest = cursor
            break
          end
        end
        break
      end
    end
  end
  return match or nearest or clean, false
end

function M.book_percent(page, v)
  local map = page.map
  if not map or not map.size or map.size <= 0 then
    return
  end
  local offset = M.offset(page.lines, map, v)
  if not offset or type(page.toc[page.index].words) ~= "number" or page.toc[page.index].words <= 0 then
    return
  end
  if not page.total then
    local total, before = 0, 0
    for i, c in ipairs(page.toc) do
      if type(c.words) ~= "number" or c.words < 0 then
        return
      end
      if i < page.index then
        before = before + c.words
      end
      total = total + c.words
    end
    page.total, page.before = total, before
  end
  return math.floor(100 * (page.before + page.toc[page.index].words * offset / map.size) / page.total)
end

return M
