<div align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="88" alt="Neko 应用图标">
  <h1>Neko</h1>
  <p><a href="README.md">English</a> · <strong>简体中文</strong></p>
  <p>在 Mac 菜单栏一站查看 AI 编程工具的 Token 用量、预估费用、剩余额度与实时系统状态。</p>
  <p>
    <a href="https://github.com/JS-banana/Neko/releases/latest"><strong>下载 Mac 版</strong></a> ·
    <a href="CHANGELOG.md">更新记录（英文）</a>
  </p>
  <p><sub>macOS 15+ · Apple 芯片与 Intel · 简体中文界面 · MIT 开源</sub></p>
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

Neko 会自动读取 Claude Code、Codex、Antigravity CLI、Pi、DeepSeek Harness、ZCode、Kimi Code、OpenCode、Hermes Agent 和 WorkBuddy 的本机记录；Cursor 用户在「设置 → 本机用量」导入 CSV 或 JSON 即可。

- **智能刷新**。自动合并本机文件变化并每 30 分钟核对全部来源，也可在「设置 → 本机用量」切换为定时或手动刷新。
- **明细与趋势**。按日期、客户端或模型筛选排查用量波动，查看 30 天趋势与 365 天热力图，并支持导出筛选后的 CSV。
- **API 等价估算**。优先采用日志中的真实金额，其余按公开 API 单价折算，方便横向对比消耗；实际订阅扣费以账单为准。
- **Token 与缓存构成**。拆分输入、输出、缓存读取、缓存写入和推理 Token，一眼看清缓存命中率。

## 额度与菜单栏

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/menubar-cat-dark.gif">
    <img src="docs/images/readme/menubar-cat-light.gif" width="320" alt="菜单栏黑猫实机动画帧合成：左侧为加载时左右张望，右侧为点击时轻压眨眼并常驻显示周额度与实时网速">
  </picture><br>
  <sub>加载时左右张望 · 点击时轻压眨眼 · 支持系统「减少动态效果」</sub>
</p>

把周额度和实时网速固定在菜单栏黑猫旁——扫描加载时猫眼会好奇地左右张望，点击时会轻压眨眼并展开速览弹层。缺失的额度和空用量会自动隐藏，保持界面清爽。

- **订阅额度**。支持 Codex、Claude Code、Claude HUD 与 Antigravity CLI 的本机快照；授权后也可通过官方 Codex / Antigravity CLI 刷新当前账号额度。
- **API 余额与套餐**。支持查询 DeepSeek、GLM（账户余额与 Coding Plan）及兼容的 HTTPS 用量接口，可手动填入密钥或选用本机环境变量。
- **实时系统状态**。网速在短暂漏采或切换网络时保持原位不跳动；打开「系统状态」可查看最近 60 秒的 CPU、内存压力与网络走势。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/limits-dark.png">
  <img src="docs/images/readme/limits.png" alt="Neko 额度页，展示 Codex、Claude Code 和 Antigravity 订阅额度以及 DeepSeek API 余额">
</picture>

## 本地优先与隐私

- **数据留在本地**。无需注册账号，无遥测、无云同步；本机用量索引不保存对话正文，系统监控采样仅暂存于内存。
- **明确授权的联网查询**。刷新本机用量完全离线；确认连接额度或余额后立即查询并默认每 3 分钟自动刷新，可在「设置 → 联网额度刷新」调整周期或改为手动。Neko 不读取其他客户端的凭据库。
- **钥匙串与签名更新**。API 密钥存入 macOS 钥匙串，只发往你选定的 HTTPS 地址。默认向 GitHub 检查签名更新、自动安装默认关闭，均可在「设置 → 软件更新」中调整。

## 安装

1. 从[最新发布页](https://github.com/JS-banana/Neko/releases/latest)下载通用 DMG，例如 `Neko-0.4.0-macOS-universal.dmg`，打开后将 `Neko.app` 拖到「应用程序」。同一个安装包原生支持 Apple 芯片和 Intel Mac。也可下载 ZIP，解压后安装。
2. 打开 Neko。由于当前版本采用 ad hoc 签名，首次打开如被 macOS 拦截，前往 **系统设置 → 隐私与安全性** 点击「仍要打开」即可。

从 0.4.0 起，`release-manifest.json` 列出构建号、源码提交、支持架构、签名状态、文件大小和 SHA-256 摘要。若要同时验证两个安装包和清单，下载四份发布附件后，在同一目录执行 `shasum -a 256 -c SHA256SUMS`。

## 从源码运行

需要完整版 Xcode 和 Python 3.9 及以上版本：

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
make run
```

开发版使用独立的应用标识和用量索引，不检查更新。测试、预览与发布校验命令见[工程与本地验收](docs/ARCHITECTURE.md)。

[用量与计价](docs/SOURCES.md) · [反馈问题](https://github.com/JS-banana/Neko/issues) · [参与贡献](CONTRIBUTING.md) · [安全说明](SECURITY.md) · [MIT 许可](LICENSE)
