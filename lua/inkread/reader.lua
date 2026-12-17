local window = require("inkread.window")
local storage = require("inkread.storage")
local position = require("inkread.position")
local M = { visible = window.visible }
local provider, current, pending, account, session
local focused = true
local sync_enabled, started, last_motion
local last_manual
local tick, flush, schedule_tick
local jobs = {}
local balances, baselines = {}, {}
local status = {}

function M.sync_status()
  if M.refresh_account() then
    return
  end
  local id = current and current.id or M.last
  vim.notify(not sync_enabled and "同步已关闭" or status[id] or "本次会话暂无同步记录")
end
local function now()
  return vim.uv.hrtime() / 1e9
end

local function identity()
  if provider.account then
    return provider.account()
  end
  return "custom"
end

local function active()
  return current and current.kind == "read" and not current.image and window.focused() and focused
end

local function accrue()
  if not started then
    return
  end
  local stop = math.min(now(), last_motion + 60)
  local id = current.id
  local seconds = math.max(0, stop - started)
  local book = storage.book(id)
  book.seconds = (book.seconds or 0) + seconds
  if sync_enabled and current.map and current.map.xml and not current.approximate then
    balances[id] = (balances[id] or 0) + seconds
    if seconds >= 1 then
      current.dirty = true
    end
  end
  started = nil
end

local function track()
  if not active() then
    return
  end
  local v = window.capture()
  local prev = current.view
  if prev and (prev.lnum ~= v.lnum or prev.col ~= v.col) then
    accrue()
    started = now()
    last_motion = started
    current.changed = os.time()
    current.dirty = true
    if current.map and current.map.xml and position.offset(current.lines, current.map, v) then
      current.approximate = false
    end
    schedule_tick()
  end
  current.view = v
end

local function checkpoint()
  if not current or current.kind ~= "read" or not window.visible() then
    return
  end
  track()
  accrue()
  local v = window.capture()
  local record = storage.book(current.id)
  record.title = current.title
  if current.changed then
    record.local_read = {
      chapter = current.toc[current.index].id,
      time = current.changed,
      view = v,
      offset = position.offset(current.lines, current.map, v),
      percent = position.book_percent(current, v),
    }
  end
  current.view = v
  M.last = current.id
  storage.save(current.id)
end

local function stop_tick()
  if tick then
    tick:stop()
    tick:close()
    tick = nil
  end
end

schedule_tick = function()
  if not sync_enabled or tick or not provider.report then
    return
  end
  tick = vim.defer_fn(function()
    tick = nil
    if not active() then
      return
    end
    local reading = started ~= nil
    checkpoint()
    flush(current)
    if reading and now() < last_motion + 60 then
      started = now()
      schedule_tick()
    end
  end, 60000)
end

local function leave(event)
  pending = nil
  checkpoint()
  stop_tick()
  if current then
    flush(current.reading or current)
  end
  if event and event.event == "VimLeavePre" and next(jobs) then
    -- 退出时给异步请求一个有限的收尾窗口。
    vim.wait(1500, function()
      return not next(jobs)
    end, 10)
  end
end

function M.refresh_account()
  if not provider then
    return false
  end
  local id, key = identity()
  if id == account and key == session then
    return false
  end
  pending = nil
  local enabled = sync_enabled
  sync_enabled = false
  window.reset()
  sync_enabled = enabled
  last_manual = nil
  current = nil
  balances, baselines, jobs = {}, {}, {}
  status = {}
  account, session = id, key
  M.last = storage.load(account)
  return true
end

function M.setup(source, options)
  pending = nil
  sync_enabled = false
  if current then
    window.reset()
    current = nil
  end
  provider = source or require("inkread.weread.client")
  sync_enabled = provider.report ~= nil and provider.progress ~= nil and (not options or options.sync ~= false)
  last_manual = nil
  balances, baselines, jobs = {}, {}, {}
  status = {}
  account, session = identity()
  M.last = storage.load(account)
