<div align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="88" alt="Neko 应用图标">
  <h1>Neko</h1>
  <p><a href="README.md">English</a> · <strong>简体中文</strong></p>
  <p>在 Mac 菜单栏查看 AI 编程工具的 Token 用量、预估 API 费用、剩余额度和系统状态。</p>
  <p>
    <a href="https://github.com/JS-banana/Neko/releases/latest"><strong>下载 Mac 版</strong></a> ·
    <a href="CHANGELOG.md">更新记录（英文）</a>
  </p>
  <p><sub>macOS 15+ · Apple 芯片与 Intel · 支持中英文界面 · AGPL-3.0 开源</sub></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/hero-dark.png">
  <img src="docs/images/readme/hero-light.png" alt="Neko 三层界面组合展示：右上角菜单栏常驻状态、下方展开的快捷弹层，以及左侧的用量总览主窗口">
</picture>

<p align="center"><sub>
  <a href="docs/images/readme/overview.png">用量总览</a> ·
  <a href="docs/images/readme/overview-dark.png">深色</a> ·
  <a href="docs/images/readme/menu.png">菜单栏弹层</a> ·
  <a href="docs/images/readme/limits.png">额度</a> ·
  <a href="docs/images/readme/activity.png">年度活动</a> ·
  <a href="docs/images/readme/system.png">系统状态</a> ·
  开发版截图，使用模拟数据
</sub></p>

## 用量与费用

