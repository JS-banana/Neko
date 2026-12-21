<div align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="88" alt="Neko 应用图标">
  <h1>Neko</h1>
  <p><a href="README.md">English</a> · <strong>简体中文</strong></p>
  <p>在 Mac 菜单栏一站查看 AI 编程工具的 Token 用量、预估费用、剩余额度与实时系统状态。</p>
  <p>
    <a href="https://github.com/JS-banana/Neko/releases/latest/download/Neko-macOS.zip"><strong>下载 Mac 版</strong></a> ·
    <a href="https://github.com/JS-banana/Neko/releases/latest">所有版本</a> ·
    <a href="CHANGELOG.md">更新记录</a>
  </p>
  <p><sub>macOS 15+ · Apple 芯片与 Intel · 简体中文界面 · MIT 开源</sub></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/overview-dark.png">
  <img src="docs/images/readme/overview.png" alt="Neko 用量总览，展示今日 Token 用量、API 估算费用、缓存命中率、各工具占比与 30 天趋势">
</picture>

<p align="center"><sub>
  <a href="docs/images/readme/overview.png">浅色</a> ·
  <a href="docs/images/readme/overview-dark.png">深色</a> ·
  <a href="docs/images/readme/menu.png">菜单栏弹层</a> ·
  <a href="docs/images/readme/activity.png">年度活动</a> ·
  <a href="docs/images/readme/system.png">系统状态</a> ·
  开发版截图，使用模拟数据
</sub></p>

## 用量与费用

Neko 会自动读取 Claude Code、Codex、Antigravity CLI、Pi、DeepSeek Harness、ZCode、Kimi Code、OpenCode、Hermes Agent 和 WorkBuddy 的本机记录；Cursor 用户在「设置 → 本机用量」导入 CSV 或 JSON 即可。

- **明细与趋势**。按日期、客户端或模型筛选排查用量波动，查看 30 天趋势与 365 天热力图，并支持导出筛选后的 CSV。
- **API 等价估算**。优先采用日志中的真实金额，其余按公开 API 单价折算，方便横向对比消耗；实际订阅扣费以账单为准。
- **Token 与缓存构成**。拆分输入、输出、缓存读取、缓存写入和推理 Token，一眼看清缓存命中率。

## 额度与菜单栏

![Neko 额度页，展示 Codex、Claude Code 和 Antigravity 订阅额度、DeepSeek API 余额以及菜单栏预览](docs/images/readme/limits.png)

把周额度和实时网速固定在菜单栏黑猫旁，抬眼可见；点开黑猫弹层，今日用量、各账户额度与整机状态一目了然。

- **订阅额度**。读取本机 Codex 额度，以及 Claude Code、Claude HUD 和 Antigravity CLI 的状态栏数据；确认后也支持通过官方 Codex / Antigravity CLI 按需刷新。
- **API 余额与套餐**。支持按需查询 DeepSeek、GLM（账户余额与 Coding Plan）及兼容的 HTTPS 用量接口。
- **实时系统状态**。菜单栏常驻上下行网速，打开「系统状态」可查看最近 60 秒的 CPU、内存与网络走势。

## 本地优先与隐私

- **数据留在本地**。无需注册账号，无遥测、无云同步；本机用量索引不保存对话正文，系统监控采样仅暂存于内存。
- **默认离线运行**。刷新用量总览完全不联网；仅在你主动发起额度或余额查询时，才会调用对应官方 CLI 或 HTTPS 接口。
- **钥匙串与签名更新**。API 密钥存入 macOS 钥匙串，只发往你选定的 HTTPS 地址。默认向 GitHub 检查签名更新、自动安装默认关闭，均可在「设置 → 软件更新」中调整。

## 安装

1. 从[最新发布页](https://github.com/JS-banana/Neko/releases/latest)下载 [`Neko-macOS.zip`](https://github.com/JS-banana/Neko/releases/latest/download/Neko-macOS.zip)，解压后把 `Neko.app` 拖进「应用程序」。
2. 打开 Neko。当前版本采用 ad hoc 签名，未经 Apple 公证；如果首次打开被 macOS 拦截，请按 [Apple 官方说明](https://support.apple.com/102445)放行。

如需先核对校验和，将 [`SHA256SUMS`](https://github.com/JS-banana/Neko/releases/latest/download/SHA256SUMS) 放在同一目录并执行 `shasum -a 256 -c SHA256SUMS`。从 TokenScope 或 0.3.0 升级，请参阅[更新说明](docs/UPDATES.md)。

## 从源码运行

需要完整版 Xcode 和 Python 3.9 及以上版本：

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
make run
```

开发版使用独立的应用标识和用量索引，不检查更新。测试、预览与发布校验命令见[工程与本地验收](docs/ARCHITECTURE.md)。

---

详细文档：[用量与计价](docs/SOURCES.md) · [工程与本地验收](docs/ARCHITECTURE.md) · [更新与签名](docs/UPDATES.md) · [更新记录](CHANGELOG.md)

[参与贡献](CONTRIBUTING.md) · [安全说明](SECURITY.md) · [MIT 许可](LICENSE) · [第三方许可](App/Resources/ThirdPartyNotices.txt)
