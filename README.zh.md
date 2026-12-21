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

- **智能刷新**。合并 3 秒内的本地文件变化，每 30 分钟核对全部来源。「设置 → 本机用量」可改为定时或手动刷新。
- **明细与趋势**。按日期、客户端或模型筛选排查用量波动，查看 30 天趋势与 365 天热力图，并支持导出筛选后的 CSV。
- **API 等价估算**。优先采用日志中的真实金额，其余按公开 API 单价折算，方便横向对比消耗；实际订阅扣费以账单为准。
- **Token 与缓存构成**。拆分输入、输出、缓存读取、缓存写入和推理 Token，一眼看清缓存命中率。

## 额度与菜单栏

![Neko 额度页，展示 Codex、Claude Code 和 Antigravity 订阅额度、DeepSeek API 余额以及菜单栏预览](docs/images/readme/limits.png)

把周额度和实时网速固定在菜单栏黑猫旁。点开黑猫查看今日用量、各账户额度与整机状态。缺失的额度和用量会自动隐藏。加载时猫眼会左右看，开启「减少动态效果」后保持静止。将指针移到「今日用量」上可查看 Token 数量和美元折算的提示。

- **订阅额度**。在主窗口「额度 → ＋」查找本机服务。Codex 和 Antigravity 可读取本机快照，也可通过官方 CLI 查询当前登录账号。Claude Code 和 Claude HUD 使用本机快照。
- **API 余额与套餐**。支持 DeepSeek、GLM（账户余额与 Coding Plan）及兼容的 HTTPS 用量接口。DeepSeek 和 GLM 可手动填写密钥，或选择 Neko 能看到的环境变量。从访达启动时不一定能看到终端的环境变量。
- **实时系统状态**。网速首次显示后，短暂漏采或切换网络时保留原位置。打开「系统状态」查看最近 60 秒的趋势。内存曲线的高度表示已用比例，颜色表示当前压力。青绿色表示正常，琥珀色表示较高，珊瑚红表示很高。

## 本地优先与隐私

- **数据留在本地**。无需注册账号，无遥测、无云同步；本机用量索引不保存对话正文，系统监控采样仅暂存于内存。
- **联网查询**。本机用量刷新可离线工作。确认连接后立即查询额度，随后默认每 3 分钟刷新。「设置 → 联网额度刷新」可选 1、3、5、10、15 分钟或手动，升级时保留已有选择。旧版连接和「仅查一次」都不会自动授予后台权限。Neko 不读取其他客户端的凭据库。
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
