# Neko 本地统计实施计划

用量以本机可读日志和用户导入的记录为准。[SQLite 索引](../Core/Index/UsageStore.swift)用于加速查询，可由这些来源重建。完整扫描确认源文件已删除后，移除对应记录。读取失败时保留上次结果并提示。清理日志或换设备后，历史总数可能减少。

## 优先级与验收

当前优先处理已知计价错误和历史重算风险，按 [Core 上游复用与计价实施计划](UPSTREAM.md#接手与进度)推进。该计划统一记录进度、价格对账和接入决定。本文保留本机扫描的性能基线、各客户端解析差异与复测方法。

| 优先级 | 目标 | 验收 |
| --- | --- | --- |
| P0 | 统计准确性 | 同一批合成记录和同一计价版本下，增量刷新、重启续读与全量重建一致。另用独立报价验证原始请求、历史重算与导出 |
| P0 | 本地扫描性能 | 分开测量冷启动、无变化刷新、单文件追加和额度快照变化，比较耗时、CPU 和峰值内存，保留文件异常与重试语义 |
| P1 | 更多 AI 客户端 | 优先选择能提供可靠用量记录的来源。核对格式、去重、计价、文件发现和变化通知 |
| P1 | 分析和交互体验 | 让用户能从趋势追溯到当天的客户端、模型和费用来源，筛选、明细和 CSV 一致 |
| P2 | 本地年度报告 | 基于当时可用的本机记录，按自然年浏览和导出，说明数据覆盖范围 |

网站、登录和云同步留待有跨设备需求时单独评估。当前不增加账号、上传、服务器接口或额外的数据保留机制。

## P0 实施记录

- **解析与去重**　保留 Codex、Claude Code 和 Antigravity CLI 的 Swift 解析器。采用两个上游共同的 [Codex 缓存字段规则](SOURCES.md#用量来源)。完整 JSONL 末行即使缺少换行也只处理一次，半行继续等下一次写入。见[用量回归测试](../Tests/UsageRegressionTests.swift)。
- **增量刷新**　已知文件的重复通知和单独的额度快照更新复用用量、来源状态和 Codex 日志额度，仍会重读本机额度快照。删除、轮转、时区和授权变化按[索引一致性](ARCHITECTURE.md#索引一致性)处理。小文件和短追加按待读字节分配输入缓冲区，上限 256 KiB。见[增量刷新测试](../Tests/SmartRefreshTests.swift)。
- **历史记录更新**　完整扫描仍会检查所有来源，上次扫描成功且解析版本、价格版本、时区和额度设置不变时复用已提交的游标。追加记录或替换 Gemini CLI、ZCode、Hermes 的记录时，只重新汇总新旧事件及所有副本覆盖的日期区间。删除文件或替换其他来源时仍做完整汇总。
- **后续复核**　持续数小时的混合写入、跨多个月的活跃数据库及多份超大导出仍需测量。数据库变化后仍需读出该库的记录，日期跨度大时重新汇总的范围也会变大。

### 压缩日志与活跃数据库

[compressedHistoryAndLiveZCodeMatchRebuild](../Tests/SmartRefreshTests.swift) 逐帧写入 128 个 Zstandard 帧，解压后含 64 MiB 填充内容和 12,800 条 Codex 请求。首次扫描后打开另一日期的 ZCode 数据库，在保持写连接打开的情况下更新 500 行中的 5 行，每次提交后通过 WAL 通知刷新。每次核对总量，最后用独立索引重建并比较逐日结果和来源状态。

2026-12-22，Apple Silicon，Release。下方复测命令换用此方法和 Release 配置，前后各跑 5 轮。25 次 WAL 刷新的耗时中位数从 37.47 ms 降至 11.37 ms，CPU 时间中位数从 32.61 ms 降至 8.99 ms。压缩日志首次扫描中位数从 262.67 ms 变为 269.56 ms，测试进程观测到的峰值 RSS 从 97.44 MiB 变为 101.38 MiB。首扫和内存没有改善。该样本验证了不同日期之间的隔离，不能据此推断同日大量数据或持续运行时的表现。

### Gemini 多会话与混合刷新

[geminiSessionsRefreshAlongsideUnchangedHistory](../Tests/SmartRefreshTests.swift) 首轮扫描 96 个有效会话和 1 个损坏会话，恢复损坏文件并加入 12,000 条独立 Codex 历史记录后，连续 10 次追加同一 Gemini 消息的修订。每次检查总量，最后对比独立重建的逐日明细、费用和来源状态。

2026-12-22，Apple Silicon，同一用例单独运行 5 次，取中位数。首次扫描不含样本准备，连续更新含追加写入和断言，不含历史数据准备与最后重建。

| 场景 | Debug 优化前 | Debug 优化后 | Release 优化后 |
| --- | ---: | ---: | ---: |
| 97 个文件首次扫描 | 519.68 ms | 31.78 ms | 27.82 ms |
| 同一会话连续更新 10 次 | 535.66 ms | 158.48 ms | 135.54 ms |

首扫复用同一轮的助手进程。连续刷新时每轮仍单独启动助手，主要节省来自缩小重算区间。仅代表上述合成负载，不能推算任意文件规模的提速。复测时将下方命令的方法名替换为 `geminiSessionsRefreshAlongsideUnchangedHistory`，日志中 `gemini-scan` 后两项依次为上述两段秒数。测发布配置时将 `Debug` 替换为 `Release`。

### 大量历史记录

2026-12-22，Apple Silicon，Debug 构建。用 [largeHistoryRefreshMatchesRebuild](../Tests/SmartRefreshTests.swift) 生成 120 份 Codex 日志，每天一份，共 12,000 次请求。各阶段分别计时，最后从头重建独立索引，核对逐日用量、费用与来源状态。下表为本轮优化前后各 5 次的中位数，单位为毫秒。

| 操作 | 耗时（前） | 耗时（后） | CPU 时间（前） | CPU 时间（后） |
| --- | ---: | ---: | ---: | ---: |
| 首次建索引 | 296.49 | 255.95 | 531.01 | 463.33 |
| 文件无变化时完整检查 | 5.82 | 4.22 | 5.77 | 4.22 |
| 仅额度快照通知 | 1.25 | 1.02 | 1.28 | 1.04 |
| 最新一天追加一条 | 8.50 | 7.80 | 5.87 | 5.49 |
| 第 2 天补写一条 | 39.89 | 7.87 | 35.94 | 5.75 |

CPU 时间为测试进程的用户和系统时间之和，多线程并行时可高于耗时。观测到的进程峰值 RSS 从 92.47 MiB 变为 93.34 MiB，包含测试框架和样本准备，未观察到内存下降。首扫受系统负载影响较大，不能从本次对比推算真实日志、连续写入或发布版的速度。

同日用 Release 配置独立复测该 Codex 样本 5 次，首扫耗时中位数 253.37 ms，CPU 时间中位数 357.07 ms，整轮测试观测到的进程峰值 RSS 为 85.77 MiB。无变化完整检查 3.39 ms，最新一天追加 6.57 ms，第 2 天补写 6.47 ms。该测试不启动 Gemini 助手。

### 计价升级对照

2026-12-24，macOS 27.2，Apple Silicon，Debug，同机单独运行下方命令。各 5 轮取中位数，单位毫秒。对照为交接时的 v4 实现和相同计时用例。新版使用 v5 索引及固定价格快照。仅重算复用 [B1 合成价目](../Tokens/examples/quotes.json)，追加后共 12,002 条，检查扫描时间和逐日结果不变。

| 操作 | v4 耗时 | v5 耗时 | v4 CPU | v5 CPU |
| --- | ---: | ---: | ---: | ---: |
| 首次建索引 | 253.78 | 302.89 | 500.63 | 486.44 |
| 无变化完整检查 | 3.93 | 3.83 | 3.95 | 3.83 |
| 仅额度快照通知 | 0.72 | 0.85 | 0.70 | 0.86 |
| 最新一天追加 | 7.32 | 7.40 | 4.54 | 4.57 |
| 第 2 天补写 | 8.22 | 7.38 | 5.41 | 4.86 |
| 仅重算 | 264.27 | 179.50 | 259.46 | 175.29 |

整轮累计峰值 RSS 中位数从 95.17 到 96.02 MiB。首次建索引增加 49.11 ms，重算减少 84.77 ms。复用同一轮已经提交的定价规则 ID 后，首扫从中间版本的 311.62 ms 降至 302.89 ms。保留逐笔依据，后续用更大样本复查首次写入。扫描、追加和仅重算均不发价目请求，下载量为零。公开表下载仅在独立维护和同步流程进行。

### 重复通知

2026-12-22 在 Apple Silicon 的 Debug 构建中，分别运行 `repeatedNotificationsKeepUsageAndReloadLocalQuotas` 五次。用例创建 256 份合成 Codex 日志，完成首次扫描后交替处理 100 次额度快照通知和未变化的文件通知，最后检查停用额度和删除文件。用例整体耗时中位数从 432 ms 降到 244 ms。包含文件准备、刷新、断言与清理，不能据此推算单次扫描、真实日志或发布版的提速。

### 复测命令

单独运行大样本用例。结果包的操作日志中，`usage-scan` 后依次为阶段、耗时（秒）、CPU 时间（秒）和进程累计峰值 RSS（字节）。每次重复只取一组输出。复测重复通知时，将方法名替换为 `repeatedNotificationsKeepUsageAndReloadLocalQuotas`，比较结果包中的用例总耗时。

```sh
xcodebuild -quiet -scheme Neko -derivedDataPath .build/DerivedData -disableAutomaticPackageResolution \
  -destination "platform=macOS,arch=$(uname -m)" ONLY_ACTIVE_ARCH=YES -configuration Debug test \
  -only-testing:'NekoTests/UsageTests/largeHistoryRefreshMatchesRebuild()' -test-iterations 5
```

## P1 · 本地复用 tokens-core

首个直接接入的来源是 Gemini CLI。应用随附[本地解析助手](ARCHITECTURE.md#gemini-cli-本地解析助手)，直接调用 `tokens_core::sessions::gemini::parse_gemini_file`。用户可在原有总览、客户端筛选、趋势和 CSV 中查看结果。既有客户端保持原解析方式。新来源沿用现有事件结构，首次发现时入库，不单独迁移或重建其他来源。

验收覆盖新旧会话格式、缓存和推理拆分、同一消息更新、损坏后恢复、跨文件副本、冷启动和导出。发布前检查两种架构的助手及许可，并从安装包提取助手，用合成会话确认输出不含正文。

### 后续来源接入条件

上游规则和样本可以逐项采用。直接接入某个来源前，先验证单次请求边界、日期和模型归属、缓存时长、推理拆分及失败记录。Codex 需要保留独立响应，Claude 需要保留完整流式用量，Antigravity 需要覆盖步骤表。已合并的请求不能按比例拆回单次计价。下方三批记录只证明列出的解析行为。两个 Rust 核心的美元估价需按[三方对账](UPSTREAM.md#第二阶段-三方对账)单独验证。

仅当候选实现通过同样本对账且能减少维护代码时，才评估随应用分发本地辅助程序。限制在指定来源，返回构造 [Generation](../Core/Usage.swift) 所需的字段和去重标识，排除正文、会话标题与工作区路径。保留 Neko 的文件监听、恢复、逐请求计价和额度授权。切换前核对离线运行、凭据隔离、包体积、双架构和签名。按来源独立切换，回退时保留导入文件并重建索引。

### 第三批对账 · ZCode、Hermes Agent、Cursor

至此 12 个来源中，Gemini CLI 直接接入 tokens-core，其他 11 个均已用合成样本对账。以下为锁定的 tokens-core 27.5.4 在隔离目录、禁网条件下的单文件或单库结果。样本见[来源测试](../Tests/AgentSourceTests.swift)。简化库缺列时上游未返回记录，因此又补齐上游查询所需字段交叉检查。

| 来源 | 结果和决定 |
| --- | --- |
| ZCode | `parse_zcode_sqlite` 在补列后返回两条。首条只有供应商总数时两条共 265 Token，补齐计算总数后为 190。Neko 两种情况均为 190，另从旧表补齐 10 Token 并保留一次零用量失败。旧 JSONL 样本的 `parse_zcode_file` 还计入没有用量字段的行。保留原有数据库和旧日志解析 |
| Hermes Agent | 补列后 `parse_hermes_sqlite` 与 Neko 的已知费用都是 0.60 美元。上游输出与推理相加共计 1,500,000,308 Token，Neko 从输出中扣除已含的 6 个推理 Token，合计 1,500,000,302。补入跨日消息时间后上游拆分汇总，Neko 仍按最后活动日计入，避免推断每次调用的用量 |
| Cursor | `parse_cursor_events_json` 保留最大快照的规则已用于手动导入和自动缓存。既有 JSON 样本均为 125 Token、0.42 美元。缺少 Max Mode 的 CSV 样本上游未返回记录。补列后 `parse_cursor_file` 将含普通输入的缓存写入列直接相加，结果为 260 Token，Neko 按总量核对后为 250。独立列对照均为 250。保留按列名识别与跨格式去重，见[导入规则](SOURCES.md#导入-cursor) |

### 第二批对账 · 现有五个客户端

2026-12-22，固定 [tokens-core 27.5.4](https://github.com/missuo/tokens/tree/3f1f8db1874a9e63355358a831f8b8335e055ec1/cli/tokens-core/src/sessions)，隔离主目录并禁止联网。直接运行单文件或单库入口，对照 [AgentSourceTests](../Tests/AgentSourceTests.swift) 和 [UsageTests](../Tests/UsageTests.swift) 的合成样本。结果只说明这些入口是否适合直接替换 Neko 当前路径，不代表完整 CLI 报表。

| 来源 | 复核结果与采取的措施 |
| --- | --- |
| DeepSeek Harness | `parse_dsh_file` 的压缩和明文副本返回相同去重键。去重后 2 次共 71 Token，与 Neko 一致。补测发现 ISO 时间记录被跳过，只有 `data.model` 时沿用先前请求模型。保留 Swift 解析，采用上游区分复用 ID 的规则，覆盖消息、压缩摘要和副本 |
| Kimi Code、Kimi CLI | `parse_kimi_code_file` 与 `parse_kimi_file` 合计 32 Token，Neko 另有 9 个压缩请求 Token。保留已配对的压缩用量 |
| WorkBuddy | `parse_workbuddy_file` 和 Neko 都得到 140 Token。前者将 30 个输出归在一起，Neko 拆出 12 个推理 Token，保留现有拆分 |
| Pi | `parse_pi_file` 对无会话头的简化样本返回空。补会话头后分支去重键可用，但未保留样本中的 0.5 美元客户端估价，保留现有金额来源和失败记录处理 |
| OpenCode | `parse_opencode_sqlite` 对缺少 `session_id` 的简化库返回空。补列后两条分支副本使用不同键，未返回压缩请求。保留 Neko 的迁移去重和旧 JSON 补缺规则 |

### 第一批对账 · Codex、Claude Code、Antigravity CLI

在 Apple Silicon 上按锁文件构建 [tokens-core 27.5.4](https://github.com/missuo/tokens/tree/3f1f8db1874a9e63355358a831f8b8335e055ec1/cli/tokens-core) 和 [tokscale-core 4.27.1](https://github.com/junhoyeo/tokscale/tree/859b7af80110213ad1434298e35fe6da0b8c2059/crates/tokscale-core)。两套核心在下表关注的指标上返回了相同结果。结论限于这些合成输入和调用方式。

| 案例 | Neko 的口径及结果 | 两套候选核心的输出 |
| --- | --- | --- |
| Codex 两个缓存字段交替及并存 | 普通输入 60、缓存读 140、输出 20，共 3 次请求 | 五项总数一致，返回 2 条记录，前两次被合并 |
| Codex 独立响应后跟缺少明细的快照 | 保留缓存读 290,000、推理 100 | 总量同为 301,000，缓存读和推理均为 0 |
| Codex 累计量增长后重放 | 2 次请求，缓存读 18 | 2 条记录，缓存读 0 |
| Claude 同一生成跨日更新 | 9 个 Token 归入 10 月 2 日 | 9 个 Token 归入 10 月 1 日 |
| Claude 同一回复多份副本 | 普通输出 5、推理 3 | 普通输出 8、推理 0，均去重为一条 |
| Antigravity 会话库和同名备用日志 | 1 条，共 40 个 Token | 五项计数一致 |
| Antigravity 两张表含同一响应和独立检查点 | 去重后 3 条，共 33 个 Token | 只返回主表的 1 条，共 7 个 Token |

仅比较总 Token 会漏掉计价和归日差异。对第二个样本再做两次对照，给后续快照补齐缓存和推理后两套核心都能恢复明细，截断在独立响应后则都没有返回记录。三个 Codex 样本和两次对照均用两套核心的单文件入口 `sessions::codex::parse_codex_file` 复测，差异在单文件解析时已出现。未传价格服务，未比较上游美元估价。未测真实日志、发布包体积、Intel、持续增量性能或上游完整 CLI 行为。

### 如何复核

1. 在 Neko 运行 `make lint` 和 `make test`。前三行分别取 [UsageRegressionTests](../Tests/UsageRegressionTests.swift) 的 `codexCacheAliases…` 追加后、`codexPrices…` 首次刷新和 `codexDistinguishes…` 样本。跨日取同文件的 `streamingReply…` 最后一轮。其余依次取 [UsageTests](../Tests/UsageTests.swift) 的 `combinedLogs…` 中 Claude 的三份副本、`agyCounters…` 和 `agyCheckpoints…`。
2. 在固定提交的 Tokens 的 `cli/` 和 Tokscale 仓库根目录分别执行 `cargo build --locked -p tokens-core` 和 `cargo build --locked -p tokscale-core`。本轮对账用 Rust 1.100.0。各自的 `sessions::codex::tests`、`sessions::claudecode::tests`、`sessions::antigravity_cli::tests` 也分别通过 209 和 299 项，不能替代同样本对账。
3. 每例使用独立临时主目录，保持原相对路径和数据库内容。运行解析时禁止联网及读取用户主目录。调用两个库的 `parse_local_unified_messages_with_pricing_uncached(options, None)`，指定合成主目录，关闭 `use_env_roots`，只选 `codex`、`claude`、`antigravity-cli`，按上海时区核对。记录逐条日期、模型、五项 Token 和一小时缓存写入量。上游消息条数不能直接作为 Neko 有效请求数。

## P2 年度报告范围

在[年度活动](../App/UI/ActivityPage.swift)中保留滚动 365 天视图，增加自然年的总量、活跃日、连续活跃、峰值日、模型和客户端分布、费用及缓存构成。复用[现有筛选与报表](../Core/Report.swift)。标明可见记录的起止日期和已知异常来源，缺失记录不能证明当天没有使用。

验证闰年、跨年、首年数据不足、费用缺价和空年份。用合成数据验证界面、键盘和辅助功能，逐日与 CSV 对账。
