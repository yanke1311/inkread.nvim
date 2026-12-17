local uv = vim.uv
local folder = vim.fn.stdpath("data") .. "/inkread"
local legacy = vim.fn.stdpath("data") .. "/weread/"
local M = { path = folder .. "/session.json", jar = legacy .. "cookies.txt" }
local compatibility

function M.safe(value)
  return type(value) == "string" and value ~= "" and not value:find('[%c"\\;]')
end

function M.header(values)
  local parts = {}
  for name, value in pairs(values) do
    parts[#parts + 1] = name .. "=" .. value
  end
  table.sort(parts)
  return table.concat(parts, "; ")
end

local function parse(header)
  local values = {}
  for name, value in header:gmatch("([%w_%-]+)=([^;]*)") do
    values[name] = value
  end
  return values
end

-- 登录标识在重新扫码时更新，服务端正常轮换 Cookie 时保持不变。
function M.save(key, cookies, generation)
  local data =
    vim.json.encode({ api_key = key, cookie = M.header(cookies), generation = generation or tostring(uv.hrtime()) })
  if not pcall(vim.fn.mkdir, folder, "p", 448) then
    return false
  end
  local fd, tmp = uv.fs_mkstemp(folder .. "/session.XXXXXX")
  if not fd then
    return false
  end
  local written = uv.fs_write(fd, data, 0)
  uv.fs_close(fd)
  if written == #data and uv.fs_rename(tmp, M.path) then
    return true
  end
  uv.fs_unlink(tmp)
  return false
end

function M.load()
  local own = vim.fn.filereadable(M.path) == 1
  local ok, info = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(own and M.path or legacy .. "credentials.json"), "\n"))
  end)
  if not ok or type(info) ~= "table" or not M.safe(info.api_key) then
    return
  end
  info.own = own
  if own then
    if type(info.cookie) ~= "string" or info.cookie == "" or info.cookie:find('[%c"\\]') then
      return
    end
    info.vid = parse(info.cookie).wr_vid
    info.generation = info.generation or vim.fn.sha256(info.cookie)
  else
    info.vid = type(info.account) == "table" and info.account.user_vid
      or type(info.cookies) == "table" and info.cookies.wr_vid
    info.generation = "legacy"
    info.cookie = nil
  end
  info.identity = vim.fn.sha256(info.api_key .. "\n" .. tostring(info.vid) .. "\n" .. tostring(info.generation))
  if not own and compatibility and compatibility.identity == info.identity then
    info.cookie = compatibility.cookie
  end
  return info
end

-- 首次收到更新后才把兼容模式下的 Netscape Cookie 合并到内存，不写回原文件。
local function legacy_values()
  local values = {}
  if vim.fn.filereadable(M.jar) == 0 then
    return values
  end
  for _, line in ipairs(vim.fn.readfile(M.jar)) do
    local fields = vim.split(line:gsub("^#HttpOnly_", ""), "\t", { plain = true })
    local host = fields[1]:gsub("^%.", "")
    local expiry = tonumber(fields[5])
    if
      (host == "weread.qq.com" or (host == "qq.com" and fields[2] == "TRUE"))
      and fields[3] == "/"
      and expiry
      and (expiry == 0 or expiry > os.time())
      and M.safe(fields[7])
      and fields[6]:match("^[%w_%-]+$")
    then
      values[fields[6]] = fields[7]
    end
  end
  return values
end

-- curl --include 可能在最终响应之前输出 1xx 临时响应。
function M.response(raw)
  local changes = {}
  local code
  while raw:match("^HTTP/") do
    local headers, body = raw:match("^(HTTP/.-)\r?\n\r?\n(.*)$")
    if not headers then
      break
    end
    raw = body
    code = tonumber(headers:match("^HTTP/%S+ (%d+)"))
    if not code or code >= 200 then
      if code and code < 300 then
        for line in headers:gmatch("[^\r\n]+") do
          local field, name, value, attrs = line:match("^([^:]+):%s*([%w_%-]+)=([^;]*)(.*)$")
          if field and field:lower() == "set-cookie" then
            attrs = attrs:lower()
            local domain = attrs:match(";%s*domain=%.?([^;%s]+)")
            local path = attrs:match(";%s*path=([^;%s]+)")
            local age = tonumber(attrs:match(";%s*max%-age=([%-0-9]+)"))
            if (not domain or domain == "weread.qq.com" or domain == "qq.com") and (not path or path == "/") then
              if value == "" or (age and age <= 0) then
                changes[name] = false
              elseif M.safe(value) then
                changes[name] = value
              end
            end
          end
        end
      end
      break
    end
  end
  return raw, changes, code
end

function M.update(sent, changes)
  local current = M.load()
  if not current or sent.identity ~= current.identity then
    return false, "登录会话已变化，请重新打开书籍"
  end
  if not next(changes) then
    return true
  end
  local before = sent.cookie and parse(sent.cookie) or legacy_values()
  local after = current.cookie and parse(current.cookie) or vim.deepcopy(before)
  local changed = false
  for name, value in pairs(changes) do
    if name == "wr_vid" and value ~= tostring(current.vid) then
      return false, "登录账号已变化，请重新打开书籍"
    end
    -- 只合并本请求发出后没有被其他响应更新过的项，迟到的响应不能回滚新值。
    if after[name] == before[name] and after[name] ~= (value or nil) then
      after[name] = value or nil
      changed = true
    end
  end
  if not changed then
    return true
  end
  if current.own then
    if not M.save(current.api_key, after, current.generation) then
      return false, "登录会话保存失败，请检查数据目录权限及磁盘空间"
    end
    return true
  end
  compatibility = { identity = current.identity, cookie = M.header(after) }
  return true
end

return M
