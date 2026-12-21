# Neko 维护指南

Neko 是原生 macOS 菜单栏应用。本机日志用于统计 Token 和估算费用，账户额度来自快照或授权查询，整机指标按需采样。三者独立调度，主窗口与菜单栏共用数据。

仓库规则只维护在本文件。先核对 Git 状态和相关改动，按任务查[源码与测试索引](docs/ARCHITECTURE.md#从哪里开始)。公开版本看 [Latest](https://github.com/JS-banana/Neko/releases/latest)，不要从源码版本或草稿推断。

## 按改动查阅

| 任务 | 入口与关键约束 |
| --- | --- |
| 用量、计价 | [用量索引](docs/ARCHITECTURE.md#用量索引) · [数据口径](docs/SOURCES.md)。对照增量与冷启动。计量变化核对 `LogParser.revision`，调价核对 `RateCard.revision` 和历史重算 |
| 账户、额度 | [授权与周期](docs/SOURCES.md#账户及周期)。区分本机快照、单次查询、后台授权。Codex 和 agy 主动查询须经用户在额度页确认 |
| 界面、采样 | [界面与调度](docs/ARCHITECTURE.md#界面与调度) · [系统读数与动效](docs/ARCHITECTURE.md#系统读数与动效)。区分缺失与零值、首次采样与运行中断 |
| 存储、迁移 | [身份与回退](docs/ARCHITECTURE.md#身份存储与回退)。`usage-v4.sqlite` 可重建。保留 Cursor 导入、快照、旧目录和索引。只有正式身份迁移 TokenScope |
| 打包、发布 | [更新流程](docs/UPDATES.md)。正式包须来自无 `Config/Local.xcconfig` 的干净检出。保持主应用库验证，只有助手加载 Sparkle。保留已签名的原始 ZIP |

## 开发与验证

- macOS 15+，Swift 6。新 Swift 文件放入 Xcode 同步目录。`Core/` 同时编入应用和无宿主测试目标。
- `make run` 有独立索引，仍会读取本机记录。调试使用合成日志、离线快照、合成管道和临时钥匙串条目。禁止读取客户端凭据、使用真实 Claude OAuth，或提交真实会话、用量、账户截图、密钥和个人路径。
- 代码改动先跑 `make lint`、`make test`，提交 PR 前跑 `make check`。已有产物时指定新的 `DIST`。纯文档改动检查引用、命令和双语一致性，工作流会跳过构建。
- 界面改动运行 `make previews`、`make motion`，并在开发版实测交互和辅助功能。采样用 `make measure`，费率用 `make prices`。各项检查能覆盖什么见[构建与复核](docs/ARCHITECTURE.md#构建与复核)。
- 建仓、推送、合入、手动正式签名和发布分别需要授权。代码合入后自动准备草稿，正式发布由维护者决定。清理分支时保留 `main` 和更新源 `mac-updates`。测试只用临时密钥，私钥不得写入参数、仓库或日志。

## 同步维护

提交、PR 和合并标题使用英文 Conventional Commits。[贡献指南](CONTRIBUTING.md)列出钩子配置和英文 [CHANGELOG](CHANGELOG.md) 格式。用户可见变化同步[英文](README.md)和[中文](README.zh.md)首页。模块、命令或约束变化时，同次修订对应文档和这里的入口。
