# Neko

原生 macOS 15+ 应用，使用 Swift 6。新增 Swift 文件放入 Xcode 同步目录，Core 同时编入应用与无宿主测试目标。

- 先读与改动有关的[工程说明](docs/ARCHITECTURE.md)、[数据口径](docs/SOURCES.md)或[软件更新](docs/UPDATES.md)。[首版设计记录](docs/PLAN.md)保留 2.1 版决策和验收范围。入口、存储、命令变化时同步对应文档。[英文首页](README.md)与[中文版](README.zh.md)的功能、要求和链接保持一致。
- [CHANGELOG.md](CHANGELOG.md) 全文使用英文，按版本从新到旧维护。版本标题保留 `## X.Y.Z` 格式，供发布脚本提取更新说明。
- 提交信息用英文，遵循 [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/)，例如 `fix(menu): refresh the weekly quota`。范围可省略，破坏性变更在冒号前加 `!`，正文与标题空一行。首次克隆后用 `git config --local core.hooksPath .githooks` 启用[提交检查](.githooks/commit-msg)。CI 检查提交历史，合并时也要使用规范标题。
- `make run` 启动独立开发版，`make test` 跑离线测试，`make check` 检查格式、测试、通用包和验签。已有产物时指定新目录，例如 `make check DIST=dist/candidate`。打包不发布。
- 用合成数据覆盖去重、增量、缺失字段与失败恢复。计量或价格变更须考虑索引失效与历史重算。`make prices` 只对照公开费率。`usage-v4.sqlite` 是可重建索引，`Cursor/*.scopeusage` 是用户导入数据。保留旧版目录和索引，只有正式 Neko 身份可迁移 TokenScope。
- 调试账户只用离线快照、合成管道和临时钥匙串条目。Codex 与 agy 主动查询必须由用户在额度页确认。不要使用真实 Claude OAuth 或读取客户端凭据。不得提交会话、私人用量、密钥、个人路径或真实账户截图。
- 改界面后运行 `make previews` 和 `make motion`，核对浅深色、窄窗、中间帧和减少动态效果。在开发版实测鼠标、键盘、辅助功能和导出。视图回放无法替代系统合成验收。改采样时运行 `make measure`，需要长期趋势时用 `NEKO_MEASURE=resident make measure`。
- 主应用和更新助手采用 ad hoc 签名。Sparkle 及库验证例外仅限助手。测试用临时密钥，本机正式签名沿用钥匙串账户 `tokenscope`。仅主分支的 `release` 环境可在维护者发布后使用同一签名身份。私钥不得进入参数、仓库和日志。个人配置放入忽略的 `Config/Local.xcconfig`。正式包从无本机覆盖配置的干净提交构建，签过清单的原 ZIP 不再改动。代码合入主分支会自动准备草稿，纯文档改动跳过。建仓、推送、合入、手动正式签名和发布需要单独授权。
