# Neko 维护规则

先核对 Git 状态和相关改动。按任务查对应章节，源码和测试见[排查入口](docs/ARCHITECTURE.md#排查入口)。本机用量、联网额度、整机采样独立调度；文件变化不授权联网。

| 任务 | 必读与验收 |
| --- | --- |
| 用量、计价 | [数据口径](docs/SOURCES.md) · [索引一致性](docs/ARCHITECTURE.md#索引一致性)。改计量语义核对 `LogParser.revision`，调价核对 `RateCard.revision`、历史重算并用 `make prices` 验证内置表和双源合并表 |
| Gemini CLI | [本地解析助手](docs/ARCHITECTURE.md#gemini-cli-本地解析助手)。仅用锁定的 tokens-core 单文件解析器，核对应用和测试包内的助手。Rust 格式检查见[构建环境](CONTRIBUTING.md#local-setup) |
| 账户、额度 | [授权与周期](docs/SOURCES.md#账户及周期)。Codex、agy 主动查询须在额度页确认；单次查询不授权后台刷新 |
| 界面、采样 | [验证范围](docs/ARCHITECTURE.md#构建与复核)。界面跑 `make previews`、`make motion`，用开发版的 `NEKO_PREVIEWS=interactive` 合成数据模式实测交互与辅助功能；采样跑 `make measure` |
| 存储、迁移 | [身份与回退](docs/ARCHITECTURE.md#身份存储与回退)。保留导入、快照和旧数据 |
| 打包、签名、发布 | [发布与恢复](docs/UPDATES.md)。公开版本看 [Latest](https://github.com/JS-banana/Neko/releases/latest)，不从源码或草稿推断 |

- `make run` 会读本机记录。调试只用合成日志、离线快照、合成管道与临时密钥。禁止读取客户端凭据、使用真实 Claude OAuth、提交真实会话、用量、账户截图、密钥或个人路径。
- 改代码跑 `make lint`、`make test`，PR 前用新 `DIST` 跑 `make check`。纯文档核对链接、命令和双语一致性。
- 建仓、推送、合入、手动正式签名和发布分别需要授权。保留 `main` 和 `mac-updates`。私钥不得写入参数、仓库或日志。
- 提交、PR 和合并标题用英文 Conventional Commits，见[贡献指南](CONTRIBUTING.md)。用户可见变化同步[英文](README.md)与[中文](README.zh.md)首页；模块、命令或约束变化同步相应文档和本入口。仓库规则只维护在这里。
