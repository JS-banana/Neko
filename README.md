# Neko

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" align="right" width="90" alt="Neko 的歪头黑猫">

在 Mac 菜单栏查看 Codex 周剩余额度和实时网速。点一下黑猫，就能看到今天用了多少 Token、按 API 单价折合多少钱，以及整机 CPU 和内存占用。

Neko 是原生 macOS 应用，支持 11 个 AI 客户端。用量在本机统计，无需注册。适用于 macOS 15 及以上。<br>
[下载 macOS 版](https://github.com/JS-banana/Neko/releases/latest/download/Neko-macOS.zip) · [版本与校验和](https://github.com/JS-banana/Neko/releases/latest) · [从源码运行](#从源码运行) · [从 TokenScope 升级](#从-tokenscope-升级)

<picture>
  <source media="(max-width: 480px)" srcset="docs/images/menu.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img src="docs/images/overview.png" alt="Neko 展示今日 Token、API 等价估算和各客户端用量">
</picture>

[弹层](docs/images/menu.png) · [额度](docs/images/limits.png) · [系统状态](docs/images/system.png) · [年度活动](docs/images/activity.png) · [费用](docs/images/cost.png)

界面来自运行中的开发版，使用合成数据。

## 安装

从 [GitHub Releases](https://github.com/JS-banana/Neko/releases/latest) 下载 `Neko-macOS.zip` 和 `SHA256SUMS`。两份文件放在同一目录，在该目录运行 `shasum -a 256 -c SHA256SUMS`。确认显示 `Neko-macOS.zip: OK` 后解压，将 `Neko.app` 移到「应用程序」并打开。若已有同名应用，先确认它属于本项目，避免替换其他软件。

当前版本使用 ad hoc 签名，未经 Apple 公证。若 macOS 无法验证开发者，确认下载来源和校验结果可信后，按 [Apple 的说明](https://support.apple.com/102445)操作。后续可在「设置 → 软件更新」检查新版。[了解更新验证方式](docs/UPDATES.md)

从 0.3.0 在应用内更新会保留原文件名 `Neko Monitor.app`。如需统一名称，请退出应用，确认同一目录没有其他 `Neko.app` 后再改名。手动安装时请先退出旧版，确认新版可用后再移走旧版。安装路径变化后，已配置的 Claude Code 或 Antigravity 状态栏命令需要重新复制。

## 从源码运行

安装完整的 Xcode 和 Python 3.9 或更高版本，在项目根目录执行以下命令即可启动独立的开发版。

```sh
make run
```

要生成可单独使用的通用应用和 ZIP，请运行下列命令。首次构建下载锁定的 Zstandard 源码，打包时还会下载并校验 Sparkle。

```sh
make package
open "dist/Neko/Neko.app"
```

应用支持 Apple Silicon 和 Intel，采用 ad hoc 签名，未经公证。关闭窗口后应用留在菜单栏，可从黑猫的「…」菜单退出。

## 看额度、用量和机器负载

- **菜单栏**默认显示 Codex 每周剩余和上下行速率。缺少有效周额度时显示「周待更新」。空间不足时先缩短单位，再收起次要读数。可在设置中改成今日 Token、费用、最低剩余或只留黑猫。
- **额度**页用「＋」连接服务。点击账户可以选择弹层里的周期、顺序和显示样式。Codex 只支持本机当前账号，Claude Code 和 Antigravity CLI 可以接收状态栏快照。DeepSeek、GLM 和兼容接口支持单独配置 API 密钥。
- **用量总览**与明细默认显示今天。用量趋势按客户端分色，趋势与 Token 构成各自默认最近 30 天。向下滚动即可查看年度活动和每周习惯。点选一天后按 `⌘[` 返回。扫描完成后按 `⇧⌘E` 导出总览选定日期与客户端的 CSV。
- **系统状态**显示最近 60 秒的 CPU、内存和物理网卡流量。在「设置 → 系统采样」中选择菜单栏和弹层各自显示哪些指标，也可关闭采样。

支持 Claude Code、Codex、Antigravity CLI、Pi、DeepSeek Harness、ZCode、Kimi Code、OpenCode、Hermes Agent、Cursor 和 WorkBuddy。来源与读取异常见「设置 → 本机用量」。Cursor 支持导入用量页导出的 CSV 或 JSON，重叠记录会去重。Hermes 的会话汇总按最后活动日计算。

**估算费用与订阅账单分开看。** Neko 优先使用日志金额，缺少金额时按单次请求估算。点击费用可以查看缓存费用、普通档和长上下文加价。缺价的请求仍计 Token，部分可估的合计用「≥」标明。[查看计量和价格口径](docs/SOURCES.md)

## 数据留在哪里

用量索引、手动导入和额度快照留在本机。索引不保存对话正文。系统监控只读整机计数器，短期趋势存放在内存中。

普通刷新只重读本地数据。确认查询 Codex 或 Antigravity 后，对应的官方客户端可能联网。API 密钥存在本机钥匙串，仅在保存并查询或主动查询时发往所选 HTTPS 地址。Neko 不代管 CLI 登录，也不登录 Claude.ai。

打包版默认向 GitHub 检查签名更新，可在「设置 → 软件更新」关闭。自动下载安装默认关闭，开启后可在退出应用时安装。开发版不检查更新。首份公开清单发布前，在线更新暂不可用。

## 从 TokenScope 升级

首次需要手动安装。退出 TokenScope 后打开打包版 Neko，应用会复制缺少的偏好、账户配置、Cursor 导入和额度快照，重新建立用量索引。旧版目录保留供回退。

在额度页逐个确认是否复制旧账户的密钥。已接入 Claude Code 或 agy 状态栏时，从对应账户的「… → 接入方式」重新复制命令或管道前缀。移动应用后也需更新路径。[查看迁移和回退步骤](docs/ARCHITECTURE.md#身份存储与回退)

## 参与开发

提交修改前运行 `make check`，检查 Swift 格式、离线测试、通用应用和更新签名。改界面时用 `make previews` 查看浅深色和窄窗，用 `make motion` 检查动效。反馈计数问题时请提供脱敏的合成样本，避免上传会话、用量导出或凭据。

[工程与验收](docs/ARCHITECTURE.md) · [更新与签名](docs/UPDATES.md) · [更新记录](CHANGELOG.md) · [MIT 许可](LICENSE) · [第三方许可](App/Resources/ThirdPartyNotices.txt)