Neko 读取 Claude Code、Codex、Antigravity CLI、Gemini CLI、Pi、DeepSeek Harness、ZCode、Kimi Code、OpenCode、Hermes Agent 和 WorkBuddy 的本机用量记录。Neko 会自动识别 Cursor 的[缓存导出文件](docs/SOURCES.md#导入-cursor)，也可在「设置 → 本机用量」导入 CSV 或 JSON。

Gemini CLI 使用应用内置的 [tokens-core](https://github.com/missuo/tokens) 解析器，离线读取 `~/.gemini/tmp/*/chats` 下的会话。每轮刷新中有变化的会话共用一个本地助手。无需登录 Tokens 或另装命令行工具，不上传数据。

同一份 Cursor JSON 导出里，同一事件只计用量最大的快照。不同事件即使时间和 Token 数都相同，也会分开统计。

- **智能刷新**。合并本机文件变化，增量更新用量，每 30 分钟核对全部来源。完整的日志末行只计一次，即使换行符稍后才写入。也可切换为定时或手动刷新。
- **索引升级**。第一次刷新会从现有本机日志和导入记录重建索引，保留旧索引和 Cursor 导入文件。日志有更精确的缓存计数时，估算金额可能变化。
- **读取异常**。文件读取失败时保留上次已统计的用量。点击总览工具栏的琥珀色文件夹，查看受影响的来源并重试，也可以按 ⌘R 直接刷新。
- **明细与趋势**。总览默认显示今天，每个客户端下直接列出模型、请求数、费用和 Token。切换日期后，点击顶部的「今天」回到当天并保留客户端筛选。在日期菜单选择「自定日期…」设置起止日，导出的 CSV 沿用当前范围和计价版本。还可查看 30 天趋势与 365 天热力图。
- **分享小票**。在总览按 ⇧⌘S，用当前日期和客户端生成小票。菜单栏「今天」的小票包含当天全部客户端。下拉撕票或按空格跳过动画，点按预览可放大。可隐藏费用、隐藏模型明细、换背景，再复制图片（⌘C）、复制文字摘要（⇧⌘C）、保存 PNG（⌘S）或使用系统分享。可在「设置 → 分享小票」跳过打印动画。
- **API 等价估算**。优先采用日志金额，其余按本机缓存的 OpenRouter 和 models.dev 公开报价估算，未命中时回退到已知模型的内置单价。估算会考虑请求时间、上下文长度和已记录的缓存写入时长。DeepSeek 高峰时段按 UTC 周一至周五计算，不校正法定节假日。时长不明时可在费用明细查看提示。Qwen3 Coder Flash 也支持离线分档。全部缺价时显示「—」，CSV 金额留空。明确免费显示 $0.00。部分缺价时只合计已知金额。标准 API 估算可能与渠道账单不同。
- **Token 构成**。比较输入、输出、缓存读取、缓存写入和推理 Token，查看缓存命中率。Codex 的两种缓存读取字段都能识别。DeepSeek Harness 的不同请求即使复用消息 ID，时间或用量不同也会分开统计。

## 额度与菜单栏

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/menubar-cat-dark.gif">
    <img src="docs/images/readme/menubar-cat-light.gif" width="320" alt="菜单栏黑猫实机动画帧合成：左侧为加载时左右张望，右侧为点击时轻压眨眼并常驻显示周额度与实时网速">
  </picture><br>
  <sub>加载时左右张望 · 点击时轻压眨眼 · 支持系统「减少动态效果」</sub>
</p>

点开黑猫，依次查看系统监控、各服务额度、今天的用量和最近 7 天趋势。左上角的 Neko 打开上次浏览的页面，右侧图表按钮打开今天的用量总览。弹层的刷新按钮会重读本机记录，并查询弹层所需的已授权额度。

- **额度**。所有服务共用一张卡片。同组先显示 5 小时和整体周额度，再显示专属额度。菜单栏已选周期过期时暂时隐藏，恢复后仍按原选择显示。
- **今天与最近 7 天**。今天的卡片按客户端列出模型、费用与 Token 构成。趋势图可切换 Token 和费用，最高点上方标出数值。悬停查看每天的读数，点击日期进入当天明细。两张卡片默认展开，可分别收起。
- **菜单栏与语言设置**。可在各服务详情页直接开启「在菜单栏中显示」（全局互斥单选），或在「设置 → 菜单栏」统一选择菜单栏主读数、是否显示服务图标（默认关闭）、菜单栏间距（紧凑 / 标准 / 宽松）与系统采样；常驻服务最多可选 2 个周期（中文简写为 `5h / 周 / 月`，英文为 `5h / Wk / Mo`）。额度页与弹层的「额度样式」位于「设置 → 数据与额度」。应用默认跟随系统语言，也可在「设置 → 通用 → 语言」切换简体中文或 English。空间不足时依次压缩间距、缩短单位再收起读数，网速仍每两秒采样并在空间恢复后自动显示。

在「额度 → ＋」连接服务。打开任一服务可勾选弹层显示的周期，以及常驻时在菜单栏显示的 1–2 个周期。关闭「显示额度」会停止采集该服务的额度及手动和自动查询，保留本机用量和原有授权。

- **订阅额度**。支持 Codex、Claude Code、Claude HUD 与 Antigravity CLI 的本机快照。授权后也可通过官方 Codex 或 Antigravity CLI 刷新当前账号额度。
- **API 余额与套餐**。支持查询 DeepSeek 和 GLM 余额、GLM Coding Plan 额度及兼容的 HTTPS 用量接口。DeepSeek 和 GLM 可手动输入密钥，也可选用 Neko 能读取的环境变量。
- **系统状态**。网速在短暂漏采或切换网络时保持原位。「系统状态」显示最近 60 秒的 CPU、内存和网络趋势。内存曲线高度表示已用比例，颜色表示当前压力。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/limits-dark.png">
  <img src="docs/images/readme/limits.png" alt="Neko 额度页，展示 Codex、Claude Code 和 Antigravity 订阅额度以及 DeepSeek API 余额">
</picture>

## 本地优先与隐私

- **本地用量记录**。统计以这台 Mac 上的日志和导入记录为准，清理日志后历史总量可能减少。无需注册 Neko 账号，无遥测、无云同步。本机索引不保存对话正文，系统采样仅暂存于内存。
- **额度查询**。本机用量可离线刷新。确认连接后立即查询。只有菜单栏常驻的额度会定时刷新，默认每 3 分钟一次。打开弹层或额度页时按需查询该界面所需的服务，1 分钟内复用缓存。锁屏、切出用户或休眠时暂停查询和系统采样。可在「设置 → 联网额度刷新」调整周期或改为仅手动。「仅查一次」不会授权后台查询。Neko 不读取其他客户端的凭据库。
- **动态价目表**。启动或唤醒时，缓存已满 6 小时就会更新。在总览手动刷新时，距上次同步超过 5 分钟就会更新。也可在「设置 → 本机用量」立即更新。两份公开报价都可用才更新缓存。如果型号或计价规则意外缺失，保留原价目和同步时间。更新时只重算已收录的记录，不扫描新日志，也不上传用量、对话或凭据。离线时沿用上次兼容的缓存。
- **钥匙串与签名更新**。API 密钥存入 macOS 钥匙串，只发往你选定的 HTTPS 地址。默认向 GitHub 检查签名更新、自动安装默认关闭，均可在「设置 → 软件更新」中调整。

## 安装

1. 打开[最新发布页](https://github.com/JS-banana/Neko/releases/latest)。本页介绍主分支功能，下载版本包含哪些功能以对应的发布说明为准。
2. 有 DMG 时可直接打开，也可下载 macOS 版 ZIP 并解压。把应用拖入「应用程序」。同一份应用原生支持 Apple 芯片和 Intel Mac。
3. 打开 Neko。当前应用使用 ad hoc 签名，未经 Apple 公证。若 macOS 阻止首次打开，请先核对来源，再按 [Apple 的说明](https://support.apple.com/102445)操作。

校验和、发布清单和从 TokenScope 迁移的步骤见[安装与更新](docs/UPDATES.md#安装与更新)。

## 从源码运行

从源码构建需要完整版 Xcode、Python 3.9 及以上版本，以及带 Cargo 的稳定版 Rust。通用包环境见[贡献指南](CONTRIBUTING.md#local-setup)。

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
make run
```

开发版使用独立索引，跳过软件更新检查，仍会读取本机客户端记录。合成数据预览和测试方法见[工程与维护](docs/ARCHITECTURE.md)。

[用量与计价](docs/SOURCES.md) · [反馈问题](https://github.com/JS-banana/Neko/issues) · [参与贡献](CONTRIBUTING.md) · [安全说明](SECURITY.md) · [AGPL-3.0 许可](LICENSE)

## 许可

版权所有 © 2026 JS-banana。Neko 自有代码采用 [GNU Affero 通用公共许可证第 3 版（仅第 3 版）](LICENSE)（`AGPL-3.0-only`）。已按 MIT 发布的版本（包括 [v0.5.1](https://github.com/JS-banana/Neko/blob/v0.5.1/LICENSE)）仍保留原许可。随包分发的第三方材料保留各自的许可与[声明](App/Resources/ThirdPartyNotices.txt)。对应源码提交包含[构建说明](CONTRIBUTING.md#local-setup)及锁定的依赖版本。正式下载的发布说明、清单和应用内 `SourceAndLicense.txt` 均标明对应源码提交。