end

local function ready()
  if not provider then
    M.setup()
  else
    M.refresh_account()
  end
end

function M.hide()
  pending = nil
  return window.hide()
end

function M.show(mode)
  ready()
  if not window.show(mode) then
    M.shelf()
  end
end

function M.toggle()
  if not M.hide() then
    M.show()
  end
end

local empty = { shelf = "书架为空", toc = "目录没有可用章节", chapter = "本章未解析出可读文字" }
local function fetch(action, args, accept)
  local function complete(err, rows, image, map)
    if pending ~= complete or M.refresh_account() then
      return
    end
    pending = nil
    if err or not vim.islist(rows) or #rows == 0 then
      vim.notify(type(err) == "string" and err or empty[action], vim.log.levels.WARN)
      return
    end
    for _, row in ipairs(rows) do
      local line = row
      if action ~= "chapter" then
        if type(row) ~= "table" or type(row.id) ~= "string" then
          return vim.notify("列表格式错误")
        end
        line = row.title
      end
      if type(line) ~= "string" or line:find("[\r\n]") then
        return vim.notify("阅读内容格式错误")
      end
    end
    accept(rows, image, map)
  end
  pending = complete
  args[#args + 1] = complete
  provider[action](unpack(args))
end

local function bind(buf)
  M.bind(buf)
  local api = vim.api
  api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = track })
  api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { buffer = buf, callback = checkpoint })
  api.nvim_create_autocmd({ "FocusLost", "FocusGained" }, {
    group = "InkreadPosition",
    callback = function(ev)
      if ev.event == "FocusLost" then
        checkpoint()
      end
      focused = ev.event == "FocusGained"
      if focused then
        M.refresh_account()
      end
    end,
  })
end

local function display(page, lines, view)
  if page.kind == "toc" or (current and current.reading == page) then
    pending = nil
    checkpoint()
    stop_tick()
  else
    leave()
  end
  -- 离开正文会保存最新位置，回到书架时直接使用这次保存的进度。
  if page.kind == "shelf" then
    page.books = vim.tbl_map(function(book)
      local percent = storage.percent(book.id, book.read_time)
      return percent and vim.tbl_extend("force", book, { progress = percent }) or book
    end, page.books)
  end
  current = page
  window.draw(lines, view, bind, leave, page)
  page.view = window.capture()
end

function M.shelf()
  ready()
  fetch("shelf", {}, function(books)
    display(
      { kind = "shelf", books = books },
      vim.tbl_map(function(b)
        return b.title
      end, books)
    )
  end)
end

local function load_chapter(id, toc, index, record, opening)
  local uid = toc[index].id
  fetch("chapter", { id, uid }, function(lines, image, map)
    if opening and not record and image and toc[2] then
      return load_chapter(id, toc, 2, nil, true)
    end
    local view, exact = position.restore(lines, map, record)
    if record and record.offset and view and not exact then
      vim.notify("原文位置有变化，已定位到附近段落", vim.log.levels.INFO)
    end
    if record and not view and not image then
      vim.notify("无法定位原段落，已打开对应章节", vim.log.levels.INFO)
    end
    local page = {
      kind = "read",
      id = id,
      title = storage.book(id).title,
      toc = toc,
      index = index,
      lines = lines,
      image = image,
      map = map,
      approximate = record and not exact,
    }
    if not opening and not image then
      page.changed = os.time()
    end
    display(page, lines, view)
  end)
end

function M.chapter(index)
  pending = nil
  if M.refresh_account() or not current or not current.toc or not current.toc[index] then
    return
  end
  load_chapter(current.id, current.toc, index, nil, false)
end

