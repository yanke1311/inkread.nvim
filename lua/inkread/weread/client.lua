local wire = require("inkread.weread.protocol")
local decoder = require("inkread.weread.decoder")
local M = {}
local gateway = "https://i.weread.qq.com/api/agent/gateway"
local session = require("inkread.weread.session")
local announced = false

local function object(raw)
  local ok, value = pcall(vim.json.decode, raw)
  if not ok or type(value) ~= "table" then
    return
  end
  if tonumber(value.errcode or value.errCode or 0) == 0 then
    return value
  end
end

function M.account()
  local info = session.load()
  if not info then
    return
  end
  local vid = tostring(info.vid or "")
  return vid:match("^%d+$") and "weread:" .. vid or nil, info.identity
end

-- 请求头和正文从标准输入传递，固定 HTTPS 目标，不跟随重定向。
local renewal = wire.origin .. "/web/login/renewal"
local report_url = wire.origin .. "/web/book/read"
local function request(info, url, body, ref, finish)
  local argv = {
    "curl",
    "-q",
    "--silent",
    "--compressed",
    "--max-time",
    body and body.api_name == "/book/getprogress" and "4" or "25",
    "--config",
    "-",
    "--user-agent",
    wire.user_agent,
  }
  local input = {}
  if url == gateway then
    argv[#argv + 1] = "--fail"
    input[1] = 'header = "Authorization: Bearer ' .. info.api_key .. '"'
  else
    vim.list_extend(argv, { "--include", "--suppress-connect-headers" })
    if info.cookie then
      input[1] = 'header = "Cookie: ' .. info.cookie .. '"'
    else
      vim.list_extend(argv, { "--cookie", session.jar })
    end
    vim.list_extend(argv, { "--referer", ref, "--header", "Origin: " .. wire.origin })
  end
  if body then
    local json = vim.json.encode(body):gsub("\\", "\\\\"):gsub('"', '\\"')
    input[#input + 1] = 'data-binary = "' .. json .. '"'
    vim.list_extend(argv, {
      "--header",
      "Content-Type: application/json;charset=UTF-8",
      "--header",
      "Accept: application/json, text/plain, */*",
    })
  else
    vim.list_extend(argv, { "--header", "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" })
  end
  argv[#argv + 1] = url
  local function receive(result)
    if result.code ~= 0 or not result.stdout or result.stdout == "" then
      return finish("请求失败，请检查网络和登录状态")
    end
    local raw = result.stdout
    if url ~= gateway then
      local changes, code
      raw, changes, code = session.response(raw)
      -- 阅读页可能以 HTTP 200 清除登录 Cookie。保留原凭据供续期，不将删除指令落盘。
      if changes.wr_vid and changes.wr_vid ~= tostring(info.vid) then
        return finish("登录账号已变化，请重新打开书籍")
      end
      local expired = code == 401 or changes.wr_vid == false or changes.wr_skey == false
      if raw:match("^%s*{") then
        local ok, data = pcall(vim.json.decode, raw)
        expired = expired or (ok and type(data) == "table" and tonumber(data.errCode or data.errcode) == -2012)
      end
      if expired then
        return finish("网页会话已过期，请执行 :InkreadLogin 重新扫码", nil, true)
      end
      if code and (code < 200 or code >= 300) then
        return finish("网页请求失败，HTTP " .. code)
      end
      if url == renewal then
        local result = object(raw)
        if not result or not (result.succ == true or tonumber(result.succ) == 1) then
          return finish("续期失败，请执行 :InkreadLogin 重新扫码")
        end
      end
      local updated, problem = session.update(info, changes)
      if not updated then
        return finish(problem)
      end
    end
    finish(nil, raw)
  end
  if not pcall(vim.system, argv, { stdin = table.concat(input, "\n") .. "\n" }, vim.schedule_wrap(receive)) then
    finish("无法启动 curl")
  end
end

-- 并发分片共用一次续期。只有明确过期的只读请求可重试一次，时长请求不重放。
local refreshing = {}
local function send(url, body, ref, finish)
  local sent = session.load()
  if not sent then
    return finish("请执行 :InkreadLogin 扫码登录")
  end
  request(sent, url, body, ref, function(err, raw, expired)
    if not expired or not sent.own then
      return finish(err, raw, expired)
    end
    local id = sent.identity
    local function resume(problem)
      local latest = session.load()
      if not latest or latest.identity ~= id then
        return finish("登录会话已变化，请重新打开书籍", nil, true)
      end
      if problem then
        return finish(problem, nil, true)
      end
      if url == report_url then
        return finish("会话已更新，请重新同步", nil, true)
      end
      request(latest, url, body, ref, finish)
    end
    local current = session.load()
    if not current or current.identity ~= id then
      return finish("登录会话已变化")
    end
    if refreshing[id] then
      table.insert(refreshing[id], resume)
      return
    end
    if current.cookie ~= sent.cookie then
      return resume()
    end
    if not (";" .. current.cookie):find(";%s*wr_rt=[^;]+") then
      return finish(err, nil, true)
    end
    refreshing[id] = { resume }
    request(current, renewal, { rq = "%2Fweb%2Fbook%2Fread", ql = false }, wire.origin .. "/", function(problem)
      local waiting = refreshing[id]
      refreshing[id] = nil
      for _, callback in ipairs(waiting) do
        callback(problem)
      end
    end)
  end)
end

local function catalog(book, done)
  local field = book and "chapters" or "books"
  local key = book and "chapterUid" or "bookId"
  local query =
    { api_name = book and "/book/chapterinfo" or "/shelf/sync", bookId = book, skill_version = wire.version }
  send(gateway, query, nil, function(err, raw)
    if err then
      return done(err)
    end
    local data = object(raw)
    if not data or not vim.islist(data[field]) then
      return done("微信读书未返回列表，请检查授权")
    end
    if data.upgrade_info and not announced then
      announced = true
      vim.notify("微信读书提示 Skill 有更新", vim.log.levels.INFO)
    end
    local items = {}
    for order, entry in ipairs(data[field]) do
      local id = type(entry) == "table" and entry[key]
      if type(id) == "number" or type(id) == "string" and id ~= "" then
        local title = type(entry.title) == "string" and entry.title:gsub("[\r\n]+", " ") or ""
        items[#items + 1] = {
          id = tostring(id),
          title = title ~= "" and title or "（无标题）",
          idx = tonumber(entry.chapterIdx),
          words = tonumber(entry.wordCount),
          read_time = not book and (tonumber(entry.readUpdateTime) or 0) or nil,
          progress = not book and (tonumber(entry.progress) or ((entry.finishReading == true or tonumber(
            entry.finishReading
          ) == 1) and 100)) or nil,
          order = not book and order or nil,
        }
      end
    end
    if not book then
      -- Lua 的排序不稳定，同一阅读时间保留接口中的相对顺序。
      table.sort(items, function(a, b)
        if a.read_time == b.read_time then
          return a.order < b.order
        end
        return a.read_time > b.read_time
      end)
    end
    done(nil, items)
  end)
end

function M.shelf(done)
  catalog(nil, done)
end
function M.toc(book, done)
  catalog(book, done)
end

function M.progress(book, done)
  send(gateway, { api_name = "/book/getprogress", bookId = book, skill_version = wire.version }, nil, function(err, raw)
    if err then
      return done(err)
    end
    local data = object(raw)
    if not data then
      return done("云端进度不可用")
    end
    local row = data.book
    if row == nil then
      return done("云端进度结构异常")
    end
    if row == vim.NIL then
      return done(nil, nil)
    end
    if type(row) ~= "table" or (row.bookId ~= nil and tostring(row.bookId) ~= book) then
      return done("进度与书籍不匹配")
    end
    local uid = row.chapterUid
    if not next(row) then
      return done(nil, nil)
    end
    if type(uid) ~= "number" and type(uid) ~= "string" or tostring(uid) == "" then
      return done("无效的章节标识")
    end
    local offset = tonumber(row.chapterOffset)
    if offset and (offset < 0 or offset % 1 ~= 0) then
      offset = nil
    end
    done(nil, {
      chapter = tostring(uid),
      offset = offset,
      time = require("inkread.position").time(row.updateTime),
      summary = row.summary,
      percent = tonumber(row.progress),
    })
  end)
end

-- e_0 同时标识格式。其余两片可并发，按编号拼接，不依赖响应顺序。
local function collect(fetch, first, done)
  local xml = not first:match("^%s*{")
  if not xml then
    local info = object(first)
    if not info or not (info.bookId or info.chapterUid or info.title) then
      return done("章节不可用，请检查登录状态和阅读权限")
    end
  end
  local parts = xml and { first } or {}
  local remaining = 2
  for slot, name in ipairs(xml and { "e_1", "e_3" } or { "t_0", "t_1" }) do
    fetch(name, slot == 2, function(err, data)
      if remaining == 0 then
        return
      end
      if err then
        remaining = 0
        return done(err)
      end
      if name ~= "t_1" or not data:match("^%s*{%s*}%s*$") then
        parts[slot + (xml and 1 or 0)] = data
      end
      remaining = remaining - 1
      if remaining == 0 then
        local text = decoder.decode(parts)
        if not text then
          return done("章节校验失败")
        end
        done(nil, decoder.lines(text, xml))
      end
    end)
  end
end

function M.chapter(book, uid, done)
  local page, params = wire.session(book, uid)
  send(page, nil, wire.origin .. "/", function(err, html)
    if err then
      return done(err)
    end
    local ps = html:match([["psvts"%s*:%s*"([^"]+)"]])
    if not ps then
      return done("无法取得阅读会话，请检查网页登录状态")
    end
    local function fetch(name, last, cb)
      send(wire.origin .. "/web/book/chapter/" .. name, params(ps, last), page, cb)
    end
    fetch("e_0", false, function(problem, first)
      if problem then
        return done(problem)
      end
      collect(fetch, first, done)
    end)
  end)
end

-- 同一份目录对应一次开书，切书或重登后的新目录需要重新进入阅读。
local entered = setmetatable({}, { __mode = "k" })

local function accepted(raw)
  local result = raw and object(raw)
  return result
    and (result.succ == true or tonumber(result.succ) == 1 or (result.succ == nil and tonumber(result.synckey) ~= nil))
end

function M.report(page, offset, seconds, preflight, done)
  local info = session.load()
  if not info or not info.own or not info.cookie or not info.vid then
    return done(false, "同步需要独立扫码会话", "unsent")
  end
  local url = wire.session(page.id, page.toc[page.index].id)
  send(url, nil, wire.origin .. "/", function(err, html)
    if err then
      return done(false, "获取阅读会话失败，未提交时长", "unsent")
    end
    local function field(name)
      return html:match('"' .. name .. '"%s*:%s*"([^"]+)"')
    end
    local ps, pc, token = field("psvts"), field("pclts"), field("token")
    local enter = wire.report(page, offset, nil, ps, pc, token)
    if not enter then
      return done(false, "章节或阅读会话信息不足，未提交时长", "unsent")
    end
    preflight(function(valid, on_enter)
      local function report()
        if not valid() then
          return done(false, "阅读会话已变化", "unsent")
        end
        local body = wire.report(page, offset, seconds, ps, pc, token)
        send(report_url, body, url, function(problem, raw, expired)
          if accepted(raw) then
            return done(true)
          end
          entered[page.toc] = nil
          if expired then
            return done(false, problem, "rejected")
          end
          local ok, data = pcall(vim.json.decode, raw or "")
          local code = ok and type(data) == "table" and tonumber(data.errCode or data.errcode)
          if code and code ~= 0 then
            return done(false, "服务端拒绝上报，错误码 " .. code, "rejected")
          end
          done(false, problem and "上报网络异常，结果未确认" or "同步未确认，未自动重试")
        end)
      end
      local previous = entered[page.toc]
      if previous and os.time() - previous < 900 then
        return report()
      end
      send(report_url, enter, url, function(problem, raw)
        if not accepted(raw) then
          return done(false, problem or "进入阅读未获确认，未提交时长", "unsent")
        end
        if not valid() then
          return done(false, "阅读会话已变化", "unsent")
        end
        on_enter()
        entered[page.toc] = os.time()
        report()
      end)
    end)
  end)
end

return M
