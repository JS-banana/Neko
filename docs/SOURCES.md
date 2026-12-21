# 用量、价格与额度

Neko 从本机记录统计 Token，按日志金额或标准 API 价格核对费用，从服务商提供的窗口读取订阅剩余量。三者独立计算。模型名无法证明使用了哪个订阅账号，API 等价估算也不能说明实际扣费。

## 用量来源

应用只读客户端记录。时间按 Mac 本地日历归集，优先取响应或完成时间，缺失时取来源提供的事件时间。清理客户端历史或迁移设备会改变本机可见总数。切换时区后重新归日。

| 客户端 | 默认位置 | 取数与去重 |
| --- | --- | --- |
| Claude Code | `~/.claude/projects` | assistant 的 `message.usage`。消息 ID 和可用的请求 ID 标识一次生成，流式片段保留更完整的输出。区分短时和 1 小时缓存写入 |
| Codex | `~/.codex/sessions`、`~/.codex/archived_sessions` | JSONL 和 JSONL.ZST。按 `token_usage_record` 的响应 ID 计量，包括上下文压缩和文件末尾的独立响应。同一调用的 `token_count` 更新累计基线和额度，不重复计数。旧日志回退到本次用量或累计差值 |
| Antigravity CLI | `~/.gemini/antigravity-cli/{conversations,brain}` | 读取 SQLite 的 `gen_metadata`，从步骤表补时间和独立的 CHECKPOINT。检查点模型仅从同库唯一匹配的模型编号推断。无同名数据库时读取 `transcript.jsonl`。不解析旧的加密 PB |
| Pi | `~/.pi/agent/sessions` | 按条目 ID 与时间戳去重分支副本。没有条目 ID 时退到响应 ID，再退到文件内偏移。优先使用响应模型和日志费用 |
| DeepSeek Harness | `~/.dsh/sessions` | 支持 `session.jsonl`、`session.vN.jsonl` 及其 `.zstd` 文件。处理 `assistant/message` 与 `compaction/summary`，跳过继承前缀，按消息或摘要 ID 去重 |
| ZCode | `~/.zcode/cli/db/db.sqlite` | 优先 `model_usage`，从 `message` 补旧记录。使用总数识别输入与缓存、输出与推理的重叠。没有数据库时读取 `~/.zcode/projects` 中带计数的 JSONL |
| Kimi Code / Kimi CLI | `~/.kimi-code/sessions`、`~/.kimi/sessions` | 读取 `wire.jsonl` 的 `usage.record` 和旧版 `StatusUpdate`。只计 turn 记录及能配对到压缩请求的 session 记录。忽略重复的步骤汇总 |
| OpenCode | `~/.local/share/opencode` | 默认库和分渠道的 `opencode-*.db`。按 ID 合并 `session_message` 与 `message`，保留独立压缩用量。分支改写 ID 时用原始毫秒时间、模型和计数匹配副本。`storage/message` 只补数据库没有的旧 JSON |
| Hermes Agent | `~/.hermes/state.db`、`~/.hermes/profiles/*/state.db` | 优先 `session_model_usage`，未分项的会话读取 `sessions`。会话汇总按最后活动日计入，缺失时回退到起始时间。无法还原逐日分布，按汇总记录展示，缺少金额时不推测单次上下文档位 |
| Cursor | 设置中导入，或 `~/.config/tokens/cursor-cache/usage*.json`、`usage*.csv` | 读取导出字段。同名缓存优先 JSON，重叠文件按事件时间、模型和用量去重。无计量信息的聊天记录不会用于估算 |
| WorkBuddy | `~/.workbuddy/projects`、`~/.workbuddy-ai/projects` | 读取 JSONL 中的消息和工具调用用量，按服务端消息 ID、追踪 ID 或条目去重。优先取实际模型和 `rawUsage`，不把积分换算成美元 |

### 读懂总览和导出

