local digest = require("inkread.weread.md5")
local bit = require("bit")
local M = { version = "1.0.7", origin = "https://weread.qq.com" }
M.user_agent =
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/135.0.0.0 Safari/537.36"

function M.encode(value)
  local raw = tostring(value)
  local hash = digest(raw)
  local numeric = raw:match("^%d+$")
  local groups = {}
  local function append(hex)
    groups[#groups + 1] = ("%02x%s"):format(#hex, hex)
  end
  if numeric then
    for offset = 1, #raw, 9 do
      append(("%x"):format(tonumber(raw:sub(offset, offset + 8))))
    end
  else
    append((raw:gsub(".", function(char)
      return ("%x"):format(char:byte())
    end)))
  end
  local id = hash:sub(1, 3) .. (numeric and "32" or "42") .. hash:sub(31) .. table.concat(groups, "g")
  id = id .. hash:sub(1, math.max(0, 20 - #id))
  return id .. digest(id):sub(1, 3)
end

-- 签名按键名排序，从末尾两字节一组，奇数长度时跳过首字节。
local function signature(fields)
  local pairs_list = {}
  local names = vim.tbl_keys(fields)
  table.sort(names)
  for _, name in ipairs(names) do
    local escaped = tostring(fields[name]):gsub("[^%w_.~%-]", function(c)
      return ("%%%02X"):format(c:byte())
    end)
    pairs_list[#pairs_list + 1] = name .. "=" .. escaped
  end
  local query = table.concat(pairs_list, "&")
  local odd, even = 0x15051505, 0x15051505
  for pos = #query - 1, 1, -2 do
    local left, right = query:byte(pos, pos + 1)
    odd = bit.bxor(odd, bit.lshift(left, pos % 30))
    even = bit.bxor(even, bit.lshift(right, (#query - pos) % 30))
  end
  return ("%x"):format(bit.band(odd, 0x7fffffff) + bit.band(even, 0x7fffffff))
end

function M.session(book, chapter)
  local b, c = M.encode(book), M.encode(chapter)
  local url = M.origin .. "/web/reader/" .. b .. "k" .. c
  local function params(ps, last)
    local now = os.time()
    local pc = M.encode(now)
    if pc == ps then
      now = now + 1
      pc = M.encode(now)
    end
    local nonce = math.random(0, 9999)
    local body = {
      b = b,
      c = c,
      ps = ps,
      pc = pc,
      ct = tostring(now),
      r = tostring(nonce * nonce),
      st = 0,
      prevChapter = false,
      sc = last and 0 or 1,
    }
    body.s = signature(body)
    return body
  end
  return url, params
end

-- 网页阅读上报使用应用标识、秒级 ct 和毫秒级 ts。签名覆盖除 s 外的所有字段。
function M.report(page, offset, seconds, ps, pc, token)
  local ch = page.toc[page.index]
  if not ch.idx or not ch.words or ch.words <= 0 or not ps or not token then
    return
  end
  local total, before = 0, 0
  for i, item in ipairs(page.toc) do
    if not item.words or item.words < 0 then
      return
    end
    if i < page.index then
      before = before + item.words
    end
    total = total + item.words
  end
  local prefix, hash = {}, 0
  for word in M.user_agent:gmatch("%S+") do
    if #prefix >= 12 then
      break
    end
    prefix[#prefix + 1] = #word % 10
  end
  for i = 1, #M.user_agent do
    hash = bit.band(hash * 131 + M.user_agent:byte(i), 0x7fffffff)
  end
  local sec, usec = vim.uv.gettimeofday()
  local body = {
    appId = "wb" .. table.concat(prefix) .. "h" .. hash,
    b = M.encode(page.id),
    c = M.encode(ch.id),
    ci = ch.idx,
    co = offset,
    sm = vim.fn.strcharpart(vim.trim(page.lines[page.view.lnum]), 0, 20),
    pr = math.floor(100 * (before + ch.words * offset / page.map.size) / total),
    ct = sec,
    ps = ps,
    pc = (not pc or tonumber(pc) == 0) and M.encode(sec) or pc,
  }
  -- 进入阅读只声明位置，不携带时长及其签名。0 秒仍是正式的进度报告。
  if seconds ~= nil then
    body.rt = seconds
    body.ts = sec * 1000 + math.floor(usec / 1000)
    body.rn = math.random(0, 999)
    body.sg = vim.fn.sha256(tostring(body.ts) .. body.rn .. token)
  end
  body.s = signature(body)
  return body
end

return M
