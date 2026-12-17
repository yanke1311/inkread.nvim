local M = {}
local root = vim.fn.stdpath("state")
local file, records

local function read(path)
  if vim.fn.filereadable(path) == 0 then
    return { books = {} }
  end
  local ok, data = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
  end)
  if ok and type(data) == "table" and type(data.books) == "table" then
    return data
  end
end

function M.load(account)
  file = account and (root .. "/inkread." .. vim.fn.sha256(account) .. ".json") or nil
  records = file and read(file) or nil
  if not records then
    if file then
      vim.notify("阅读记录损坏，保留原文件并暂停保存", vim.log.levels.WARN)
      file = nil
    end
    records = { books = {} }
  end
  return type(records.last) == "string" and records.last or nil
end

function M.legacy(id)
  local old = read(root .. "/inkread.json")
  local row = old and old.books[id]
  if type(row) == "table" and type(row.chapter) == "string" and type(row.view) == "table" then
    return { chapter = row.chapter, view = row.view }
  end
end

function M.percent(id, read_time)
  local saved = records.books[id]
  if type(saved) ~= "table" then
    return
  end
  local known = saved.local_read
  if saved.cloud and saved.cloud.percent and (not known or (saved.cloud.time or 0) > (known.time or 0)) then
    known = saved.cloud
  end
  if known and (known.time or 0) >= (tonumber(read_time) or 0) then
    return known.percent
  end
end

function M.book(id)
  if type(records.books[id]) ~= "table" then
    records.books[id] = {}
  end
  return records.books[id]
end

function M.save(id)
  records.last = id
  if not file then
    return
  end
  local tmp = file .. "." .. vim.fn.getpid()
  local ok = pcall(function()
    vim.fn.mkdir(root, "p", 448)
    assert(vim.fn.writefile({ vim.json.encode(records) }, tmp) == 0)
    assert(vim.uv.fs_rename(tmp, file))
  end)
  if not ok then
    vim.uv.fs_unlink(tmp)
    vim.notify("无法保存本地阅读位置", vim.log.levels.WARN)
  end
end

return M