- 总 Token 包括非缓存输入、普通输出、缓存读取、缓存写入和推理。推理已从普通输出中扣除。构成条里的缓存读取占比以总 Token 为分母，缓存命中率以输入侧总量为分母。
- Codex、Claude、Hermes 和 DeepSeek Harness 的原始输出已包含推理。OpenCode 的五项可以直接相加。来源没有独立推理计数时保留原始输出，不按文本长度推算。
- 有效请求按去重后的非零用量计算。零用量失败单列。无法判断是否失败时不作推断。包含会话汇总时，界面用「有效记录」区分汇总和请求。
- 自定范围包含起止日。切换客户端会保留日期。环比使用上一段等长日期，当天取已记录的用量。上一段无基数或费用不完整时隐藏相应比较。总览与用量明细默认今天。用量趋势和 Token 构成分别选择时间范围，默认均为最近 30 天。年度活动和每周习惯固定为过去 365 天。客户端筛选作用于全部区块。
- CSV 按顶部总览所选日期、客户端和模型逐日导出。趋势和构成的范围选择不改变 CSV。前 12 列沿用旧版顺序，美元金额保留 8 位小数，必要时用 9 位。未知金额留空，免费记录为 0。若同组只有部分能定价，金额仅含该部分，缺价数见 `unpriced_requests`。
- `zero_usage_errors` 和 `aggregate_records` 标明失败和汇总。`reported`、`client_estimates`、`free` 记录实报、客户端估算与免费条数。只有能按内置价格核对的 `rate_matched` 记录参与长上下文与缓存费用拆分，`rate_card` 标明价目表版本。

### 导入 Cursor

在 Cursor 的用量页面导出 CSV 或 JSON，打开「设置 → 本机用量 → Cursor 用量」导入。支持新旧 CSV 表头和带 `usageEventsDisplay` 的 JSON，日期使用 ISO 8601。原文件与归一化后的数据分别限 64 MB。JSON 优先使用 `tokenUsage.totalCents`，其次用正数 `chargedCents`，美分换算为美元。CSV 优先使用 `Cost`，按 `Total Tokens` 检查缓存写入列是否已含基础输入。

