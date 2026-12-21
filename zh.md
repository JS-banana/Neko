# Neko

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" align="right" width="80" alt="Neko 的黑猫图标">

[English](README.md) · 简体中文

Codex 这周还剩多少额度，看一眼 Mac 菜单栏就知道。点开黑猫，还能对比 11 款编程工具今天的 Token 用量和预估 API 费用。

**[下载 Mac 版](https://github.com/JS-banana/Neko/releases/latest/download/Neko-macOS.zip)** · [校验文件](https://github.com/JS-banana/Neko/releases/latest/download/SHA256SUMS) · [安装说明](#安装)<br>
macOS 15 及以上 · 支持 Apple 芯片和 Intel 芯片 · 简体中文界面

<picture>
  <source media="(max-width: 540px)" srcset="docs/images/menu.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img src="docs/images/overview.png" alt="Neko 列出 Codex、Claude Code 和 Antigravity CLI 今天的 Token 用量和预估费用">
</picture>

[菜单栏](docs/images/menu.png) · [用量总览](docs/images/overview.png) · 开发版截图，使用模拟数据

## 安装

1. 把 `Neko-macOS.zip` 和 `SHA256SUMS` 存到同一文件夹。在终端进入该目录，运行 `shasum -a 256 -c SHA256SUMS`。
2. 看到 `Neko-macOS.zip: OK` 后解压，把 `Neko.app` 拖到「应用程序」。如果已有同名应用，先确认它属于本项目再替换。
3. 打开 Neko。当前版本使用 ad hoc 签名，未经 Apple 公证。如果 macOS 阻止打开，请先核对下载来源，确认可信后再按 [Apple 的说明](https://support.apple.com/102445)操作。

## 用量、费用与额度

Neko 会读取 Codex、Claude Code、Antigravity CLI、Pi、DeepSeek Harness、ZCode、Kimi Code、OpenCode、Hermes Agent 和 WorkBuddy 的本机记录。用 Cursor 的话，在「设置 → 本机用量」导入从 Cursor 导出的 CSV 或 JSON 即可。

- **Token 用量**。哪天用量突然升高，选中那天就能按客户端或模型查看明细，也可以把筛选结果导出为 CSV。
- **预估费用**。优先采用日志里的金额，缺少金额时按 API 单价估算。合计前的 `≥` 表示部分请求暂时查不到价格，这些请求的 Token 仍计入总量。订阅实际扣费以账单为准。
- **剩余额度**。在「额度」里连接账户。Neko 能读取本机当前 Codex 账号的额度，也能接收 Claude Code 和 Antigravity CLI 的状态栏数据。「周待更新」表示暂时没有可用的周额度数据。
- **系统状态**。菜单栏默认显示实时上下行网速。打开「系统状态」可以查看最近 60 秒的 CPU、内存和网络变化。

## 隐私与联网

无需注册。用量数据、导入记录和额度快照都留在 Mac 上，索引不保存对话正文。系统监控只读取整机计数器，最近的采样数据只存在内存里。

刷新总览不联网。确认查询额度后，Codex 或 Antigravity 官方客户端可能联网。查余额用的 API 密钥保存在本机钥匙串里，只有发起查询时才会发往你选定的 HTTPS 地址。

Neko 默认向 GitHub 检查签名更新，自动下载安装默认关闭。两项都可以在「设置 → 软件更新」里调整。

## 从旧版升级

- **Neko 0.3.0** 在应用内更新后会保留文件名 `Neko Monitor.app`。想改成 `Neko.app`，先退出应用，确认同一目录下没有重名文件再改。
- **TokenScope** 用户请先退出旧版，手动安装 Neko。首次启动时，Neko 会补齐偏好设置、账户、Cursor 导入和额度快照，重建用量索引，保留旧版数据。是否复制 API 密钥，由你在「额度」里逐个账户确认。

移动应用或改名后，记得重新复制 Claude Code 或 Antigravity CLI 的状态栏命令。

## 从源码运行

安装完整版 Xcode 和 Python 3.9 或更高版本，在项目根目录运行 `make run`。开发版使用独立的用量索引，不检查更新。

参与开发前，运行 `git config --local core.hooksPath .githooks` 启用提交检查。提交信息用英文，遵循 [Conventional Commits](https://www.conventionalcommits.org/zh-hans/v1.0.0/)，例如 `fix(menu): refresh the weekly quota`。提交改动前运行 `make check`。反馈问题和编写测试时请使用模拟数据。

[用量与计价](docs/SOURCES.md) · [构建与测试](docs/ARCHITECTURE.md) · [更新与签名](docs/UPDATES.md) · [更新记录](CHANGELOG.md)

[MIT 许可](LICENSE) · [第三方许可](App/Resources/ThirdPartyNotices.txt)
