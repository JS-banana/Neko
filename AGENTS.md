# Neko 维护规则

先核对 Git 状态和相关改动。按任务查对应章节，源码和测试见[排查入口](docs/ARCHITECTURE.md#排查入口)。本机用量、联网额度、整机采样独立调度；文件变化不授权联网。

| 任务 | 必读与验收 |
| --- | --- |
| Core 上游复用、计价改造 | [实施顺序与交接](docs/UPSTREAM.md#接手与进度) · [解析器对账](docs/LOCAL_USAGE.md#后续来源接入条件)。接续计划时按任务号核对现场、验收证据和下一步。三方对账见 [B1](docs/UPSTREAM.md#b1-离线复测)。离线价目按 [C2](docs/UPSTREAM.md#c2-生成离线快照)生成，跑 `make test-pricing`。公开变化报告见 [D1](docs/UPSTREAM.md#d1-跟踪变化) |
| 用量、计价 | [数据口径](docs/SOURCES.md) · [索引一致性](docs/ARCHITECTURE.md#索引一致性)。改计量语义核对 `LogParser.revision`。改价目解析或计价规则核对 `PricingCatalog.currentSchemaVersion`、`RateCard.revision`、历史重算和缓存回滚，用 `make prices` 验证内置表和双源合并表 |
| Gemini CLI | [本地解析助手](docs/ARCHITECTURE.md#gemini-cli-本地解析助手)。仅用锁定的 tokens-core 单文件解析器，核对应用和测试包内的助手。Rust 格式检查见[构建环境](CONTRIBUTING.md#local-setup) |
| 账户、额度 | [授权与周期](docs/SOURCES.md#账户及周期)。Codex、agy 主动查询须在额度页确认；单次查询不授权后台刷新 |
| 界面、采样 | [验证范围](docs/ARCHITECTURE.md#构建与复核)。界面跑 `make previews`、`make motion`，用开发版的 `NEKO_PREVIEWS=interactive` 合成数据模式实测交互与辅助功能；采样跑 `make measure` |
| 分享小票 | [分享范围与导出](docs/ARCHITECTURE.md#分享小票) · [统计口径](docs/SOURCES.md#读懂总览和导出)。核对下钻、菜单栏今天、冻结报表、隐私和缺价。合成预览可加 `NEKO_TEST_PASTEBOARD=1` 隔离小票复制 |
| 存储、迁移 | [身份与回退](docs/ARCHITECTURE.md#身份存储与回退)。v5 索引独立，保留旧索引、导入与快照 |
| 打包、签名、发布 | [发布与恢复](docs/UPDATES.md)。公开版本看 [Latest](https://github.com/JS-banana/Neko/releases/latest)，不从源码或草稿推断 |

- `make run` 会读本机记录。调试只用合成日志、离线快照、合成管道与临时密钥。禁止读取客户端凭据、使用真实 Claude OAuth、提交真实会话、用量、账户截图、密钥或个人路径。
- 改代码跑 `make lint`、`make test`，PR 前用新 `DIST` 跑 `make check`。纯文档核对链接、命令和双语一致性。
- 建仓、推送、合入、手动正式签名和发布分别需要授权。保留 `main` 和 `mac-updates`。私钥不得写入参数、仓库或日志。
- 提交、PR 和合并标题用英文 Conventional Commits，见[贡献指南](CONTRIBUTING.md)。用户可见变化同步[英文](README.md)与[中文](README.zh.md)首页；模块、命令或约束变化同步相应文档和本入口。仓库规则只维护在这里。
