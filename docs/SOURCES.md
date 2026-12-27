# 用量、价格与额度

**本机记录回答用了多少，订阅快照回答还剩多少，API 等价估算不是账单。** 核对差异先对齐时区、日期、客户端、模型和扫描时间，再比较 Token 构成、价目表版本与金额来源。清理历史或换设备会改变本机可见总数，不能从模型名推断订阅账号。

## 用量来源

默认目录见[客户端列表](../Core/Usage.swift)，实际接受的文件见[来源发现](../Core/Index/SourceFile.swift)。以下是不同客户端不能共用同一计量规则的原因。

| 来源 | 核对重点 |
| --- | --- |
| [Claude Code、Codex、Pi](../Core/Index/LogParser.swift) | Claude 流式片段取同次生成的完整用量。Codex 的独立响应可出现在压缩时或文件末尾，后续累计快照不能重复计数。Pi 分支会原样复制条目，响应 ID 可能缺失或复用 |
| [Antigravity CLI](../Core/Index/AgyDatabase.swift) | 检查点可能只在步骤表。模型编号只能在同库唯一匹配时使用；无对应有效数据库时读备用日志，不解析旧加密 PB。未公开的 ModelUsageStats 字段 1 是模型编号，2/3 是非缓存输入和含推理输出，4/5 是缓存写入和读取，9/10 是推理和普通输出 |
| [DeepSeek Harness、Kimi、WorkBuddy](../Core/Index/AgentLog.swift) | DeepSeek 跳过继承前缀，扩展名不保证已压缩。Kimi 的步骤汇总可能与 turn 重复，session 仅补配对的压缩请求。WorkBuddy 积分不折算成美元 |
| [ZCode、OpenCode、Hermes](../Core/Index/AgentDatabase.swift) | ZCode 新旧记录的缓存和推理可能已计入输入输出。OpenCode 分支可能改写 ID，旧 JSON 只补数据库缺项。Hermes 是会话汇总，按最后活动日归集，缺失则取开始日；不能还原逐日分布或单次请求档位 |
| [Cursor](../Core/Index/CursorUsage.swift) | 只认用量导出，不按聊天推算。自动缓存只读以 `usage.` 开头、以 `.json` 或 `.csv` 结尾的普通文件。见[导入与缓存规则](#导入-cursor) |
| [Gemini CLI](../Core/Index/GeminiUsage.swift) | 只读 `~/.gemini/tmp/<项目>/chats/` 下以 `session-` 开头或以 UUID 命名的 JSON 和 JSONL。使用 [tokens-core 的 Gemini 解析器](https://github.com/missuo/tokens/blob/3f1f8db1874a9e63355358a831f8b8335e055ec1/cli/tokens-core/src/sessions/gemini.rs)，与 Antigravity CLI 分开统计 |

Gemini CLI 的直接用量记录按总量判断输入是否已含缓存，工具 Token 并入普通输入，思考 Token 单列。时间缺失时上游可能使用文件修改时间。仅有 `stats` 的会话按汇总记录展示，不按一次请求估价。逐条记录和汇总同时出现时，无法确定两者是否重叠，标记来源异常并保留上次结果。

JSONL 中同一消息 ID 可被后续行修订，文件变化时重读该会话。跨文件去重使用会话标识的摘要与解析结果中的序号，缺少会话标识时按文件区分。副本顺序不同或缺少标识时，不能保证跨文件完全去重。单文件上限 64 MiB，回传上限 32 MiB，解析超时 30 秒。写入未完成或文件异常时保留上次结果，待后续写入或刷新重试。

Codex 的 `cached_input_tokens` 和 `cache_read_input_tokens` 表示同一计数器。每条记录先取两者较大值，累计快照再与上一条做差。缓存读写之和最多等于输入总量。

DeepSeek Harness 对消息和压缩摘要分别去重。结合 ID、事件时间、服务商、模型和五项 Token 区分复用同一 ID 的调用。缺少 ID 时优先用事件序号，再回退到文件和偏移量。分支中原样复制的记录只计一次，仍兼容 ISO 时间和 `data.model`。

JSONL 末行已解码时，解析状态和读取位置一起前进。只写了一半的记录等下次追加后再解析。解析版本 7 首次刷新从现有日志和导入文件重建 v5 索引，保留 v4 文件。旧文件里无法还原的请求不会凭空补齐。WorkBuddy 和 ZCode 原始用量含 Responses 明细时，按含缓存的输入总数扣除读和写，推理从输出中单列。

回归用合成样本对照[增量与冷启动](ARCHITECTURE.md#索引一致性)。候选核心的实测差异和接入条件见[本地统计实施计划](LOCAL_USAGE.md)。上游格式参考 [OpenCode](https://github.com/anomalyco/opencode/blob/dev/packages/schema/src/token-usage.ts)、[Hermes](https://github.com/NousResearch/hermes-agent/blob/main/persistence/sqlite/_schema_ddl.py)、[Kimi](https://github.com/MoonshotAI/kimi-code/blob/main/docs/en/guides/sessions.md)、[DeepSeek](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/architecture.md)。

### 读懂总览和导出

- 总 Token 的五项互斥：普通输入、普通输出、缓存读、缓存写、推理。来源没有单列推理时不推算。缓存读取占比分母是全部 Token，命中率分母是输入侧总量。
- 有效请求按去重后的非零用量计。环比取上一段等长日期，无基数或费用不完整时隐藏相应比较。
- 日期按 Mac 本地日历，含起止日。点总览日期菜单中的「自定日期…」可选任意范围。总览、明细和 [CSV](../Core/Report.swift) 共用日期和客户端筛选。按客户端分组时常显各模型，图标根据模型名识别，未知模型用通用图标。其他日期范围顶部的「今天」沿用客户端筛选，菜单栏弹层按全部客户端计算。趋势和构成各自的时间范围不改变 CSV。
- CSV 前 12 列保持兼容。美元保留 8 位小数，必要时 9 位。未知金额留空，免费为 0；部分缺价时只累计已知金额，另列 `unpriced_requests`。只有 `rate_matched` 记录参与长上下文和缓存费用拆分，`rate_card` 标明生成用量快照时的价格版本。部分请求缺价时，费用明细隐藏每百万 Token 均价。
- [分享小票](ARCHITECTURE.md#分享小票)沿用同一份报表口径。活跃天数按有有效请求的自然日计，连续活跃从所选末日倒数。倍率对比选中区间的活跃日均与同一客户端筛选下截至末日的全部活跃日均。没有额外历史、来源不完整或所选指标无法比较时省略。费用日均包含免费日，有缺价则不显示费用倍率。费用走势中，无记录留空、零费用画短横线、缺价画虚线、部分缺价画空心柱，金额只计已知部分。

### 导入 Cursor

在「设置 → 本机用量 → Cursor 用量」导入 CSV 或带 `usageEventsDisplay` 的 JSON。日期用 ISO 8601，原文件与归一化结果各限 64 MiB。JSON 的 `totalCents` 和 `chargedCents` 是美分；CSV 的 `Cost` 是美元，部分表头的缓存写入已含基础输入。

在 `~/.config/tokens/cursor-cache/` 中，同名文件优先读取 JSON。JSON 无法读取或解析时改用 CSV，期间跟踪 CSV 的变化。JSON 恢复后只计 JSON，避免两份相加。目录和符号链接不参与选择。

同一 JSON 文件中，非空 `usageEventId` 相同的快照保留 Token 总量最大的一条，总量相同优先保留已知且较高的费用。缺少 ID 的行分别计入。不同事件即使时间、模型和用量都相同，也保留各自的次数。

导入只保存时间、模型、计数和金额，不保存事件 ID。跨文件按毫秒、模型、分项计数和相同记录的出现次数匹配，重复导入同一份文件不会增加用量。若不同导出包含同一事件的不同累计值，则无法据此识别为同一次请求。旧版导入时已丢弃的快照也无法从索引恢复。请保留原始导出。撤回时退出应用，把相应 `.scopeusage` 文件移出[支持目录](ARCHITECTURE.md#身份存储与回退)下的 Cursor 文件夹，再重新打开。

## 费用估算

优先采用日志中的正数美元金额，区分实报和客户端估算，明确免费保留零费用。其余逐请求查询本机缓存的[动态价目表](../Core/PricingCatalog.swift)，未命中时回退[内置价目表](../Core/RateCard.swift)。内置表优先匹配完整型号，Claude、Gemini、DeepSeek 再按动态表的规则识别日期和客户端后缀。两边都缺价的请求保留用量。全部缺价时总览、明细和菜单栏显示「—」，CSV 金额留空。明确免费和完成扫描后当天无请求仍显示 $0.00。部分缺价时只合计已知金额，费用明细列出缺价条数。不含订阅月费、套餐倍率、折扣、加速模式、工具费和税费。

启动和唤醒时检查缓存是否已满 6 小时。在总览手动刷新时，距上次同步超过 5 分钟就重新获取。「本机用量」可立即更新。弹层刷新和日志变化均不触发价目下载。OpenRouter 和 models.dev 都成功解析、非空且通过来源和合并规则校验后才更新缓存和同步时间。来源缺型号、已知档位或缓存报价意外消失时，保留上次兼容缓存。同步只重算已收录的事件，见[索引一致性](ARCHITECTURE.md#索引一致性)。

长上下文按**每次请求的含缓存输入**选档。合并基础报价相符的门槛，同一门槛优先采用 models.dev 原厂报价。整次请求采用输入量严格超过的最高一档，刚好等于门槛时仍按前一档计价。例：`gpt-6.3-astra` 普通输入 10,000、缓存读取 290,000、输出 1,000，一次请求为 $0.452，均分两次为 $0.236，差额 $0.216。缓存费已含在总价中，节省额只比较同档价格。[可复核样例](../Tests/UsageRegressionTests.swift)

按事件时间、单次用量和已知写入时长重算，保留实报、客户端估算和免费记录。下面的本地规则只用于标准 API 等价估算，单价为美元／百万 Token。上游提供同渠道、同档位和有效期的完整报价后，按[固定样本](../Tests/PricingCatalogTests.swift)和[历史重算](../Tests/UsageRegressionTests.swift)对账，一致后撤除对应补充规则。

| 适用范围 | 估算依据与边界 |
| --- | --- |
| OpenAI 写入 | [Responses API](https://developers.openai.com/api/docs/guides/prompt-caching) 的 `input_tokens_details.cache_write_tokens_details` 中，`ttl_30m_tokens` 与 `ttl_12h_tokens` 都有效且合计等于该次写入量时才分开计价。只在已核对型号、同档共同报价一致时使用独立的 12h 价。[当前核对的 Codex 版本](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/protocol/src/protocol.rs#L2626-L2660)只有写入总数，不能反推 12h |
| Claude 写入 | [cache_creation 明细](https://platform.claude.com/docs/en/build-with-claude/prompt-caching)中的 5m 和 1h 属于写入总量。超出总数时舍弃时长细分。未注明时长的部分按短时价估算 |
| Qwen3 Coder Flash | [Alibaba 标准文本价](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/providers/alibaba/models/qwen3-coder-flash.toml)的 32,000、128,000、256,000 三道门槛均支持离线匹配。缓存读沿用公开默认价，写入使用显式写价 |
| Google | [Gemini 3.6、3.7、3.8 Flash](https://ai.google.dev/gemini-api/docs/pricing#gemini-3.6-flash) 至 2026-12-31 UTC 的输入、输出、缓存读为 0.75 / 3.75 / 0.075。2027-01-01 起用标准价 1.50 / 7.50 / 0.15 或原厂新报价。日期切换按 UTC，报表归日仍按本地时区 |
| Google 历史路由 | [2.5 Pro](https://aistudio.google.com/docs/deprecations#gemini-2.5-pro-models) 自 2026-12-01 转向 3.8 Flash，之前按[旧价](https://github.com/anomalyco/models.dev/blob/0e7c973457ed9f642f7c5c734d0a11728328f487/providers/google/models/gemini-2.5-pro.toml)执行 20 万分档。[3.5 Flash](https://aistudio.google.com/docs/changelog#10-08-2026) 在 2026-10-08 前按[旧价](https://github.com/anomalyco/models.dev/blob/79c6f2c4a37b287be78bc93f22fff5646dafb953/providers/google/models/gemini-3.5-flash.toml) 1.5 / 9 / 0.15。仅有日期的边界取 UTC 零点。`gemini-flash-latest` 仅从[可确认的观察日](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/providers/google/models/gemini-flash-latest.toml) 2026-11-23 起估算，实际切换时刻未知，更早记录保留缺价 |
| Moonshot | [Kimi](https://platform.kimi.ai/docs/pricing/chat) K3、K3.1 Pro、K3.1 Pro Highspeed 的 5 分钟 / 1 小时写入分别为 3 / 6、2 / 4、4 / 8。写入 100 万，其中 25 万为 1 小时，Pro 缓存费为 $2.50。日志不明时长按短时计算。按[原厂](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/providers/moonshotai/models/kimi-k3.1-pro.toml)标准价折算，不用 Alibaba 的 1.837 覆盖原厂输入价 2。渠道前缀不证明实付金额 |
| GPT、DeepSeek、GLM | GPT 已知内置型号优先原厂价，单独的中转报价不能替代原厂标准价。GPT 有明确写价时采用本档写价，未单列写价的旧型号、DeepSeek 分时档及 GLM-5.3/5.4 按本档普通输入价估算。ZCode 已从普通输入扣除了缓存创建量，按未命中输入计回一次，[Z.ai 缓存存储](https://docs.z.ai/guides/capabilities/cache)不另收费。DeepSeek 分时优先，缺分时规则时沿用内置时段，未校正中国法定节假日 |

公开旧格式的缓存字段缺失或零占位不视作免费。补价须匹配型号、输入、输出和已有缓存字段，不跨档借价。缺少适用读写价且该请求使用了相应计数时保留缺价。明确免费记录仍为零。没有单独 1 小时价时按已知短时写价估算。有明确的 12h 用量却没有匹配的同档报价时保留缺价。日志中的已知渠道仅用于核对，主金额不推测实际结算渠道。

- 断网时可用[生成的标准价](../Core/StandardRates.swift)与[本地历史和补充规则](../Core/RateCard.swift)。取价范围和更新步骤见[离线快照](UPSTREAM.md#c2-生成离线快照)。
- `make prices` 分别用内置表和新下载的双源合并表核对 [OpenAI](https://developers.openai.com/api/docs/pricing/) 和 [Anthropic](https://platform.claude.com/docs/en/about-claude/pricing) 的公开标准价、缓存和适用门槛，并检查合并表里的 Gemini 调价、DeepSeek 分时、Claude 日期型号、Kimi 缓存时长和 Qwen 多档计价，不改价。没有可用缓存价的 GPT Pro 暂不估算，缺少写入时长时按短时价。
- 其他供应商和历史价格人工核对：[Gemini](https://ai.google.dev/gemini-api/docs/pricing)、[Google Cloud](https://cloud.google.com/model-garden/pricing)、[DeepSeek](https://api-docs.deepseek.com/quick_start/pricing/)（按 UTC 工作日，不校正法定节假日）、[Z.ai](https://docs.z.ai/guides/overview/pricing)、[Kimi](https://www.kimi.ai/help/kimi-api/api-pricing)、[MiniMax](https://www.minimax.io/blog/m4)、[腾讯云](https://indonesia.tencentcloud.com/document/product/1300/78937)。部分历史价参考 [LiteLLM](https://github.com/BerriAI/litellm/blob/main/model_prices_and_context_window.json)。

## 账户及周期

「额度 → ＋」列出候选服务。发现客户端、模型或环境变量不证明登录有效，也不授予联网权限。

| 选择 | 本次 | 后续 |
| --- | --- | --- |
| 仅使用本机快照 | 读本机记录 | 不联网 |
| 仅查一次 | 主动查询 | 不授予后台权限 |
| 连接并查询、保存并查询 | 立即查询 | 按全局设置刷新 |
| 停止联网查询 | 撤销授权 | 需再次确认 |

- 旧设置缺少 `queryApproved` 视为未授权。更换密钥、服务或地址要重新确认。「显示额度」关闭时停止该服务的快照采集、手动与自动查询，保留授权和本机 Token 计量。重新打开按原授权恢复。移除服务会撤销接入。
- 定时查询只服务于当前在顶部菜单栏常驻的服务（在各服务详情页或「设置 → 菜单栏主读数」中互斥单选）。选中的已授权服务（含余额类 API 服务）按全局频率定时查询；纯本机快照服务仅读本机记录。仅图标、系统读数、今日 Token 或费用均不需要定时查询。
- 顶部菜单栏常驻服务最多显示 2 项（1 项单行紧邻拼接，2 项双行右对齐，与卡片/弹层同序）；勾选后可在该服务详情页的「弹层 / 菜单栏」双列表中分别选择。菜单栏周期标签统一缩写为 `5h / 周 / 月`，可在「设置 → 菜单栏」中按需开启「显示服务图标」（默认关闭）并切换「菜单栏间距」（紧凑 / 标准 / 宽松）。旧配置中的 `Codex 每周剩余` 自动映射为常驻 Codex，`最低剩余额度` 已精简为不显示。
- 打开弹层时按已选周期及余额等读数查询，打开额度页时查询全部已启用且已授权的服务。优先显示缓存，满 1 分钟才按本次打开刷新；重置到期以原重置规则为准。停留在界面不会开启额外轮询。对应界面的刷新按钮和 ⌘R 可手动查询，其他页面只读本机记录。菜单栏明确勾选的周期过期或暂缺时隐藏对应读数，保留选择。同组周期固定按 5 小时、整体每周、专属每周、其他排列（旧配置中的自定义顺序仅保留解码兼容）。
- 「设置 → 联网额度刷新」默认 3 分钟。手动模式关闭全部自动查询，包括打开界面时的查询。锁屏、切出用户或睡眠期间暂停，解锁且恢复使用后只检查常驻读数是否到期。同一服务合并并发请求，保留服务端限流和临时失败退避。密钥被拒或钥匙串不可用时停止自动重试，修复后手动刷新。
- 套餐和周期必须来自一次观测。忽略没有任何额度或余额的快照。新快照只含部分周期时，不从旧快照补齐。匿名快照不能确认切号。身份冲突时停用常驻读数，未确认身份前隐藏旧别名和周期偏好。主动查询结果只在内存中保留。
- 已知重置点到时隐藏，不假定恢复 100%。无重置点最多显示 1 小时，旧观测不用于常驻读数。重读不会延长有效期。

### 订阅和快照

- **Codex** 默认读日志。经确认后使用签名匹配的官方 [App Server](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/app-server/README.md)，启动本身可能联网。私有管道核对网关、路由和查询前后身份及工作区，不登录或切号。不兼容时保留本机路径。仅[官方枚举](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/tui/src/subscription.rs)区分 Pro 100/200/500，第三方 Pro 不推断等级。
- **Claude Code** 用[状态栏](https://code.claude.com/docs/en/statusline)快照，通常首次响应后才有额度。模型或 OAuth 应用专属窗口不替代整体周额度。不登录、不提取或刷新 OAuth 凭证，不直接请求订阅接口，见[认证约束](https://code.claude.com/docs/en/legal-and-compliance)。
- **Claude HUD** 读 `~/.claude/plugins/claude-hud/heartbeat.json` 及同目录 config.json 的 `display.externalUsagePath`、`display.externalUsageWritePath`。仅接受主目录内的普通 JSON，拒绝已知凭据文件名，单文件上限 256 KiB。
- **Antigravity CLI** 支持[状态栏](https://antigravity.google/docs/cli/statusline/)或经确认运行 [agy usage --json](https://antigravity.google/docs/cli/commands/usage/)（1.5.22+ 登录会话，不支持 Gemini API Key 模式）。CLI 可能联网；不读 Google 凭证、不探测内部 RPC、不发提示词。参见[服务条款](https://antigravity.google/terms)。

### 接入状态栏

固定应用位置，在「额度 → ＋」或账户详情底部的「接入方式」复制命令，填入客户端的 `statusLine.command`。移动应用或从 TokenScope 升级后重新复制。仅采集没有显示输出；已有渲染器时将「复制管道前缀」放在原命令前，标准输入会原样传递，只与可信本地命令组合。回调只保存额度和观测时间。停用时恢复原命令，Neko 不改客户端配置。

## API 余额与套餐

从「额度 → ＋」选择实际服务商，不按 Pi、OpenCode 等客户端推测账户。支持 [DeepSeek](https://api-docs.deepseek.com/api/get-user-balance/)、[智谱国内余额](https://github.com/hucuyuu/zhipu-balance/blob/main/README.zh-CN.md)与 [GLM Coding Plan](https://github.com/steipete/CodexBar/blob/main/docs/zai.md)，见[端点和响应格式](../Core/Limits/APIAccount.swift)。支持推理不等于支持余额查询。

内置服务可选应用启动时可见的[环境变量](../Core/Limits/ServiceDiscovery.swift)，确认后复制到钥匙串，环境变更需重新保存。兼容接口只能手填。密钥与地址绑定，Bearer 只发往确认的 HTTPS GET 地址，不允许用户信息、查询参数、片段、重定向、Cookie 或缓存。移除时先删本机密钥，失败可重试。服务端密钥由用户管理。

兼容余额示例：`{"balance":12.34,"currency":"USD"}`，币种须为三位字母。兼容快照中 `used_percentage` 是已用百分比，`resets_at` 支持 ISO 8601 或 Unix 秒：

```json
{
  "updated_at": "2026-12-19T08:30:00Z",
  "five_hour": { "used_percentage": 21, "resets_at": "2026-12-19T12:00:00Z" },
  "seven_day": { "used_percentage": 62, "resets_at": "2026-12-23T01:00:00Z" }
}
```
