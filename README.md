# inkread.nvim

在 Neovim 里以纯文本阅读微信读书。默认在当前窗口下方打开书架，选书、查看目录和翻章都用同一个只读缓冲区。隐藏后可以回到原来的阅读位置。

## 安装

需要带 LuaJIT 的 Neovim 和 curl。扫码登录还需要 `qrencode`，macOS 上可通过 `brew install qrencode` 安装。

将以下配置加入 lazy.nvim 的插件列表。若使用本地副本，将仓库名这一行换成 `dir = vim.fn.expand("~/src/inkread.nvim"),`，并按实际路径调整。

```lua
{
  "yanke1311/inkread.nvim",
  cmd = { "InkreadLogin", "Inkread", "InkreadResume", "InkreadToggle", "InkreadImport", "InkreadSync", "InkreadSyncStatus" },
  config = function()
    require("inkread").setup()
  end,
}
```

## 首次阅读

1. 在微信读书中开通 Skill 授权，执行 `:InkreadLogin`，用手机扫码并确认。若提示输入验证码，请在 Neovim 中输入。按 `q` 取消扫码。
2. 登录成功后执行 `:Inkread`，用 `j`、`k` 选书，回车打开。书架按最近阅读时间从新到旧排列，时间相同时保留接口返回顺序，缺失或无效时间按 0 处理。
3. 按 `Tab` 查看目录，按 `q` 隐藏。执行 `:InkreadToggle` 恢复窗口，重启后用 `:InkreadResume` 续读。

## 授权与隐私

加载和 `setup()` 不发起请求。扫码成功后，插件将授权保存在 `stdpath("data")/inkread/session.json`，文件仅当前用户可读写。阅读页、正文和上报请求共用这份会话。服务端下发新 Cookie 时，插件先更新会话，再发下一次请求。会话明确过期时，有刷新凭据的独立会话会尝试续期；续期失败可重新执行 `:InkreadLogin`。取消或登录失败不会覆盖原会话。请勿分享或提交该文件。

没有独立会话时，插件可只读使用 `stdpath("data")/weread/` 中的 `credentials.json` 和 `cookies.txt`，收到的新 Cookie 仅在内存中使用。书架、目录和进度查询发往 `i.weread.qq.com`，登录、正文请求及阅读记录回传发往 `weread.qq.com`。**独立扫码会话默认自动同步阅读进度和时长。** 如需只读取云端进度，请将安装示例中的初始化改为 `require("inkread").setup(nil, { sync = false })`。

## 跨设备续读

从书架选书时，会查询当前账号在这本书上的云端进度。`:InkreadResume` 会为本机最近读的书执行同样的查询。隐藏后用 `:InkreadToggle` 恢复当前视图，不会重新定位。

- 按章节 UID 匹配目录，比较本机与云端的阅读时间。回读较早的章节也会生效。时间相同或缺失且位置不同，会弹出选择，取消后留在原页面。
- 进度请求超时或失败时，使用本机记录或上次取得的云端位置。目录和正文仍需联网。没有可用记录时从开头读，首次打开会跳过纯图片封面。
- 按原文 Unicode 码点定位，保留标签、实体和换行占用的偏移。无法精确匹配时，尝试唯一摘要、附近文字或本机视图，最后回到该章开头。
- 本机按账号和书籍分别保存记录。原 `inkread.json` 保留不动。需要迁移时，先打开对应书籍，再执行 `:InkreadImport` 并确认归属。

### 自动同步进度和时长

使用 `:InkreadLogin` 建立独立会话后，默认的 `setup()` 即可生效。仅打开书籍不会上传。移动正文光标开始阅读后，每 60 秒尝试同步一次。切换章节、返回书架、隐藏阅读窗口和退出 Neovim 时也会尝试发送尚未同步的进度。退出最多等待 1.5 秒，网络较慢时可能来不及完成。可用 `:InkreadSync` 手动触发，两次手动发送至少间隔 30 秒。

同步会将章节位置、估算百分比、当前行开头最多 20 个字符和本次会话中本书尚未发送的阅读秒数传给 `weread.qq.com`。只支持能准确映射的 EPUB 正文，缺少章节序号、字数或签名信息时不发送。发送前复查云端，发现冲突时请重新选书。同一本书的请求依次发送，结果不明时不自动重放时长。复查与写入之间仍有短暂的并发窗口。

计时从正文光标移动开始，离开正文、隐藏、失焦或退出时停止。连续 60 秒没有移动后暂停。累计时长保存在本机，跨进程不会补传。

按 `q` 后同步仍可在后台完成，用 `:InkreadSyncStatus` 查看本次会话最近一次上报的状态。首次提交会先建立阅读会话，再单独提交时长。服务端应答仅表示接受请求，不代表统计页已经入账。查询超时或明确拒绝时保留本次会话中尚未计入的时长，恢复阅读后会重新核对进度。若云端位置发生冲突，请从书架重新选书。