local function resolve(id, toc, err, remote)
  local book = storage.book(id)
  baselines[id] = nil
  if remote and position.index(toc, remote) then
    book.cloud =
      { chapter = remote.chapter, time = position.time(remote.time), offset = remote.offset, percent = remote.percent }
    if book.cloud.time and book.cloud.offset then
      baselines[id] = book.cloud
    end
  elseif err then
    remote = book.cloud
    -- 开书时网络异常不应锁死整次阅读。写入前仍必须重新查询并比对。
    if remote and remote.time and remote.offset then
      baselines[id] = remote
    elseif not remote then
      baselines[id] = false
    end
  elseif not remote then
    baselines[id] = false
  end
  local function chosen(record)
    if pending ~= chosen or M.refresh_account() then
      return
    end
    pending = nil
    load_chapter(id, toc, position.index(toc, record) or 1, record, true)
  end
  pending = chosen
  position.choose(toc, book.local_read, remote, chosen)
end

function M.open(id)
  ready()
  checkpoint()
  fetch("toc", { id }, function(toc)
    if not provider.progress then
      return resolve(id, toc)
    end
    local function received(err, remote)
      if pending ~= received or M.refresh_account() then
        return
      end
      resolve(id, toc, err, remote)
    end
    pending = received
    vim.defer_fn(function()
      received("timeout")
    end, 4500)
    local ok = pcall(provider.progress, id, received)
    if not ok then
      received("failed")
    end
  end)
end

function M.resume()
  ready()
  if M.last then
    M.open(M.last)
  else
    M.shelf()
  end
end

-- 同一本书串行上报。离开正文时保留当时的视图，不能从下一章取位置或摘要。
local function dispatch(job)
  local id = job.id
  local task = job.next
  local baseline = baselines[id]
  local prior = baseline and { chapter = baseline.chapter, offset = baseline.offset, time = baseline.time }
  local function acknowledged()
    return { chapter = task.page.toc[task.page.index].id, offset = task.offset, acknowledged = os.time(), prior = prior }
  end
  local function valid()
    if jobs[id] ~= job or baselines[id] ~= baseline then
      return false
    end
    local owner, key = identity()
    return owner == account and key == session
  end
  local seconds = math.floor(balances[id] or 0)
  status[id] = "正在核对云端进度"
  local function finish(ok, reason, failure)
    if jobs[id] ~= job then
      return
    end
    if not valid() then
      jobs[id] = nil
      return
    end
    if not ok then
      jobs[id] = nil
      if failure == "conflict" then
        baselines[id] = nil
      elseif not job.sent or failure == "unsent" or failure == "rejected" then
        if job.sent then
          balances[id] = (balances[id] or 0) + seconds
        end
        -- 仅在确定没有计入时保留待发时长。继续阅读或手动同步时重新预检。
        local reading = current and (current.reading or current)
        if reading and reading.id == id and reading.changed then
          reading.dirty = true
        end
      end
      status[id] = reason or "同步未确认，未自动重试"
      vim.notify(status[id], vim.log.levels.WARN)
      return
    end
    baselines[id] = acknowledged()
    status[id] = ("服务端已应答 · 章节 %s · 偏移 %d · 本次提交 %d 秒 · %s"):format(
      baselines[id].chapter,
      task.offset,
      seconds,
      os.date("%H:%M:%S")
    )
    if task.manual then
      vim.notify("进度已发送")
    end
    if job.next then
      dispatch(job)
    else
      jobs[id] = nil
    end
  end
  job.next = nil
  job.sent = false
  provider.report(task.page, task.offset, seconds, function(send)
    if not valid() then
      return finish(false)
    end
    provider.progress(id, function(err, remote)
      if not valid() then
        return finish(false)
      end
      if err then
        return finish(false, "进度查询失败，保留待同步时长，可用 :InkreadSync 重试", "unsent")
      end
      if baseline and (not remote or not remote.time or not remote.offset) then
        return finish(false, "云端进度不完整，暂缓同步", "unsent")
      end
      local old = baseline and baseline.prior
      if
        old
        and old.time
        and remote.time == old.time
        and remote.chapter == old.chapter
        and remote.offset == old.offset
        and (remote.chapter ~= baseline.chapter or remote.offset ~= baseline.offset)
      then
        return finish(false, "云端仍返回上次提交前的位置，暂缓同步", "unsent")
      end
      if
        (not baseline and remote)
        or (
          baseline
          and (
            (baseline.time and remote.time ~= baseline.time)
            or remote.chapter ~= baseline.chapter
            or remote.offset ~= baseline.offset
            -- 上次提交的应答时间可能晚于排队中的光标动作，不能将自己的回显当成手机抢先更新。
            or (remote.time >= task.page.changed and (not baseline.acknowledged or remote.time > baseline.acknowledged))
          )
        )
      then
        return finish(
          false,
          "云端位置已变化或无法确认，已停止同步，请重新打开本书",
          "conflict"
        )
      end
      -- 发送前即扣除本批时长，超时也不重放。
      if task.manual then
        last_manual = now()
      end
      balances[id] = (balances[id] or 0) - seconds
      job.sent = true
      status[id] = "正在提交进度和阅读时长"
      send(valid, function()
        if valid() then
          -- 进入阅读已被接受，即使后面的时长请求失败，服务端也可能已更新位置。
          baseline = acknowledged()
          baselines[id] = baseline
        end
      end)
    end)
  end, finish)
