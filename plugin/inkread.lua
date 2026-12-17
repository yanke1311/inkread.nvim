for name, method in pairs({
  Inkread = "shelf",
  InkreadResume = "resume",
  InkreadToggle = "toggle",
  InkreadLogin = "login",
  InkreadImport = "import",
  InkreadSync = "sync",
  InkreadSyncStatus = "sync_status",
}) do
  vim.api.nvim_create_user_command(name, function()
    require("inkread")[method]()
  end, {})
end