## 代码结构

- `init.lua` 绑定阅读缓冲区按键，`reader.lua` 管理书架、目录、正文和异步导航。目录按 Tab 返回时复用已加载的正文。
- `window.lua` 管理同一个未列出的只读缓冲区和三种窗口。`position.lua` 负责位置比较和映射，`storage.lua` 保存分账号记录。
- `weread/client.lua` 负责授权、HTTP 和分片调度，`protocol.lua` 生成请求参数，`decoder.lua` 校验并提取纯文本，`md5.lua` 提供协议所需摘要。使用 Neovim 自带的 LuaJIT 位运算和 Base64，不需要另装 Lua 包。

## 可选的自定义数据源

加载插件后调用 `require("inkread").setup(provider)`。数据源提供三个异步函数，在主线程调用 `cb(err, rows)`。失败传非空 err，成功传 nil 和非空列表。

- `shelf(cb)` 返回书籍列表，每项包含字符串 id 和 title。
- `toc(bookId, cb)` 按阅读顺序返回章节列表，字段同上。
- `chapter(bookId, chapterId, cb)` 返回纯文本行列表。

离线数据源无需提供云端接口。可选的 `account()` 返回稳定账号标识，`progress(bookId, cb)` 返回含 `chapter`（字符串 UID）、`offset`（原文零基码点）和 `time`（Unix 秒）的记录。

## 阅读操作

用 `:Inkread` 打开书架，`:InkreadResume` 续读，`:InkreadToggle` 隐藏或恢复。默认在下方水平分窗。调用 `require("inkread").show("inline")` 切到当前窗口，另可选 float 和 bottom。书架、目录和正文共用一个不列入列表的临时缓冲区。

书架显示书籍总数、最近阅读时间和已有的进度，不会逐本查询。用 `/` 搜索书名。打开目录后，`▎` 标记当前阅读章节，移动光标不会改变阅读位置。窄窗口会自动收起次要信息。

正文顶部显示章节名和进度。章节字数和原文位置齐全时，按字数估算全书百分比，否则只显示本章进度。按 `?` 打开当前页面的快捷键帮助，按 `?`、`q` 或 `Esc` 关闭。保留 Vim 的移动、搜索和滚屏操作。

| 按键 | 操作 |
| --- | --- |
| `Enter` | 选书或选章 |
| `Tab` | 打开目录或返回正文 |
| `[[` / `]]` | 上一章 / 下一章 |
| `gS` | 回到书架 |
| `q` | 隐藏窗口 |

书名、书籍和章节 ID、阅读进度及光标位置保存在 `stdpath("state")/inkread.<账号标识摘要>.json`。本地记录不保存正文或云端摘要。

## 与 NvChad 共用快捷键

插件不设置全局映射。若你已在 `lua/mappings.lua` 中使用 Ctrl + 反引号统一管理工具窗和终端，可保留原有映射并参考下面的函数。示例依赖你自己定义的 `hide_tool_windows()`、`show_tool_windows()` 和 `toggle_horizontal_term()`。前两个函数在处理了窗口时应返回 true。手动按 q 隐藏的阅读窗不会随工具窗自动打开。

```lua
local reader_stashed = false
local function toggle_panel()
  local reader = package.loaded.inkread
  local reading = reader and reader.visible()
  if reading then
    reader_stashed = reader.hide()
  end
  if hide_tool_windows() or reading then
    return
  end
  local restored = show_tool_windows()
  if reader_stashed and reader then
    reader_stashed = false
    reader.show()
    return
  end
  if not restored then
    toggle_horizontal_term()
  end
end
```

## 离线验证

在插件根目录执行。测试替换网络和授权读取，续读测试使用两个进程。

```sh
(
  root=$(mktemp -d "${TMPDIR:-/tmp}/inkread.XXXXXX") || exit 1
  export NVIM_LOG_FILE="$root/nvim.log"
  export XDG_STATE_HOME="$root/state" XDG_DATA_HOME="$root/data" XDG_CACHE_HOME="$root/cache" XDG_CONFIG_HOME="$root/config"
  nvim -u NONE -i NONE -n --headless -l tests/offline.lua &&
  INKREAD_RESTART=1 nvim -u NONE -i NONE -n --headless -l tests/offline.lua &&
  nvim -u NONE -i NONE -n --headless -l tests/provider.lua &&
  nvim -u NONE -i NONE -n --headless -l tests/login.lua &&
  nvim -u NONE -i NONE -n --headless -l tests/cookies.lua &&
  nvim -u NONE -i NONE -n --headless -l tests/progress.lua &&
  nvim -u NONE -i NONE -n --headless -l tests/sync.lua &&
  nvim -u NONE -i NONE -n --headless -l tests/quit_sync.lua &&
  nvim -u NONE -i NONE -n --headless -l tests/ui.lua
)
```

## 许可

[AGPL-3.0-only](LICENSE)
