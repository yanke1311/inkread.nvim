local api = vim.api
local uv = vim.uv
local wire = require("inkread.weread.protocol")
local origin = wire.origin
local landing = "/r/weread-skills"
local session = require("inkread.weread.session")
local M = { path = session.path }
local active
local safe = session.safe

local function finish(s, message, success)
  if active ~= s then
    return
  end
  active = nil
  if s.timer then
    s.timer:stop()
    s.timer:close()
  end
  if s.job and s.job.kill then
    pcall(s.job.kill, s.job, 15)
  end
  if s.win and api.nvim_win_is_valid(s.win) then
    api.nvim_win_close(s.win, true)
  end
  if message then
    vim.notify(message, success and vim.log.levels.INFO or vim.log.levels.WARN)
  end
end

local function run(s, argv, input, cb)
  local ok, job = pcall(
    vim.system,
    argv,
    { stdin = input },
    vim.schedule_wrap(function(result)
      if active ~= s then
        return
      end
      s.job = nil
      if result.code == 28 and s.polling then
        return cb("")
      end
      if result.code ~= 0 or not result.stdout then
        return finish(s, "登录请求失败，请重试")
      end
      cb(result.stdout)
    end)
  )
  if not ok then
    return finish(s, "无法启动 " .. argv[1])
  end
  s.job = job
end

-- 登录期间仅在内存中传递 Cookie。查询参数、验证码和授权头不进入进程参数。
local function get(s, path, cb)
  local config = { 'url = "' .. origin .. path .. '"', 'referer = "' .. origin .. landing .. '"' }
  if next(s.cookies) then
    config[#config + 1] = 'header = "Cookie: ' .. session.header(s.cookies) .. '"'
  end
  if s.verified then
    config[#config + 1] = 'header = "X-Vid: ' .. s.cookies.wr_vid .. '"'
    config[#config + 1] = 'header = "X-Skey: ' .. s.cookies.wr_skey .. '"'
  end
  run(
    s,
    {
      "curl",
      "-q",
      "--silent",
      "--fail",
      "--compressed",
      "--include",
      "--suppress-connect-headers",
      "--user-agent",
      wire.user_agent,
      "--header",
      "Origin: " .. origin,
      "--max-time",
      s.polling and "60" or "20",
      "--config",
      "-",
    },
    table.concat(config, "\n") .. "\n",
    function(raw)
      local changes
      raw, changes = session.response(raw)
      for name, value in pairs(changes) do
        if s.verified and name == "wr_vid" and value ~= s.cookies.wr_vid then
          return finish(s, "登录账户不一致")
        end
        s.cookies[name] = value or nil
      end
      if path == landing then
        return cb()
      end
      if raw == "" and s.polling then
        return cb({})
      end
      local ok, data = pcall(vim.json.decode, raw)
      if not ok or type(data) ~= "table" then
        return finish(s, "无法解析登录响应")
      end
      local detail = type(data.data) == "table" and data.data or data
      if tonumber(detail.errCode or detail.errcode or 0) ~= 0 or (tonumber(data.statusCode) or 0) >= 400 then
        return finish(s, "登录授权失败，请重新执行 :InkreadLogin")
      end
      cb(data)
    end
  )
end

local function confirm(s, data)
  local vid = tostring(data.webLoginVid or "")
  if not vid:match("^%d+$") or not safe(data.accessToken) then
    return finish(s, "登录信息不完整")
  end
  s.verified = true
  s.cookies.wr_vid = vid
  s.cookies.wr_skey = data.accessToken
  s.cookies.wr_ql = "0"
  if safe(data.refreshToken) then
    s.cookies.wr_rt = vim.uri_encode(data.refreshToken, "rfc3986")
  end
  get(s, "/api/skills/apikeyGet?only_show=1", function(result)
    if not safe(result.apikey) then
      return finish(s, "未获得书架授权，请在微信读书中开通 Skill 后重新扫码")
    end
    if not session.save(result.apikey, s.cookies) then
      return finish(s, "无法保存登录会话")
    end
    finish(s, "登录成功，使用 :Inkread 打开书架", true)
    require("inkread").refresh_account()
  end)
end

local function poll(s, otp)
  if active ~= s then
    return
  end
  s.polling = true
  get(s, "/api/auth/getLoginInfo?uid=" .. s.uid .. "&otp=" .. (otp or ""), function(data)
    s.polling = false
    if data.webLoginVid and data.accessToken then
      return confirm(s, data)
    end
    local code = data.logicCode
    if code == "NEED_OTP" or code == "OTP_NOT_MATCH" then
      local ok, answer =
        pcall(vim.fn.inputsecret, code == "NEED_OTP" and "请输入验证码：" or "验证码不正确，请重试：")
      if not ok or type(answer) ~= "string" or not answer:match("^%d+$") then
        return finish(s, "已取消验证")
      end
      return poll(s, answer)
    end
    if code == "LOGIN_TIMEOUT" or code == "OTP_EXPIRED" then
      return finish(s, "二维码或验证码已过期，请重新执行 :InkreadLogin")
    end
    if code and code ~= "" then
      return finish(s, "登录未获确认")
    end
    vim.defer_fn(function()
      poll(s)
    end, 1200)
  end)
end

local function display(s, output)
  local lines = vim.split(output, "\n", { trimempty = true })
  local width = #lines > 0 and vim.fn.strdisplaywidth(lines[1]) or 0
  if width == 0 or width + 2 > vim.o.columns or #lines + 2 > vim.o.lines - vim.o.cmdheight then
    return finish(s, "二维码无法完整显示，请放大窗口后重新执行 :InkreadLogin")
  end
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  s.win = api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "single",
    title = " 微信读书扫码 ",
    title_pos = "center",
    footer = " q 取消 ",
    footer_pos = "center",
    width = width,
    height = #lines,
    row = math.floor((vim.o.lines - #lines - 2) / 2),
    col = math.floor((vim.o.columns - width - 2) / 2),
  })
  local wo = vim.wo[s.win]
  wo.wrap = false
  wo.winbar = ""
  wo.winblend = 0
  wo.list = false
  local ns = api.nvim_create_namespace("inkread.qr")
  api.nvim_set_hl(ns, "NormalFloat", { fg = "#ffffff", bg = "#000000" })
  api.nvim_win_set_hl_ns(s.win, ns)
  vim.keymap.set("n", "q", function()
    finish(s)
  end, { buffer = buf })
  api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(s.win),
    once = true,
    callback = function()
      s.win = nil
      finish(s)
    end,
  })
  s.timer = vim.defer_fn(function()
    s.timer = nil
    finish(s, "二维码已过期，请重新执行 :InkreadLogin")
  end, 300000)
  poll(s)
end

function M.start()
  if active then
    finish(active)
  end
  if vim.fn.executable("qrencode") == 0 then
    return vim.notify("扫码登录需要 qrencode", vim.log.levels.WARN)
  end
  local s = { cookies = {} }
  active = s
  get(s, landing, function()
    get(s, "/api/auth/getLoginUid", function(data)
      if not safe(data.uid) then
        return finish(s, "无法获取登录二维码")
      end
      s.uid = vim.uri_encode(data.uid, "rfc3986")
      run(
        s,
        { "qrencode", "-t", "UTF8", "-m", "2", "-o", "-" },
        origin .. "/web/confirm?uid=" .. s.uid,
        function(output)
          display(s, output)
        end
      )
    end)
  end)
end

return M