Neko 只保存时间、模型、计数和金额等必要字段，位置见[存储与回退](ARCHITECTURE.md#身份存储与回退)。同一导入重复执行不增加用量。要撤回某次导入，请先退出应用，把对应的 `.scopeusage` 文件移出 Cursor 目录，再重新打开。保留原始导出文件。

## 费用估算

优先采用日志中的正数美元金额，区分实报和客户端估算。没有正数金额但有明确免费标识时保留零费用。其余逐请求记录按[内置价目表](../Core/RateCard.swift)折算。未知型号保留 Token 和记录数。部分可估时用「≥」标记，费用占比只比较已定价的部分。全部缺价时显示「未定价」。不将订阅月费、余额、折扣、加速模式、工具费用或税费并入标准估算。

以一条 `gpt-6.3-astra` 请求为例，普通输入 10,000、缓存读取 290,000、输出 1,000，共 301,000 Token。按每百万 Token 的美元单价计算，普通档为 $0.236。含缓存输入共 300,000，整次请求进入长档，总价 $0.452，长上下文加价 $0.216。分成多次低于门槛的请求不会加价。缓存费用已包含在总价中，缓存节省额只比较同档命中部分与普通输入的差额。各事件先按原精度汇总，最后显示时再舍入。核对其他工具的普通档估算时，先对齐请求数和 Token，再比较费用明细里的普通档金额。混合日志金额或其他计价来源时，加价前小计只扣除已识别的分档加价。

### 价目表维护

价目表随应用分发，版本号见 [RateCard.revision](../Core/RateCard.swift)，导出时写入 CSV 的 `rate_card` 列。单价按每百万 Token 计，币种为美元。应用不会自动下载费率。日志保留原型号，查价时识别路径末段、明确的型号别名和支持的版本后缀。

- [OpenAI](https://developers.openai.com/api/docs/pricing/) 有长上下文分档的 GPT 型号以每次请求的含缓存输入选档。超过 272,000 Token 时整次调用使用长档。用量只有缓存写入数且未提供时长时按短时价估算，无法区分 12 小时写入。
- [Anthropic](https://platform.claude.com/docs/en/about-claude/pricing) 的 Haiku 5.5 分界为 100,000 输入 Token。Claude Code 在日志提供时使用 1 小时写入单价。
- [Google Gemini](https://ai.google.dev/gemini-api/docs/pricing) 与 [Google Cloud](https://cloud.google.com/model-garden/pricing) 的 Gemini 3.7 / 3.8 Flash 按 2027-01-01 00:00 UTC 划分新旧单价。带 Antigravity 前缀的已识别型号按对应基础模型折算。
- [DeepSeek](https://api-docs.deepseek.com/quick_start/pricing/) 按周一至周五的 UTC 高峰时段选价，未单独校正中国法定节假日。
- [Z.ai](https://docs.z.ai/guides/overview/pricing)、[Kimi API](https://www.kimi.ai/help/kimi-api/api-pricing)、[MiniMax](https://www.minimax.io/blog/m4) 和 [腾讯云](https://indonesia.tencentcloud.com/document/product/1300/78937) 使用公开美元标价。[Kimi Code 的 k3-256k](https://www.kimi.com/code/docs/en/kimi-code/models) 按 K3 API 等价估算，不代表套餐倍率。部分历史型号参考 [LiteLLM](https://github.com/BerriAI/litellm/blob/main/model_prices_and_context_window.json)。

`make prices` 下载 OpenAI 与 Anthropic 的公开 Markdown 价目表，用[独立测试](../Tests/OfficialPricingTests.swift)对照标准文本档、缓存和适用门槛。它不需要账号，不修改本地价目表。上游缺少可用缓存价的 GPT Pro 型号暂不估算。其余供应商和历史价格须按上方资料逐项核对。差异通过代码审查和合成样本验证后再发版。

调整已有单价时保留旧价与生效时间，更新 `RateCard.revision`，覆盖分界两侧的请求和历史重算。[索引](../Core/Index/UsageStore.swift)在同一事务中按原事件时间、单次 Token 构成与 1 小时写入量重算。保留日志金额、客户端估算和明确免费记录。会话汇总缺少单次请求长度时不推测分档。

## 订阅和快照

- **Codex** 默认从最近有效的本地 `token_count` 事件读取 `rate_limits`，按 `window_minutes` 命名周期。用户在额度页确认连接或单次查询后，可启动签名匹配的官方 [Codex App Server](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/app-server/README.md)，通过私有管道核对服务商、网关、ChatGPT 身份及路由，再读 `account/rateLimits/read`。CLI 启动和查询都可能联网。Neko 不读凭据文件，不登录或切换账号。网关不匹配、未登录、超时或切号时保留先前观测并提示。识别以 0.177.4 协议为基准，不支持安全查询的版本只保留本地路径。
- 仅在 Codex 官方枚举中将 `prolite`、`pro`、`promax` 依次显示为 Pro 100、Pro 200、Pro 500。三者的[周额度由 ChatGPT 和 Codex 共享](https://help.openai.com/en/articles/9793128-about-chatgpt-pro-tiers)。组织和教育枚举按[状态页](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/tui/src/subscription.rs)精确匹配。第三方文字 Pro 只表示系列，未知代码保留在详情。只用主额度桶的 10,080 分钟窗口显示固定周剩余，独立额度另列。不混合不同观测的周期，不按价格或模型推断等级。
- **Claude Code** 可接收[官方状态栏](https://code.claude.com/docs/en/statusline)的 rate_limits。订阅会话通常需要先获得一次响应才有额度。每次只使用同一份观测，缺失周期不会从旧快照补齐。兼容快照中单列的 Opus、Sonnet 和 OAuth 应用周额度独立展示，字段参考 [CodexBar 的窗口解析](https://github.com/steipete/CodexBar/blob/main/Sources/CodexBarCore/Providers/Claude/ClaudeOAuth/ClaudeOAuthUsageFetcher.swift)。应用不登录、不提取或刷新 OAuth 凭证，不直接请求 Claude 的订阅接口。可参阅[官方认证约束](https://code.claude.com/docs/en/legal-and-compliance)。
- **Claude HUD** 自动读取 `~/.claude/plugins/claude-hud/heartbeat.json` 中的状态栏字段，以及同目录 config.json 的 display.externalUsagePath 和 display.externalUsageWritePath 指定的本机 JSON 快照。解析路径后只接受用户主目录内的普通 JSON 文件，拒绝已知的凭据文件名。单文件上限 256 KB。接入 API Key 的用户可以保留现有 HUD 或由网关提供下文的响应。
- **agy** 可接收[官方状态栏](https://antigravity.google/docs/cli/statusline/)的 quota。确认「连接并查询」后，Neko 定期运行 [agy usage --json](https://antigravity.google/docs/cli/commands/usage/)。支持 CLI 1.5.22 起的登录会话，Gemini API Key 模式不支持此命令。官方 CLI 可能联网。应用本身不读取 Google 凭证，不探测内部 RPC，不发送模型提示。此策略参考 [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/antigravity.md) 和 [Antigravity 条款](https://antigravity.google/terms)，不承诺联网查询零风险。
- **Pi** 的会话日志提供用量。查余额时在 API 账户中选择实际服务商，Pi 不额外推测订阅窗口。

### 账户及周期

「额度 → ＋」优先展示已发现的服务。本机有客户端、模型记录或环境变量，只说明它可能可用，不证明当前登录或密钥有效。Pi、OpenCode 等客户端的 DeepSeek 和 GLM 模型记录按服务商合并，具体账户以用户选择的凭据为准。

| 用户操作 | 本次行为 | 后续联网 |
| --- | --- | --- |
| 仅使用本机快照 | 从本机日志或快照取数 | 不授权后台查询 |
| 仅查一次 | 主动查询一次 | 不授予后台权限 |
| 连接并查询、保存并查询 | 通过官方 CLI 或指定的 HTTPS 地址查询 | 按全局联网设置刷新 |
| 停止联网查询 | 撤销该连接的联网授权 | 再次确认后才能恢复自动查询 |

旧数据缺少 `queryApproved` 时按未授权处理。更换密钥、服务或目标地址后需要重新确认。额度页工具栏刷新本机快照和已授权账户，其他页面与菜单栏弹层的刷新只重读本机记录。账户详情的「…」提供暂停、移除和停止联网查询等操作。

「设置 → 联网额度刷新」对所有已授权账户生效，可选 1、3、5、10、15 分钟或手动，默认每 3 分钟刷新。升级时保留已有选择。原先选用的 30 或 60 分钟仍然有效，改选后不再提供。

启动、网络恢复和唤醒时，Neko 会检查已授权账户是否到期。已知重置时间后约 5 秒补查。手动模式只在用户主动发起时查询。临时失败从 1 分钟开始退避，最长 30 分钟，服务商返回的更长等待时间优先。密钥被拒绝或钥匙串不可用时，本次运行停止自动重试，修复后可手动刷新。

暂停或移除连接不影响 Token 计量。移除本地来源后需主动重连。按服务和周期保存显示顺序，弹层可以单独隐藏周期。固定周剩余不使用 5 小时或最低额度替代。

一次观测中的套餐与周期一起使用。Codex 主动查询会核对查询前后的身份和工作区，只保存用于区分账号的摘要。主动查询结果存在内存里。更晚的匿名快照不足以核实身份，冲突时提示核对，常驻读数暂停使用该结果。重开后若不能确认是原账号，先隐藏原别名与周期偏好。核对后同一账号恢复原选择，不同账号重新配置。

已知重置点的窗口在到点后隐藏。没有重置时间的窗口最多显示 1 小时。超过 1 小时的旧观测不参与常驻读数。重读快照不会改变观测时间，也不会在重置后假定剩余 100%。跨设备使用可能使本机读数滞后。

### 接入状态栏

把 Neko 放到固定位置，在「额度 → ＋」中选择 Claude Code，或从已连接账户的「… → 接入方式」进入。Antigravity 使用 CLI 查询时无需配置状态栏。复制命令，填入客户端的 `statusLine.command`。从 TokenScope 升级或移动应用后重新复制。兼容读取旧版 `~/.claude/tokenscope-usage.json`。

已有状态栏渲染器时，把「复制管道前缀」的内容放在原命令之前。前缀将标准输入原样传给已有渲染器，只与可信的本地命令组合。只采集时选「复制命令」，此模式没有显示输出。回调只写额度和观测时间。Neko 不修改客户端配置，停用时恢复原命令即可。

## API 余额与套餐

从「额度 → ＋」选择服务。「保存并查询」会立即查询并按全局设置自动刷新。同一地址与密钥不能重复添加。DeepSeek 支持 `DEEPSEEK_API_KEY`，智谱国内站支持 `ZHIPUAI_API_KEY`、`BIGMODEL_API_KEY`、`GLM_API_KEY`。仅列出启动 Neko 时进程能看到的变量名，用户选择并确认后复制到 Neko 钥匙串。环境变量后续变化需重新保存。切换服务会取消已选变量，兼容接口只接受手动填写。

密钥存在本机钥匙串，使用 Bearer 请求头，只发给确认的 HTTPS 地址。客户端拒绝重定向，停用 Cookie、凭据缓存和 URL 缓存。自定义地址不能含用户信息、查询参数或片段。更换服务或地址必须重填密钥。

| 服务 | GET 路径 | 结果 |
| --- | --- | --- |
| [DeepSeek](https://api-docs.deepseek.com/api/get-user-balance/) | `api.deepseek.com/user/balance` | 按币种显示可用、充值和赠送余额 |
| [GLM 预付费](https://github.com/hucuyuu/zhipu-balance/blob/main/README.zh-CN.md) | `open.bigmodel.cn/api/biz/account/query-customer-account-report` | 可用余额及接口返回的累计充值、赠送、已用、冻结金额 |
| [GLM Coding Plan](https://github.com/steipete/CodexBar/blob/main/docs/zai.md) | `open.bigmodel.cn/api/monitor/usage/quota/limit` | 个人套餐的限额窗口、重置点和 MCP 用量 |
| 兼容用量接口 | 用户指定的完整 HTTPS 地址 | 识别上述余额、额度或 HUD 快照格式 |

兼容余额需提供三位字母币种，例如 `{"balance":12.34,"currency":"USD"}`。GLM 预付接口缺省币种按人民币显示。GLM 两条路径来自开源客户端，可能随提供方变化。支持推理接口并不保证支持余额查询。移除账户先删除本机密钥，失败时保留账户以便重试。服务端密钥由用户自行管理。

兼容快照的合成示例中，`used_percentage` 表示已用百分比，`resets_at` 支持 ISO 8601 或 Unix 秒。

```json
{
  "updated_at": "2026-12-19T08:30:00Z",
  "five_hour": { "used_percentage": 21, "resets_at": "2026-12-19T12:00:00Z" },
  "seven_day": { "used_percentage": 62, "resets_at": "2026-12-23T01:00:00Z" }
}
```

## 核对数据

先对齐时区、日期、客户端、模型和最后一次扫描时间，再比较 Token 各项、价目表版本与金额来源。云端保留的历史可能多于本地现存文件。回归测试使用合成响应、离线管道和隔离的临时钥匙串条目，分别核对成功、缺失、拒绝授权和重试。

解析参考 [ccusage](https://github.com/ccusage/ccusage/blob/main/rust/adapters/codex/src/parser/usage.rs)、[Tokscale](https://github.com/junhoyeo/tokscale/blob/main/crates/tokscale-core/src/sessions/codex.rs)、[Tokens 各客户端实现](https://github.com/missuo/tokens/tree/main/cli/tokens-core/src/sessions)、[OpenCode 的用量定义](https://github.com/anomalyco/opencode/blob/dev/packages/schema/src/token-usage.ts)、[Hermes 的汇总结构](https://github.com/NousResearch/hermes-agent/blob/main/persistence/sqlite/_schema_ddl.py)和[计数口径](https://github.com/NousResearch/hermes-agent/blob/main/agent/usage_pricing.py)、[Kimi Code 会话](https://github.com/MoonshotAI/kimi-code/blob/main/docs/en/guides/sessions.md)、[DeepSeek Harness 架构](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/architecture.md)。

agy 的 ModelUsageStats 字段 1 是模型编号，2 是非缓存输入，3 是含推理的输出，4 和 5 是缓存写入和读取，9 和 10 是推理和普通输出。这些内部字段来自开源实现和本地记录交叉核对，客户端版本变化可能影响可用性。