end

flush = function(page, manual)
  if not sync_enabled or not account or not page or page.kind ~= "read" then
    return
  end
  local id = page.id
  local offset = position.offset(page.lines, page.map, page.view)
  if not page.dirty or not offset or baselines[id] == nil or not page.map.xml or page.approximate then
    if manual then
      vim.notify("尚无可安全同步的位置，请重新选书并阅读后再试")
    end
    return
  end
  local owner, key = identity()
  if owner ~= account or key ~= session then
    return
  end
  page.dirty = false
  local snapshot = vim.tbl_extend("force", page, { view = vim.deepcopy(page.view) })
  local task = { page = snapshot, offset = offset, manual = manual }
  if jobs[id] then
    jobs[id].next = task
  else
    jobs[id] = { id = id, next = task }
    dispatch(jobs[id])
  end
end

function M.sync()
  if not sync_enabled then
    return vim.notify("同步已关闭")
  end
  if M.refresh_account() or not active() or pending then
    return
  end
  if last_manual and now() - last_manual < 30 then
    return vim.notify("请稍后再同步")
  end
  checkpoint()
  flush(current, true)
end

function M.import()
  if M.refresh_account() or not current or current.kind ~= "read" or not account then
    return
  end
  local page = current
  local record = storage.legacy(page.id)
  local index = position.index(page.toc, record)
  if not index then
    return vim.notify("本书无可用的旧位置")
  end
  if vim.fn.confirm("旧位置无法确认账号，是否将该位置用于当前账号？", "&Yes\n&No", 2) == 1 then
    load_chapter(page.id, page.toc, index, record, false)
  end
end

function M.select()
  if M.refresh_account() or not current then
    return
  end
  local n = vim.fn.line(".")
  if current.kind == "shelf" then
    local book = current.books[n]
    storage.book(book.id).title = book.title
    M.open(book.id)
  elseif current.kind == "toc" then
    M.chapter(n)
  end
end

function M.directory()
  pending = nil
  if M.refresh_account() or not current then
    return
  end
  if current.kind == "read" then
    local titles = vim.tbl_map(function(c)
      return c.title
    end, current.toc)
    display(
      { kind = "toc", toc = current.toc, reading = current, id = current.id },
      titles,
      { lnum = current.index, col = 0 }
    )
  elseif current.kind == "toc" then
    local page = current.reading
    display(page, page.lines, page.view)
  end
end

function M.turn(delta)
  if current and current.kind == "read" then
    M.chapter(current.index + delta)
  end
end

return M
