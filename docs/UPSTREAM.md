# Core 上游复用与计价实施计划

目标是让用户能核对每笔估算，断网时仍能使用，更新失败时不丢失原先可信的结果。通用解析、模型资料和计价能力优先复用上游。Neko 负责本机增量、请求边界、历史归日、隐私和展示一致性。普通型号和报价变化应尽量通过数据更新解决。

## 接手与进度

**A1 至 D2 本轮已验收。** [PR #13](https://github.com/JS-banana/Neko/pull/13) 使用 [25 个型号的离线快照](#c2-生成离线快照)和 v5 索引，保留锁定的 Gemini 解析器与逐请求计价。分档报价复核见[交接基线](#交接基线)，升级验证见[升级证据](#升级证据)，初始对账见 [B1](#b1-离线复测)。下一次收到[维护报告](#d1-跟踪变化)后按 [D2](#d2-处理一次上游更新)复核变化。

1. 在仓库根目录核对现场。先读 [AGENTS.md](../AGENTS.md)、[费用估算](SOURCES.md#费用估算)和[索引一致性](ARCHITECTURE.md#索引一致性)。本文描述实施顺序，现行行为以源码和测试为准。
2. 对照[交接基线](#交接基线)。若提交或工作区变化，逐项确认哪些修复已在场，不重置、不覆盖其他改动。只拿到旧提交时，先定位缺失的工作区修复，不能把下文验证结果套用到旧版。
3. 按下表自上而下执行。每项先复现，再修改，最后复测。在授权范围内连续推进。遇到[决策边界](#决策边界)时，只暂停依赖该选择的部分。

```sh
rtk git status --short --branch
rtk git rev-parse HEAD
rtk git worktree list
rtk git diff --stat
rtk git diff --cached --stat
rtk proxy git diff HEAD -- App Core Tests Tokens Makefile scripts/compare_usage.sh
```

| 顺序 | 状态 | 可验收的交付物 | 前置条件 |
| --- | --- | --- | --- |
| [A1](#a1-阻止残缺报价覆盖) | [已验收](#本轮证据) | 残缺价目不能改变已有金额、版本或同步时间 | 核对交接基线 |
| [A2](#a2-修正已确认的报价差异) | [已验收](#本轮证据) | 历史优惠和缓存时长有独立预期，渠道差异有明确处理结果 | A1 |
| [A3](#a3-验收现有分支) | [已验收](#本轮证据) | 同一候选版本的全链路结果、未验证边界与合入建议 | A1、A2 |
| [B1](#b1-分开比较解析与计价) | [已验收](#b1-离线复测) | 可重复的三方同样本对账和逐条差异表 | A3 确定比较基线 |
| [B2](#b2-按能力决定复用范围) | [已验收](#复用决定) | 每项能力的接入决定、验证成本与退出条件 | B1 |
| [C1](#c1-保留计价所需的事实) | [已验收](#升级证据) | 可重放的请求事实和旧数据兼容验证 | B2 |
| [C2](#c2-生成离线快照) | [已验收](#升级证据) | 从固定上游输入生成可复现、可离线使用的价目 | C1 |
| [C3](#c3-并行核对与切换) | [已验收](#升级证据) | 新旧路径对照、分批切换与回退演练 | C2 |
| [D1](#d1-跟踪变化) | [已验收](#d1-跟踪变化) | 独立的上游变化报告和离线回归检查 | C3，沿用 B1 的对账方法 |
| [D2](#d2-处理一次上游更新) | [已验收](#d2-处理一次上游更新) | 完成一次升级或有依据地保留旧版，留下复核记录 | D1 |

每完成一项或中断时，更新表中状态、开头的下一项和交接基线。状态用「待开始 / 进行中 / 受阻 / 已验收」。在对应行链接证据或写明日期、提交或未提交范围、验证命令和结果、剩余风险。受阻时记下最小复现、恢复条件和仍能独立推进的事。进度只在这里维护。

### 本轮证据

以下为 A1 至 A3 的阶段记录。B2 以后的结果以[升级证据](#升级证据)为准。

2026-12-24，`feat/ui-polish` 工作区，基于 `2d0ecfe` 和交接时全部未提交改动。无暂存。未改动远端。

- **A1**。先运行 `rtk make test`，Xcode 依赖解析受限。临时 SwiftPM 测试目标复用本机缓存 zstd、已构建的 Gemini 助手及相同 Core、Tests，按 Swift 6、MainActor 运行。新测试 `nonemptyTruncatedResponsesCannotMaskBuiltinTiers` 在修改前返回一条平价而失败。修改后 `swift test --filter 'PricingCatalogTests|incompleteSync|repricingKeeps'` 16 项通过。含单独缺长档、缺 Qwen、同条数换名、同版本丢来源、分时及 1h 退化、核实下线保留历史、规则替换、断网、单源失败、写盘失败及取消。只读 SQLite 核对 A → 拒绝 B → C 为 $1.98 → $1.98 → $2.10，缓存、时间、快照、旧 CSV 对齐。仅改价未扫描追加记录。此处内存指测试中的快照和候选，真实 App 发布时序另见 A3。缓存格式 4，保留双源型号清单，格式 3 及以下保留文件但不激活。完整双源见 A2。后续补测单个来源撤下同价型号时的审核路径。先复现显式审核仍被拒绝，再验证原价与替换价均匹配才接受，未审核或替换价不符仍拒绝。
- **A2**。先用历史路由、Kimi 渠道和缓存时长测试复现错误，再补缓存读缺失、跨档误用和 ZCode 回归。内置修订 `2026-12-24.2`，解析版本仍为 6。模型来源、价格依据和撤除条件见[费用估算](SOURCES.md#费用估算)。固定样本覆盖三款 Gemini Flash 跨年 $0.75 → $1.50、历史别名、Kimi 混写 $2.50、GPT 长档、DeepSeek UTC 时段、Qwen 三档边界和缺价。ZCode 两种计数加历史记录，总价 $0.0002365，缓存费 $0.0000465。
- **A2 完整双源复核**。03:46 UTC 用 `rtk make prices` 取全量公开输入，OpenRouter 489 条，models.dev v1 共 330 个提供商、10,776 条记录。四份输入 SHA-256 前 12 位依次为 OpenAI `6afeb283f6b6`、Anthropic `04f664dbf11c`、OpenRouter `cea21def819b`、models.dev `3cfd19c4b4a2`。按来源过滤、规范化和别名展开后分别为 347 和 164 个键，合并 406 个，`r-6d3db332fc38`。无整版拒绝或人工豁免。原厂 Kimi K3.1 Pro 输入 2，Alibaba 同名 1.837 未覆盖原厂。此前用节选样本发现的 GPT-5.6 Sol 中转加价与 GPT-4o 日期型号误拒，均在完整表复核通过。
- **A2 重算**。[公开表测试](../Tests/OfficialPricingTests.swift)也用同一输入刷新同版价目并执行下方 12 笔历史重算。增强后首次下载 models.dev 遇 curl 35，用保留的完整输入跑原生全套通过，03:48 UTC 重跑 `rtk make prices` 两项通过、零跳过。原始输入及日志仅保留在本机 `.build/upstream/native/`。
- **A2 线上增量**。04:08 UTC 再跑 `rtk make prices` 两项通过，合并 407 个键，`r-b8ff33e0dd3b`。04:09 UTC 留存第二组完整输入，再跑 Xcode 159 项零跳过，复现相同修订。OpenAI 和 Anthropic 文档摘要未变。OpenRouter（`f87563d96ee9`）新增 `tencent/hy4.1-flash`，无删除，规范化后 348 个键。另有 HY4 Flash、Nemotron 3 Ultra、DeepSeek V4 Pro 和 Pro Latest 四条基价变化。DeepSeek 的 UTC 时段覆盖项未变，跨 04:00 仍命中正确档位。models.dev（`fef51ed7e721`）仅 abacus 变化，不在原厂清单，仍取 164 个键。两份合并表分别通过，不把下载时间作为腾讯或 NVIDIA 历史调价日。
- **A3 数据链路**。[12 笔合成记录](../Tests/UsageRegressionTests.swift)覆盖首次扫描、真实文件追加、重启、冷建、旧版错误金额重算、只读 SQL 逐列比较、归日和 CSV。总额 $10.372，缓存费 $2.732，加价 $0.216，缺价 1 笔，实报、客户端估算和免费各 1 笔。UTC 与 Asia/Taipei 均通过。旧报表保留同版价目，不匹配则隐藏单价。原有账户合并请求、保存失败、取消、有无旧缓存的提交回滚及新增的恢复写盘失败重试通过。
- **A3 同步流程**。复用本地 AppModel 合成驱动和 [LockedAccounts](../Tests/ConnectionTests.swift)，隔离主目录、偏好与报价。下载和实际 SQLite 提交后分别模拟暂停、恢复，手动模式未满 6 小时发布、快速解锁、取消后仅重试一次、缓存恢复失败后先本地重试、弹层刷新不下载全部通过。补测慢查询，定时与手动请求合并，等待中重按只产出一次成功信号，失败或暂停不发。驱动使用注入后的 AppModel 副本，交互预览不运行真实同步或查询。

| A3 原生验收 · 2026-12-24，macOS 27.2 arm64 | 结果 |
| --- | --- |
| `rtk git diff --check`、`rtk make lint`、`rtk cargo fmt --manifest-path Tokens/Cargo.toml --check` | 通过。应用与无宿主测试内的 arm64 助手摘要一致，签名验证通过 |
| `rtk make test` | 含 B1 新用例，Xcode 默认 154 通过、5 跳过。开启 `TEST_RUNNER_NEKO_TEST_KEYCHAIN=1` 为 157 通过、2 跳过。另用 UTC 加完整公开输入 156 通过、3 跳过。Asia/Taipei 启用临时钥匙串，先后用两组公开输入各 159 通过、零跳过。按 xcresult 顶层计数，不累计重复运行。此前 SwiftPM 下的钥匙串和文件监听失败在原生目标均未复现 |
| `rtk make previews`、`rtk make motion`、`NEKO_MEASURE=quick rtk make measure` | 107 张 PNG，抽查深色窄窗、浅色费用、全部缺价、部分缺价和明确免费。首次新版录制进入弹层时退出 66，单独重跑成功。标准和减少动态效果各 4 段，ffprobe 确认 8 段均有视频帧，artwork 仅为视图回放。5 种采样状态匹配，未触发扫描或查询。进程内模拟锁屏、睡眠、唤醒、切换用户、解锁后重置基线 |
| `NEKO_PREVIEWS=interactive` | 修正前后，开发版实际辅助功能树均核对 GPT-6.3 Astra 的 272,000 两档和 Claude Opus 5.5 短写 5、1h 写 8，修订均为 `2026-12-24.2`。混合模型不列单价。Esc 关闭、⌘2 / ⌘1 切页及刷新标签、⇧⌘E 系统保存通过。初次 CSV 五行同版共 581 次、36,269,982 Token、$40.22040060，缓存费 $12.82436460，与汇总一致 |
| `rtk make check DIST=dist/check-core-20261224-120835` | 通过，含 15 项分发测试。DMG、ZIP、清单 SHA-256 均匹配，ZIP 摘要前缀 `1654e9d28259`。包内助手有 x86_64、arm64 两种架构，主许可与依赖许可齐全。只用临时测试密钥，未发布 |

**缺价显示**。从 `missing-price.png` 发现两笔均无报价却显示 $0.00，CSV 正确留空。按维护者确认的口径先将菜单栏预期改为「今 —」，旧实现退出 68。修正[共用格式](../App/UI/Theme.swift)、费用明细、趋势和按周统计后重新跑完预览。全部缺价显示「—」，免费和当天无请求仍为 $0.00，部分缺价只合计已知费用并列出缺价条数。计价与索引版本不变。

**新版交互复测**。首次重连遇到 ScreenCaptureKit -3811，重启合成开发版后从趋势图下钻复测。11 月 26 日 Cursor 的 35 次显示「—」，辅助功能标签为「暂无报价」，明细列出缺少报价 35 条。混合汇总显示「已知费用 $27.71」，无误导性均价。通过系统保存的 CSV 八行同版，588 次共 36,638,862 Token，已知费用 $27.71289300，缓存费 $9.02451900，Cursor 金额空、缺价数 35。11 月 30 日 OpenCode 的 49 次在明细均为明确免费，金额 $0.00。返回今天后再查 GPT 和 Claude 的单价与时长，结果一致。

**合入建议**。原生检查已解除上轮环境阻塞。建议在最新 main 上复核差异后提交后续 PR，保留现有生产解析和计价路径。未对真实会话操作锁屏、休眠、切换用户，未在系统保存面板打开期间切价，未实测慢查询联动工具栏勾号与黑猫的整段动画。无真实客户端或账户查询。未测物理 Intel、最低系统与线上更新。

### 升级证据

- **C1**。2026-12-24，旧实现运行 `cacheDurationsAndProviderEvidenceSurviveRepricing` 失败，Responses 原始明细的 4,000 读、3,000 短写、4,000 长写均当普通输入，少计 $0.0236。修正后该笔 $0.1236，缓存费 $0.1116，长档对照 $4.42。独立 v5 索引、解析版本 7，首次从原始来源重建，v4 文件和原导入不动。每个事件保存计价事实，同版匹配规则去重。覆盖 5m / 1h、30m / 12h、未知或冲突时长、渠道缺失、旧导入、重启和重算。[回归位置](../Tests/UsageRegressionTests.swift)。原生默认 161 项含 5 项选跑，`rtk make lint` 与 `rtk make prices` 通过，合并 407 条。未声称 Codex 扁平日志有 12h 明细。

- **C2**。固定 [models.dev 911b3e8](https://github.com/anomalyco/models.dev/tree/911b3e8a9c1d636476e63f36a7e88446e9aaf02c) 的 25 个原厂或已核实渠道型号。导入文本输入、输出、缓存、上下文门槛和三款 Flash 的日期倍率。只覆盖完整、递增的上下文覆盖项，先取命中档，再应用适用倍率。拒绝未知条件、冲突、缺项和乱序档。工具、存储、非文本和套餐不参与。含中国节假日条件的 DeepSeek 未替换。MIT 声明已随应用保留。[生成脚本](../scripts/pricing.py)与[离线测试](../scripts/test_pricing.py)检查顺序、采集时间与有效语义变更。生成修订 `v2-9bcd34a3c34f`。动态表仍为格式 4，沿用其存储字段，12h 价只来自匹配相同档位和共同报价的内置快照。
- **C3**。切换前运行 `offlineStandardRatesCoverEveryReviewedTier`，旧价与生成价在已覆盖的静态型号上相同，Qwen3 Coder Flash 的 7 个边界读数与 $0.48 费用断言失败。补入三档后全部通过。旧合成配置曾因缺 Qwen 缓存字段被拒绝，补齐正例并保留缺项反例。复现两个来源普通读价相同但短写或小时价冲突时仍会借用上下文档，现须所有共同字段一致。遇到旧版已能解释的估算重算后缺价时，拒绝本次激活。实测 GPT 12h 冲突原会替换文件，修正后旧缓存原字节保留。A → 拒绝 B → C → 回退 A → 再升 C 的 SQL、缓存和 CSV 一致。跨版、混合型号或只有部分可解释时不显示统一单价。详见[重算测试](../Tests/UsageRegressionTests.swift)和[价目测试](../Tests/PricingCatalogTests.swift)。
- **C3 复测**。同机重跑 B1，三方 20 个标准样本和 8 份日志除 Neko 修订列外一致，B1 记录的上游差异保留。全部操作使用合成输入。离线重放没有应用价目请求或下载。运行时同步仍只有原来的两份公开表，未新增端点。实测负载与网络范围见[本机对照](LOCAL_USAGE.md#计价升级对照)。

- **D1、D2**。独立报告脚本已在本机联网跑通，详见[日常维护](#第四阶段-持续维护)。两个候选补丁版均无足够收益，保留 tokens-core 27.5.4。已核对打包助手、依赖锁和随包许可。定时工作流的远端执行不在本轮验证范围内。

| 最终候选 · 2026-12-24，Apple Silicon | 实测结果 |
| --- | --- |
| `rtk make test`、`rtk make prices` | 默认 157 通过、5 跳过。公开价目另跑 2 项通过，合并 407 条，`r-b8ff33e0dd3b`。使用 A2 两批留存输入，UTC 159 通过、3 跳过，Asia/Taipei 开启临时钥匙串后 162 通过、零跳过。重复用例不累加 |
| `rtk make previews`、`rtk make motion` | 107 张图、8 段有效视频。复用 A3 的合成 AppModel 驱动重跑 7 项时序检查均通过。真实系统暂停和慢查询动画仍受 A3 所列边界限制 |
| 开发版 `NEKO_PREVIEWS=interactive` | 辅助功能树核对 Claude 的 336,294 个时长未知写入、GPT 两档、Cursor 缺价 35 条和混合汇总。系统保存 11 月 26 日合成 CSV，8 行共 588 次，$27.71289300。与 A3 文件逐列比较，仅修订变为 `2026-12-24.3+v2-9bcd34a3c34f`。12h 通过计价、SQLite 和公开表测试，未用真实个人日志验证 |
| `rtk make check DIST=dist/check-core-20261224-124210` | Swift 格式、7 项 Python 检查、默认原生测试、双架构构建及 15 项分发测试通过。通用助手、models.dev 和 tokens-core 许可、包签名与 SHA-256 已核对，ZIP 摘要前缀 `ca4481db8b7c`。Rust 格式与 `git diff --check` 通过。包仅供本机验证 |

### 交接基线

2026-12-24，核对 [PR #12](https://github.com/JS-banana/Neko/pull/12) 的头提交 `2d0ecfe` 与合入提交 `533fd29`，文件树一致。从后者创建 `feat/pricing-evidence`，将 A1 至 D2 的 50 个文件提交为 `8e5a414`。B2 至 D2 的原始验证记录在本机 `.build/upstream/next/`。

**PR #13 分档复核**。在完整公开表副本中只删除 models.dev 的 GPT-5.4 长档 `input`，保留 OpenRouter 全表。旧解析器仍合并出 407 条，超过 272,000 时误用基础输入价，30 万普通输入从 $1.50 降为 $0.75。修正后同一输入在合并前抛出 `Rejection.rules`。[回归测试](../Tests/PricingCatalogTests.swift)覆盖两个来源的上下文档和 OpenRouter 分时时段，7 组缺失或无效报价分别验证首次加载和替换已有价目。修复前 13 个断言失败，修复后 21 项价目测试通过。仅收紧下载校验，完整价目计价逻辑、缓存格式 4 和解析版本 7 不变。

**修复后复测**。`rtk make check DIST=dist/pr-pricing-20261224-135518` 通过，含 7 项离线检查、158 项原生测试通过（5 项选跑）和 15 项分发测试。核对通用包与清单的 SHA-256，ZIP 摘要前缀 `252a9eb0a76e`。使用留存的完整公开表与临时钥匙串，原生 163 项通过、零跳过。另跑 `rtk make prices` 两项通过，合并 407 条，修订仍为 `r-b8ff33e0dd3b`。

以下是提交前的阶段记录。

2026-12-24 04:13 UTC，单工作树 `feat/ui-polish`，HEAD 与本地跟踪引用均为 `2d0ecfe`，原 22 个跟踪文件差异均保留。共 27 个跟踪文件有改动，未跟踪项为本文、[对账测试](../Tests/UpstreamTests.swift)、[离线脚本](../scripts/compare_usage.sh)与 `Tokens/examples/` 下的示例和两份固定输入。A3 比较基线 `git diff HEAD -- App Core` 的 SHA-256 前缀为 `5d654489ad18`。A2 本轮增强 [OfficialPricingTests](../Tests/OfficialPricingTests.swift) 和 [UsageRegressionTests](../Tests/UsageRegressionTests.swift)，B1 继续使用 [Rust 示例](../Tokens/examples/pricing_probe.rs)。无暂存、提交或推送。后续 PR 本地草稿为 `.build/reports/Neko-PR12-followup.md`。本轮公开输入、xcresult 摘要、原生命令与应用流程日志、缺价对照图（`ui/`）在 `.build/upstream/native/`，此前离线对照留在上级目录。均不随包分发。

2026-12-24 02:53:55 UTC，GitHub 显示 [PR #12](https://github.com/JS-banana/Neko/pull/12) 已合入 main（`533fd29`），头提交仍为 `2d0ecfe`。本地工作区改动不在该 PR 内。以下为原交接时的记录。

2026-12-24 核对。仅一个工作树，分支 `feat/ui-polish`。本地 HEAD、远端分支和开放中的 PR 均为 [2d0ecfe](https://github.com/JS-banana/Neko/commit/2d0ecfe750df7646a94d98e3447f96739f07bacb)，目标 `main`。当时没有运行中的 Neko、构建或测试任务。未推送下列工作区改动，未合并、未部署。

| 基线 | 已有内容与证据 |
| --- | --- |
| 远端提交 | 内置价目 `2026-12-23.2`，价目缓存格式 2。PR 正文还保留更早的 `2026-12-23.1` 和 132 项测试，不作为验收依据 |
| 文档交接前的未提交实现 | 内置价目 `2026-12-24.1`，价目缓存格式 3，日志解析版本 6。6 个实现文件、4 个测试文件和 5 个说明文件。已调整重算与缓存回滚、暂停后发布、分档写价、离线型号匹配、账户请求复用和弹层刷新范围 |
| 已有验证 | 工作区完整测试 144 项通过、零跳过。默认 139 项通过、5 项跳过。公开价目 2 项包含在 144 项内。此前 `make check` 含 15 项分发测试通过，另有 105 张预览和 8 段动效。它们未覆盖下方新发现的缺口 |
| 尚未验证 | 真实锁屏、休眠与切换用户，保存面板打开期间切价，真实慢查询到工具栏与黑猫的完整反馈。上次辅助功能通道未连接成功。两个 Rust 核心还没做同输入美元对账 |

快速识别本地修复可查 [UsageIndex.reprice](../Core/Index/UsageIndex.swift)、[AppModel.syncPricingCatalog](../App/NekoApp.swift)、[Accounts.query](../Core/Limits/Accounts.swift)，以及测试 `repricingKeepsCatalogAndIndexTogetherOnSaveAndCommitFailures` 和 `manualRefreshJoinsAScheduledQueryQueuedOnTheSameTurn`。本机 `.build/reports/` 中的旧验收报告和 PR 草稿仅供参考，换工作树后按本文即可接手。

## 决策边界

- **估算口径**。目前展示标准 API 等价费用，保留日志实报、客户端估算和明确免费。无价保留请求及用量，金额未知。仅有会话累计时不推算单次档位。缺价、明确为零、由规则推导的价格分别处理。
- **渠道与身份**。原始型号、归属厂商、日志明确给出的计费渠道可能不同。默认沿用原厂标准价口径。没有可靠渠道证据时不猜账号、地区或套餐。若要把主金额切换为渠道实付估算，先列出受影响的历史金额、UI 与 CSV 变化，再由维护者决定。
- **复用与隐私**。优先使用有明确输入输出、可锁定版本且能离线工作的上游能力。保留 Neko 的本机索引、授权边界和恢复逻辑。公开价目下载不携带本机使用过的型号、用量、会话或凭据。文件变化不触发价目下载。对账不使用真实主目录或客户端凭据。
- **范围**。先保证已有来源的正确性。暂不新增客户端、云同步、账号体系或界面重构。引入新的运行时依赖、改变核心职责或扩大联网范围前，用 B2 的证据说明收益、代价和最小替代方案。外部操作按仓库授权规则执行。

## 第一阶段 PR #12 收尾

### A1 阻止残缺报价覆盖

先在 [PricingCatalogTests.swift](../Tests/PricingCatalogTests.swift) 的 `incompleteResponsesAndLegacySingleTierCacheAreNotActivated` 旁新增「成功、非空、内容不完整」用例。现有测试只证明空表、坏数据和旧格式被拒绝。先用 `rtk make test` 确认新断言能捕获退化，再改启用逻辑。

用固定合成数据建立表 A。GPT-5.4 的基础输入、输出、缓存读单价为 2.50、15、0.25，严格超过 272,000 时为 5、22.50、0.50。Qwen 复用 `allContextTiersUseStrictRequestBoundariesAndChangeRevision` 的三档样本。两次请求都发生于 2026-12-14 12:00 UTC，各有 300,000 普通输入，其余计数为零，无日志金额。

构造残缺表 B。让 OpenRouter 返回以下 JSON。

```json
{"data":[{"id":"openai/gpt-5.4","pricing":{"prompt":"0.0000025","completion":"0.000015","input_cache_read":"0.00000025"}}]}
```

让 models.dev 返回以下 JSON。

```json
{"openai":{"models":{"gpt-5.4":{"cost":{"input":2.5,"output":15,"cache_read":0.25}}}}}
```

| 请求 | 表 A 的独立期望 | 当前解析 B 后直接报价 | 拒绝 B 后应保留 |
| --- | --- | --- | --- |
| `gpt-5.4` | 0.3 × 5 = $1.50 | $0.75 | $1.50 |
| `qwen3-coder-flash` | 0.3 × 1.60 = $0.48 | 缺价 | $0.48 |
| 合计 | $1.98，2 次，0 缺价 | 已知金额合计 $0.75，1 缺价 | $1.98，2 次，0 缺价 |

2026-12-24 实测 [PricingCatalog.parse](../Core/PricingCatalog.swift) 接受 B 并产出 1 条报价。[RateCard.quote](../Core/RateCard.swift) 对完整公开表和合成 B 分别返回上表的金额。这是修复前的基线。[UsageStore.reprice](../Core/Index/UsageStore.swift) 的 A → B → C 落盘结果见[本轮证据](#本轮证据)。独立依据见 [OpenAI 标准价格](https://developers.openai.com/api/docs/pricing/) 和 [Qwen 分档样本](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/providers/alibaba/models/qwen3-coder-flash.toml#L49-L81)。

**实施顺序**

1. 在现有解析、合并和启用路径之间增加候选价目检查。检查发生在 [syncPricingCatalog](../App/NekoApp.swift) 写缓存或调用 [UsageIndex.reprice](../Core/Index/UsageIndex.swift) 之前。同版本只刷新时间的路径也要经过检查。缓存加载核对内容、格式和修订的一致性。
2. 先验证每个来源，再比较合并后实际可用的价格。以上次可信表和内置可验证规则为参照，检查有价变缺价、档位消失、分时变平价、缓存时长丢失、同名渠道冲突。再做两组对照，分别只移除 GPT 长档、只移除 Qwen。即使总条数不变也要能发现规则丢失。首次启动时同样防止残缺远程报价遮蔽更完整的内置规则。
3. 第一阶段保留双源整版启用策略。无法解释的能力退化拒绝本次更新，保留上次可信版本并说明原因。无兼容缓存时沿用内置表。为正常调价、模型下线和已核实的规则替换分别设计正例，避免永久冻结更新。下线不能抹掉历史记录所需的报价。
4. 在 [UsageRegressionTests.swift](../Tests/UsageRegressionTests.swift) 用合成日志和临时 SQLite 验证 A → 拒绝 B → 接受完整 C。直接只读查询 `revisions` 和 `events`，避免在取证前用另一张表初始化 `UsageStore` 而触发重算。C 只将 A 中 Qwen 最高档输入价从 1.60 改为 2.00，作为合成调价正例。另测相同内容仅更新同步时间。

**拒绝 B 后**，JSON 内容与 `fetchedAt`、数据库金额和版本、内存价目、日汇总、当前报表与 CSV 仍属于 A。**接受 C 后**，GPT 仍为 $1.50，Qwen 变为 $0.60，合计 $2.10，只有受影响的估算和相关拆分可以变化。追加日志等下次正常扫描。复用已有回滚测试，补齐缺少的断网、单源失败、写盘失败与取消路径。

### A2 修正已确认的报价差异

按下表顺序为每类差异先补独立预期。单价均为美元／百万 Token。比较内置表、下载合并表和重算后的金额，不能仅用内置表给动态表生成预期。

| 场景 | 处理与验收 |
| --- | --- |
| Google 日期优惠 | [Google 标准价](https://ai.google.dev/gemini-api/docs/pricing#gemini-3.6-flash)和 [3.6 数据](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/providers/google/models/gemini-3.6-flash.toml#L48-L72)均有优惠。3.6 Flash 在现有合并表中提前按 1.50 计价。分别核对 3.6、3.7、3.8 的 2026-12-31 23:59:59 与 2027-01-01 00:00:00 UTC，100 万普通输入应为 $0.75 和 $1.50，另查输出和缓存读。覆盖前后缀、离线、跨本地日、CSV |
| 路由和历史别名 | `gemini-2.5-pro`、`gemini-3.5-flash`、`gemini-flash-latest` 也出现日期差异。逐个核对[迁移时间](https://aistudio.google.com/docs/deprecations)和实际服务型号。例如 2.5 Pro 自 2026-12-01 转向 3.8 Flash，不能把当前路由套到迁移前。证据不足时保留不确定性，禁止按名称批量补价 |
| Kimi 缓存时长 | `kimi-k3`、`kimi-k3.1-pro`、`kimi-k3.1-pro-highspeed` 的合并表 1h 写价实测为 3、2、4。核对 [Kimi 计价说明](https://platform.kimi.ai/docs/pricing/chat)和 [Moonshot 报价](https://models.dev/experimental/v2.0/providers/moonshotai.json)，同档 5m / 1h 分别应为 3 / 6、2 / 4、4 / 8。K3.1 Pro 写入 100 万，其中 25 万为 1h，写入费应为 0.75 × 2 + 0.25 × 4 = $2.50。另测纯短时、纯 1h 和未知时长。未知时长沿用现行短时估算并说明。费率表差异已确认，真实日志受影响范围未确认 |
| 写价缺失与零价 | 复核 `writeRate`、`cacheRead`、`RateCard.init` 和跨源补价。分别测试字段缺失、上游用零占位、明确免费、显式正价。仅在规则有依据时按本档输入价推算。保留 GPT-5.4/5.5 长上下文和 DeepSeek 峰谷双向测试，不能把另一档的价格补进来。无缓存读报价的 GPT Pro 沿用[现行口径](SOURCES.md#费用估算) |
| 提供商与地区 | 同一 Kimi K3.1 Pro 在 [Alibaba Global](https://www.alibabacloud.com/help/en/model-studio/model-pricing) 和 Moonshot 的样本输入价分别为 1.837、2。用明确渠道、只有前缀、无渠道三组样本检查 `normalizeKey`、合并顺序和匹配依据。当前标准价口径下，第三方价格不得覆盖原厂价，也不能将原厂估算标作渠道实付 |
| 分时与多档 | 按 [DeepSeek 官方时段](https://api-docs.deepseek.com/quick_start/pricing/)复核工作日 UTC 01、04、06、10 点前后和周末。现有实现未校正中国法定节假日，保留明确提示，单列日历依赖。Qwen 在 32,000、128,000、256,000 及各自加 1 选档。始终按单次含缓存输入计算 |

在 [OfficialPricingTests.swift](../Tests/OfficialPricingTests.swift) 中分清官方报价、第三方数据和本地估算约定。对暂时需要的本地例外记录依据、适用渠道、有效期、测试与撤除条件。已有功能范围内的确定性错价须修复。新渠道结算、节假日日历、12h 写入等缺少事实或需要扩大范围的事项记入 B2/C1，不得标成已支持。

### A3 验收现有分支

- 用同一批合成记录比较首次扫描、增量刷新、重启、冷建索引和仅重算。核对请求身份、五类 Token、模型、日期、总价、缓存费、加价、缺价数、价格版本。实报、客户端估算和明确免费金额保持原值。复用[历史重算测试](../Tests/UsageRegressionTests.swift)与[导出测试](../Tests/ReportTests.swift)。
- 复测提交前取消、缓存替换后提交失败、有无旧缓存、提交后暂停、快速解锁、恢复写盘失败后重试。手动模式且缓存未满 6 小时也能对齐。验证旧报表导出仍用旧版本，费用明细不混用不同版本。若修复涉及界面，按[界面验证范围](ARCHITECTURE.md#构建与复核)取证。
- 保留[账户回归](../Tests/ConnectionTests.swift)。合并在途和同轮入队请求，成功反馈只发一次，失败或取消不发，单次查询不授权后台。弹层刷新不应触发价目同步。交互预览跳过真实刷新和同步，不能替代这两条路径的验收。
- 跑[验证清单](#验证与回退)，在同一候选版本记录结果、未验证项和阻塞项。已知可复现错价、历史退化或未解释的落盘不一致仍存在时不建议合入。更新 PR 草稿，实际推送、改远端正文和合入按授权执行。

## 第二阶段 三方对账

### B1 分开比较解析与计价

[原有三批对账](LOCAL_USAGE.md#后续来源接入条件)覆盖了 12 个客户端的合成输入。首次对比两个 Rust 核心时未传价格服务。先保留这组证据，再补以下对照。

1. **固定输入。** 复用现有测试的最小合成记录。每例写明原始型号、渠道证据、UTC 时间、本地时区、五项计数、已知缓存时长、是否汇总、金额及来源。保留足以离线重放的公开报价字段、采集时间、上游版本或内容摘要、独立预期和计算式。动态接口只用于发现变化。
2. **解析对账。** 同一合成文件交给 Neko 和候选单文件入口。逐条比较去重、请求边界、时间、模型、分项计数和金额来源。至少重放 Codex 独立响应与累计快照、Claude 跨日流式修订、agy 步骤表、Gemini 汇总、Cursor 重复导入。保留一份已拆分请求的对照组。
3. **计价对账。** 绕过日志解析，给 Neko、tokens-core、tokscale-core 同一组标准化请求和同一份可表达的报价。用各自的本地构造入口，禁用联网、用户配置和真实缓存。分别比较所选型号、提供商、档位、报价来源、覆盖字段和金额。某个核心无法表达时间或多档规则时记为「不支持」，不能先由 Neko 选出正确价格再声称对方选档通过。
4. **端到端复核。** 将同一请求从合成日志送至 SQLite、[Report](../Core/Report.swift) 和 CSV。用 [GPT 单次与拆分样本](../Tests/UsageRegressionTests.swift)验证单次 $0.452、均分两次 $0.236。再加入实报、免费、缺价和汇总记录，检查重算前后差异。金额按未格式化值比较，沿用现有精度，导出另核对舍入和空值。

输出一行一例，至少包含「样本 ID、输入和价格版本、独立预期、三方结果、差异原因、决定、回归位置」。原因分为解析差异、价格数据差异、匹配错误、计费口径差异、能力缺失或待核实。Tokens 源自 Tokscale，二者一致也不能代替供应商证据。保留会改变结论的最小样本和失败用例，完整运行日志放在本地。

验收时应能用固定输入离线重放，把差异定位到具体步骤。金额或计数有未解释差异的能力继续沿用已验证路径。线上报价有变化时先核实生效范围，再更新预期。

#### B1 离线复测

**结论**。2026-12-24，Apple Silicon，Rust 1.100.1。同一批 20 个标准计价样本和 8 份合成日志分别跑 Neko、[tokens-core 27.5.4](https://github.com/missuo/tokens/tree/3f1f8db1874a9e63355358a831f8b8335e055ec1/cli/tokens-core) 与 [tokscale-core 4.27.1](https://github.com/junhoyeo/tokscale/tree/859b7af80110213ad1434298e35fe6da0b8c2059/crates/tokscale-core)。Neko 与独立预期一致。两套 Rust 核心都不能直接接管计价。Tokscale 对 Kimi 别名、独立 1h 价和 Haiku 100k 档有可复用的行为，留到 B2 评估。生产依赖、助手、缓存格式及解析版本未变。

**复测**。准备好项目原有 Xcode 与 Cargo 依赖，以及下列公开归档和它的锁定依赖。归档只需下载一次。若本机未缓存 Tokscale 依赖，先在解压的源码目录运行 `rtk cargo build --locked -p tokscale-core`。日常 `make test` 只使用仓库内固定输入，无需下载 Tokscale。

```sh
mkdir -p .build/upstream/native
archive=.build/upstream/native/tokscale.tar.gz
curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 100 \
  https://codeload.github.com/junhoyeo/tokscale/tar.gz/859b7af80110213ad1434298e35fe6da0b8c2059 -o "$archive"
# 依赖就绪后，离线重放只需下面一行
rtk proxy bash scripts/compare_usage.sh .build/upstream/native/tokscale.tar.gz
```

[脚本](../scripts/compare_usage.sh)校验归档 SHA-256，复用 Xcode 测试临时生成的合成文件，独立编译[同一个示例](../Tokens/examples/pricing_probe.rs)。两个 Rust 进程用空环境加必要路径、临时 HOME 和 Asia/Taipei，在 macOS 沙盒内禁止网络和真实主目录读写。只用单文件解析入口及内存价目，无用户配置、价格缓存或 CLI 扫描。结果在命令打印的新目录，`*.prices.csv` 是标准请求，`*.neko.csv` 是 Neko 只读 SQL 结果，`*.sessions.csv` 是单文件输出，`*.fields` 列出不可表达字段、空文件结果和 Cursor 原始行数。命令成功只说明重放完成，差异按下表判断。首次修正链接参数后重跑 Rust 步骤，再从头执行脚本，12 份 CSV 和 2 份字段清单逐字节一致。另有 Neko 标准计价 CSV。本次结果另存本机 `.build/upstream/native/results/`。

**固定输入和计价**。下表每行对应[标准请求](../Tokens/examples/requests.json)的同名 ID，SHA-256 前缀 `811d65ee0681`。五项依次为普通输入、普通输出、缓存读、缓存写、推理。`hour` 是写入总量的子集。默认 UTC 2026-12-14 12:00、单次、无实报、非汇总，不给未声明的渠道和时长补证据。Neko 沿用原厂标准估算，不消费独立的计费渠道提示。

[固定报价](../Tokens/examples/quotes.json)的 SHA-256 前缀为 `31df22959389`，Neko 修订 `2026-12-24.2+r-df34276a6726`。取自 03:46 UTC 的 models.dev v1 文本字段，按 [OpenAI](https://developers.openai.com/api/docs/pricing/)、[Anthropic](https://platform.claude.com/docs/en/about-claude/pricing)、[Kimi](https://platform.kimi.ai/docs/pricing/chat) 及[本地估算依据](SOURCES.md#费用估算)核对，补入已核实的 Claude 和 Kimi 1h 写入价。Neko 通过 [fixedRequestPricesMatchSupplierExamples](../Tests/UpstreamTests.swift) 解析同表并逐项断言，误差小于 1e-12 美元。Rust 将每百万单价除以 1,000,000，只投影到能表达的字段，分别通过 Models.dev 与 LiteLLM 两个构造入口，未预选档位。以下为美元，双值按此顺序，单值表示两个入口一致。† 表示覆盖检查为假，原始数值不能认作有效报价。普通命中与输入同名，例外见表。提供商提示见输入文件，Rust 未返回匹配提供商时留空。

| ID | 独立计算 | Neko | tokens-core | tokscale-core | 差异原因与决定 |
| --- | --- | --- | --- | --- | --- |
| single | Astra 6.3 长档 0.01×16 + 0.001×60 + 0.29×0.8 | 0.452 | 0.2432 | 0.2432 | 计费口径差异。两者只对超出 272k 的读取量提价，保留整次选档 |
| split | 两次短档各 0.005×8 + 0.0005×40 + 0.145×0.4 | 0.236 | 0.236 | 0.236 | 一致，保留拆分对照 |
| unhinted | single 去除 openai 提示 | 0.452 | 0.2432 | 0.2432 | 计费口径差异，排除提示影响 |
| previous | 同量同价只换 Astra 6.2 | 0.452 | 0.2432 | 0.2432 / 0.452 | 型号清单和来源共同限制整次选档，保留本地 |
| control | GPT-5.4，0.3×5 | 1.50 | 0.82 / 1.50 | 0.82 / 1.50 | Models.dev 按 0.272×2.5 + 0.028×5，不能跨来源通用 |
| equal | 272,000 普通输入，0.272×2.5 | 0.68 | 0.68 | 0.68 | 一致，保留等于门槛的对照 |
| above | equal 加 1 个缓存读，0.272×5 + 0.000001×0.5 | 1.3600005 | 0.68000025 / 1.3600005 | 0.68000025 / 1.3600005 | 计费口径差异，必须合计含缓存输入 |
| write | GPT-5.5，(0.2 + 0.1)×10 | 3 | 1† / 2† | 1† / 3 | 写价缺失。Neko 按本档输入价估算，保留该约定 |
| mixed-ttl | K3.1 Pro，0.75×2 + 0.25×4 | 2.50 | 2 + 0.50 | 2.50 | Tokens 另调倍率补差，Tokscale 直接接受 1h 字段，后者待评估 |
| short | K3，1×3 | 3 | 3 | 3 | 一致，默认短时 |
| hour | K3.1 Pro Highspeed，1×8 | 8 | 4 + 4 | 8 | Tokens 仍需补差，不能表达独立小时价 |
| alias | k3.1-pro，1×2 | 2 | 未命中 / 4† | 2 | 匹配错误。Tokens 的 LiteLLM 误选 Highspeed，12 次复现。保留规范别名 |
| channel | alibaba/kimi-k3.1-pro，原厂 1×2 | 2 | 2 | 2 | 只提供原厂价，均命中 kimi-k3.1-pro。双渠道冲突另见 A2，不能推断实付 |
| haiku | Haiku 5.5，(100000×0.5 + 2.5 + 0.05)/百万 | 0.05000255 | 0.01000051 | 0.05000255 | Tokens 缺 100k 字段。Tokscale 整次选档可供复核 |
| promo | Gemini 3.8，跨年前 1 秒 1×0.75 | 0.75 | 不支持，返回 1.5 | 不支持，返回 1.5 | 缺事件时间，保留历史优惠 |
| standard | 同型号跨年零点 1×1.5 | 1.5 | 1.5 | 1.5 | 仅标准价一致，不证明切换能力 |
| peak | DeepSeek V4 Pro，周一 UTC 01:00，1×1.32 | 1.32 | 不支持，返回 0.66 | 不支持，返回 0.66 | 缺分时入口，保留本地 UTC 判断 |
| off | 同型号 UTC 12:00，1×0.66 | 0.66 | 0.66 | 0.66 | 仅平价一致，不证明分时能力 |
| qwen | Qwen3 Coder Flash，0.3×1.6 | 0.48 | 0.2112 | 0.2112 | 缺 32k 档，且按 0.128×0.3 + 0.128×0.8 + 0.044×1.6 累进。保留本地多档 |
| unknown | 无单价，金额未知 | 空 | 0† | 0† | 无匹配，保留缺价，不转成免费 |

关键实现见 [Tokens 整次长档](https://github.com/missuo/tokens/blob/3f1f8db1874a9e63355358a831f8b8335e055ec1/cli/tokens-core/src/pricing/lookup.rs#L2007-L2077)、[Tokens 缓存补差](https://github.com/missuo/tokens/blob/3f1f8db1874a9e63355358a831f8b8335e055ec1/cli/tokens-core/src/pricing/mod.rs#L632-L657)、[Tokscale 型号与门槛](https://github.com/junhoyeo/tokscale/blob/859b7af80110213ad1434298e35fe6da0b8c2059/crates/tokscale-core/src/pricing/lookup.rs#L2572-L2683)。字段覆盖为真也可能算错。USD 计算先用原始浮点值，Rust 明细另保留 12 位小数。

**解析与端到端**。复用[用量回归](../Tests/UsageRegressionTests.swift)、[步骤表](../Tests/UsageTests.swift)与[客户端测试](../Tests/AgentSourceTests.swift)中实际送入 Swift 的文件。下表沿用同一报价版本，Neko 首扫为内置修订，GPT 与 Gemini 再用固定报价重算。Rust 的单文件原始金额来源除 Cursor 实报外均为 Unknown，另用两个内存服务对解析结果估算，两入口在下列样本一致。明确汇总和实报均不强行套价。时间为 UTC，Rust 导出毫秒，Neko 为秒。

| 样本 ID 与回归位置 | 独立预期 | Neko | tokens-core | tokscale-core | 差异原因与决定 |
| --- | --- | --- | --- | --- | --- |
| standalone · codexPrices… | 12-01 12:00:01 的 single | 1 笔 0.452 | 0 条 | 0 条 | 文件止于独立响应，两个解析器均漏记，保留 Swift |
| sparse · codexPrices… | 同一响应再跟缺明细的快照，仍为 single | 1 笔 0.452 | 1 条 2.664 | 1 条 2.664 | 解析丢失 290k 读、100 推理，时间提前 1 秒。变成 300k 输入和 1k 输出，再按分段计价。保留响应优先 |
| halves · codexPrices… | 12:00:03 和 :04 各 0.118 | 2 笔 0.236 | 1 条 0.118 | 1 条 0.118 | 仅保留首个快照，漏掉末尾独立响应。与 split 隔离比较 |
| cumulative · codexCacheAliases… | GPT-5.2，60 普通输入、20 输出、140 读，共 0.0004095 | 3 笔，同预期 | 2 条，同额 | 2 条，同额 | 前两次合为 50 / 15 / 100，归入上下文时间，第三次时间也提前 1 秒。保留请求边界 |
| streaming · streamingReply… | Opus 5.5，10-02 10:00 的 2 输入、7 输出 | 10-02，0.000148 | 10-01，同额 | 10-01，同额 | 用量一致，修订仍归首日，保留最终日 |
| steps · agyCheckpoints… | 2027-01-15 08:00，A 去重，B 独立，C 未知，共 33 Token | 3 笔，已知 0.00034，缺价 1 | 1 条 7 Token，0.000135 | 1 条 7 Token，0.000135 | 单库入口只返回主表 A，保留步骤表和模型映射 |
| session-stats · geminiCLIDiscovers… | 05-01 01:01，7 输入、20 输出、5 读，汇总不估价 | 32，金额空 | 32，无汇总标识 | 32，汇总为真 | 保留现有助手对 stats 的识别。Tokscale 的汇总标识可评估 |
| cursor · cursorUsesTheLargest… | 12-11 03:00，同 ID 取最大快照，等量取较高费用，两个 ID 合计 104 Token，0.20 + 0.12 | 重复导入、反转与重启后均 2 笔 0.32 | 2 条 0.32 | 原始 5 条，去重后 2 条 0.32 | [Tokscale 去重入口](https://github.com/junhoyeo/tokscale/blob/859b7af80110213ad1434298e35fe6da0b8c2059/crates/tokscale-core/src/sessions/cursor.rs#L404-L415)与单文件结果对齐，跨导入身份仍由 Neko 管理 |

GPT 单次与拆分都复核了 SQLite 逐笔金额、重算前后日汇总、同版 Report、CSV 的 0.45200000 和 0.23600000。Gemini 汇总重算后仍留空。A3 的 12 笔回归另核对了实报 0.42、客户端估算 0.25、免费 0、缺价留空及跨年归日。九位小数见 [Gemini 明细](../Tests/AgentSourceTests.swift)。解析差异只针对所列单文件入口，未对两个上游完整 CLI 或持续索引下结论。

### B2 按能力决定复用范围

下表是 2026-12-24 的调查基线。锁定版本和候选版的实际对照见[复用决定](#复用决定)。

| 上游 | 当前依据 | 优先评估与取舍 |
| --- | --- | --- |
| tokens-core | [实际依赖](../Tokens/Cargo.toml)为 27.5.4 `3f1f8db`，对照 [27.5.5 的 22 个提交](https://github.com/missuo/tokens/compare/3f1f8db1874a9e63355358a831f8b8335e055ec1...e8b2c0aeb449d39f9619fabe87fe888d5fef0ab9) | [现有助手](../Tokens/src/main.rs)只用 Gemini 单文件解析。先测[别名](https://github.com/missuo/tokens/blob/e8b2c0aeb449d39f9619fabe87fe888d5fef0ab9/cli/tokens-core/src/pricing/aliases.rs)和[本地计价入口](https://github.com/missuo/tokens/blob/e8b2c0aeb449d39f9619fabe87fe888d5fef0ab9/cli/tokens-core/src/pricing/mod.rs#L68-L104) |
| tokscale-core | 上次解析对比 4.27.1 `859b7af`，对照 [4.27.2 的 2 个提交](https://github.com/junhoyeo/tokscale/compare/859b7af80110213ad1434298e35fe6da0b8c2059...dc0f16eb745a43ad9c5115eea4d976212762d602)，尚未随包引入 | 优先验证[渠道身份](https://github.com/junhoyeo/tokscale/blob/dc0f16eb745a43ad9c5115eea4d976212762d602/docs/provider-pricing.md)、[同价补缺](https://github.com/junhoyeo/tokscale/blob/dc0f16eb745a43ad9c5115eea4d976212762d602/crates/tokscale-core/src/pricing/lookup.rs#L2070-L2189)和[估算依据](https://github.com/junhoyeo/tokscale/blob/dc0f16eb745a43ad9c5115eea4d976212762d602/crates/tokscale-core/src/pricing/mod.rs#L805-L942) |
| models.dev | 运行时使用 [v1](https://models.dev/api.json)。[v2 与分片](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/README.md#experimental-v2)仍属实验性 | 候选主数据源。按[条件结构](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/packages/core/src/schema-v2.ts#L515-L769)核对日期、任意上下文门槛、倍率、时长和渠道。优先验证静态快照 |
| OpenRouter、LiteLLM | 已使用 [OpenRouter 模型列表](https://openrouter.ai/api/v1/models)，[LiteLLM 表](https://github.com/BerriAI/litellm/blob/main/model_prices_and_context_window.json)目前只供参考 | 交叉核实和补齐缺口。先证明独有收益，再决定是否新增运行时来源。避免照搬[逐模型获取端点](https://github.com/junhoyeo/tokscale/blob/dc0f16eb745a43ad9c5115eea4d976212762d602/crates/tokscale-core/src/pricing/openrouter.rs#L505-L550)的网络开销 |
| OpenCode | [离线快照与刷新](https://github.com/anomalyco/opencode/blob/8d3fd1b49fa0bb8104e7e36d9cb8fdb79dac12dc/packages/core/src/models-dev.ts#L1040-L1302) | 借用生成快照、缓存校验和条件请求的做法。Neko 按事件发生时间计历史费用 |

两组提交差异均未涉及各自的 `src/pricing/`。升级时还要看调用方、公共结构和锁文件。代码版本与数据版本分开跟踪。

**公开报价抽查**（2026-12-24 02:33 UTC）。Neko 合并表 `r-65009a0d6c69` 有 409 条。取 v2 的 openai、anthropic、google、deepseek、moonshotai、minimax、zai、alibaba 分片，筛选同时有文本输入与输出价且至少一个为正的 235 条渠道报价。用「提供商/原始型号」、普通输入 1、2026-12-14 12:00 UTC 调用 Neko，194 条返回报价、41 条未命中。样本含非聊天模型，部分缺价符合当前策略，命中也可能用了其他渠道的价格。此记录仅供定位，不能作为准确率或固定阈值。20 条命中的 OpenAI 报价含独立 12h 写价，需先验证日志能否给出时长。

**每项能力分别决定**「直接调用 / 复用数据或测试 / 暂留本地」，记录原因、上游提交、样本、可删除的本地实现、回退方式和复查条件。直接调用前核对许可、离线与凭据隔离、超时和损坏输入、增量一致性、双架构构建、包体积与[同负载性能](LOCAL_USAGE.md#复测命令)。若确需扩展 Rust 助手，评估批量输入、最小返回字段和进程复用，避免逐请求启动。没有通过对账的核心不进入生产计价路径。

#### 复用决定

2026-12-24 04:21 UTC，先按 B1 命令重放，15 份结果与交接一致。再按上表两个候选的完整提交下载源码，分别用各自 Cargo.lock 构建，仅替换同一探针对应的核心和锁定依赖。两个版本对各自的 20 个标准输入、8 个合成文件和不支持字段均输出相同结果。Tokens 的日志 SHA-256 前缀 `133ae8a7e925`，Tokscale 为 `454d321969a1`。两套核心许可均为 MIT。当前分支不新增生产依赖。

| 能力与对照 | 决定和可删内容 | 回退、成本与复查条件 |
| --- | --- | --- |
| Gemini CLI · session-stats | 直接调用现有 27.5.4 的单文件解析，保留本地汇总标志、损坏恢复和私有管道 | 新版未改变 Gemini 解析，不升级。升级时重跑单文件、超时与增量，核对双架构、体积和许可 |
| Codex、Claude、agy、Cursor 和其余来源 | 保留 Swift。standalone、halves、streaming、steps 等仍有漏记或日期差异。Cursor 去重入口只复用测试 | 不删本地身份、导入和跨文件逻辑。修复这些反例后再付出接入和性能验证成本 |
| 别名、提供商、缓存补价 | 复用 Tokscale 的 alias、channel、mixed-ttl 对照，按同档、同计费条件和共同字段一致补缺。保留本地匹配，渠道只作证据 | 不引入第二套 Rust 助手。再有同名冲突、模糊匹配或字段覆盖变化时复跑 |
| 逐请求计价与历史 | 暂留本地，single、above、promo、peak、qwen 未对齐。仅复用 Haiku 和长写测试 | 先证明时间、整次长档、多门槛与独立时长都可表达。回退到 B1 的标准口径 |
| models.dev v2 · 上表固定版本 | 复用已核对的文本报价，生成离线快照后只删对应手写单价。以 API 原厂价为准，历史路由另保留 | 生成物与输入一同复核，失败留旧版。上游改变条件结构或费率时重新验证，运行时不下载 v2 |
| OpenRouter、models.dev v1、LiteLLM、OpenCode | 保留既有两次公开请求，LiteLLM 仅对照，借用 OpenCode 的静态快照做法 | 无新增端点。变化检测在维护流程做，保留双源缓存回滚，待出现独有且可验证的报价再扩源 |

**本轮实施约束**。沿用事件、报表和单版重算入口。新增可验证的缓存时长和已知渠道，保留旧索引、导入和离线快照。只有原始用量确实带分项时才区分时长。核对 [OpenAI 明细](https://developers.openai.com/api/docs/guides/prompt-caching)、[Claude 明细](https://platform.claude.com/docs/en/build-with-claude/prompt-caching)及 [Codex 的扁平字段](https://github.com/openai/codex/blob/rust-v0.177.4/codex-rs/protocol/src/protocol.rs#L2626-L2660)。按增量、重启、仅切价、旧版回退和 12,000 笔负载对照。界面只在费用明细补充适用说明。

## 第三阶段 计价核心升级

目标路径是「原始请求与渠道证据 → 匹配模型和有效价目 → 逐请求计价 → SQLite → 同版本快照 → 界面与 CSV」。沿用现有模块，按 B2 通过验证的能力逐项替换。每次只改变一项可单独回退的行为。

### C1 保留计价所需的事实

- 从 [Generation 与 Snapshot](../Core/Usage.swift)、[日志解析](../Core/Index/LogParser.swift)和 [SQLite 事件列](../Core/Index/UsageStore.swift)反查每个字段的来源。保留原始型号、明确的渠道、事件时间、五项 Token、单次或汇总、时长证据及金额来源。只增加有真实输入和计价用途的字段，旧数据缺失时保持未知。时长细分属于缓存写总量，不能再次累加。
- 先匹配明确的原始键和渠道，再用已验证的规范型号与别名。跨来源补价要求同一计费条件、同一档位、共同报价一致。区分计价渠道和提供模型元数据的网站。冲突无法解释时保留可信旧值或缺价，并能说明原因。
- 对每次估算保留足以复核的依据，包括价格版本、命中的型号与来源、适用档位、推导或缺失字段。相同规则只保存一份。按需要在费用明细展开，不向常驻界面堆叠信息。
- **验收**。同一批事实能用固定价目离线重算。已知 5m / 1h 和 30m / 12h、未知时长、渠道缺失及旧索引各有样本。旧版和新版的导入、重启、回退均不丢数据。只改价格不能触发日志重解析。无法恢复的旧字段不得伪造。

### C2 生成离线快照

[固定输入](../Pricing/models-dev.json)只保留审核过的标准文本字段和日期规则，来源于 [MIT 许可](https://github.com/anomalyco/models.dev/blob/911b3e8a9c1d636476e63f36a7e88446e9aaf02c/LICENSE)下的 models.dev，声明见[随包许可](../App/Resources/ThirdPartyNotices.txt)。[生成表](../Core/StandardRates.swift)已纳入 Core。日常编译无需下载数据，`rtk make test-pricing` 校验输入和生成物。仅重新抽取 TOML 需要 Python 3.11 以上。使用全新的本地输出，先比较再更新。

```sh
out=$(mktemp -d)
rev=911b3e8a9c1d636476e63f36a7e88446e9aaf02c
curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 100   "https://codeload.github.com/anomalyco/models.dev/tar.gz/$rev" -o "$out/source.tgz"
python3 -B scripts/pricing.py --extract "$out/source.tgz" > "$out/models-dev.json"
cmp Pricing/models-dev.json "$out/models-dev.json"
python3 -B scripts/pricing.py > "$out/StandardRates.swift"
cmp Core/StandardRates.swift "$out/StandardRates.swift"
rtk make test-pricing
```

变更时先审阅归档、许可、采集时间、提交和摘要，再在[脚本](../scripts/pricing.py)里更新锁定信息和支持范围。输入抽取和生成均只写标准输出。把审阅过的内容分别替换到上述固定输入和生成表，更新独立预期与本地规则修订，再重跑 B1、公开表和回退。遇到不能表达的条件时保留已验收路径。

1. 将公开数据获取与本地生成分开。记录来源、固定版本或摘要、获取时间、规则版本和适用范围。核对再分发许可。构建使用已验证的固定输入，离线测试和正常编译不依赖实时价目。
2. 对 v2 先做离线适配。按来源统一币种、计量单位和精度。核对嵌套覆盖项与倍率的应用次序，测试日期、UTC 时段、上下文和缓存时长组合。遇到无法判断的条件，不能只取已识别的部分套用折扣。不要把存储费、工具费或订阅额度混成 Token 单价。
3. 把生效区间与下载时间分开。按请求时间选择有证据的历史规则，按 Mac 本地日历归日。模型改名、路由切换、退役各自保留适用区间。没有生效日期时不得以下载日倒推历史。对无法证明的时段说明估算限制。
4. 同一输入重复生成、打乱来源与模型顺序，结果和语义版本应一致。修改任一有效门槛、倍率、时长、匹配规则或生效时间，应能触发相应重算。仅获取时间变化不应触发重算。
5. **验收**。全新离线启动、兼容缓存、旧格式、残缺缓存、双源中断都能得到明确结果。新快照逐项覆盖已验证的内置规则后，再移除对应的手写价格。保留有出处、测试和撤除条件的最小例外。

### C3 并行核对与切换

- 先在测试中给旧、新实现相同请求和版本。沿用 B1 差异表，单独核算有价变缺价、未知变免费和历史总额变化。未解释的差异阻止对应能力切换。分批切换时每批只发布一个一致版本。
- 激活顺序保持「候选校验 → 历史重算及日汇总 → 缓存和数据库成功落盘 → 发布内存快照」。即使未来分来源下载、独立重试，也只激活通过校验的完整结果。条件请求、分片与摘要按实测收益选用，不能从用户日志推断联网需求。
- 审查 [PricingDetails](../App/UI/PricingDetails.swift) 对全局活动价目的读取。[筛选](../Core/UsageSelection.swift)、明细与导出应使用同一份报表对应的规则。混合型号、跨调价日、跨版本或只有部分请求可解释时，不用单一现价代表全部历史。
- **验收**。回放 A1 至 A3 和 B1 的样本。对比同机同配置下的冷启动、无变化刷新、单文件追加、仅重算、峰值内存、CPU、联网请求数及下载量。记录相对基线与取舍。演练从新快照回到上一可信版本，并证明再次升级结果一致。

## 第四阶段 持续维护

### D1 跟踪变化

[macOS 工作流](../.github/workflows/macOS.yml)的 `make check` 包含 `make test-pricing` 和 Swift 固定样本。上游官方表核对保留手动 `compare_prices` 开关。[独立只读工作流](../.github/workflows/upstream.yml)在默认分支启用后，UTC 每日 05:17 查价、周一 05:37 核对两个 Core。也可手动选择。只在工作流摘要输出 JSON。没有远端部署或定时运行实测。

| 频率 | 检查内容 | 结果如何使用 |
| --- | --- | --- |
| 每个相关 PR | 固定样本、离线重放、迁移和回退、计价版本及导出 | 确定性回归阻止合入。联网比较和离线测试分开报告 |
| 每日 | 按上次验证版本比较模型增删、渠道、币种、费率字段、档位、有效期和时长 | 生成变化清单，附上受影响样本与新旧金额。区分上游不可达、格式变化和真实调价 |
| 每周 | 比较两个 Core 的解析器、公共结构、别名、计价、缓存、锁文件与许可 | 标出与 Neko 已接入能力有关的提交、可撤除的本地补丁及需要重跑的样本 |

**本地复核**。用 `rtk make test-pricing` 模拟同价、调价、乱序、残缺、不可达和解析器变化。运行 `rtk proxy python3 -B scripts/upstream.py prices` 比较 [679 条双源基线摘要](../Pricing/feeds.json)和 25 款 v2 文本报价。v1 只报告条目与内容摘要差异，再以 `make prices` 及供应商资料判定影响。v2 给出前后各档字段，顺序为输入、输出、读、短写、1h、12h，尾部缺项省略，日期规则另列。2026-12-24 04:37 UTC 报告两条 DeepSeek `:tee` 渠道变体有变化，Neko 已排除这类条目。v2 无差异。

运行 `rtk proxy python3 -B scripts/upstream.py cores` 比较锁定源码与当前 HEAD 归档，只读取文件，不执行候选代码。GitHub 比较 API 本机返回 403，改用公开归档内提交号和逐文件摘要。04:38 UTC 报告的两个提交与 B2 对照一致。变化只供审核，不能自动升级、改写基线、改生产缓存或发布。网络错误与格式残缺分别标记 `unavailable` 和 `incomplete`。出现移除时先核实退役时间和历史影响。

### D2 处理一次上游更新

1. 从 B2 的固定提交或上次已验收快照开始，只换一个上游版本。记录变更原因和涉及的能力。即使版本号只变补丁位，也检查实际 diff。
2. 先用旧版复现受影响样本，再比较候选版。修复已覆盖且其他行为一致时移除本地例外，保留回归用例。若不能替换，记录最小差异以及下次复查条件。
3. 执行下方适用检查，验证锁文件、双架构、包内助手和许可。完成一次切换与回退，或记录暂不采用的证据。用一条记录更新 B2 对应行和本页进度。

**2026-12-24 升级复查**。逐一替换离线探针所用的核心，结果见[复用决定](#复用决定)。Tokens 27.5.4 → 27.5.5 的 Gemini 单文件解析、计价目录及 MIT 许可不变。新增其他客户端并改变公共结构、扫描和依赖锁。首次离线缺少候选版 libc 0.2.192，单独按候选锁文件准备后完成复测。实际使用的 Gemini 入口无已证实收益，single、alias 和 standalone 差异未消除，保留 `3f1f8db` 和项目原锁文件。Tokscale 4.27.1 → 4.27.2 只在独立探针对照，不随包分发。下次 Gemini 文件、共用消息结构、价格规则或安全维护存在相关变更时复核。未将候选版编入正式助手。

## 验证与回退

在仓库根目录按改动范围执行。开发验证使用合成日志、独立临时索引和公开价目。禁止 `make run` 和真实账户查询。下列命令描述后续实施验收，纯文档变更只检查引用、命令和双语一致性。

```sh
rtk git diff --check
rtk make lint
rtk make test-pricing
rtk make test
rtk make prices
```

- 默认测试与公开表检查分别记录通过、跳过和失败数。临时钥匙串按需执行 `TEST_RUNNER_NEKO_TEST_KEYCHAIN=1 rtk make test`。不同运行的重复用例只计一次。公开表变化时记录下载时间和实际差异，不能只更新预期数值让测试通过。
- 改 Rust 助手按[贡献指南](../CONTRIBUTING.md#local-setup)运行 `rtk cargo fmt --manifest-path Tokens/Cargo.toml --check`，核对 [Cargo.lock](../Tokens/Cargo.lock)、[构建脚本](../scripts/build_tokens.sh)与[许可生成](../scripts/tokens_notices.py)。界面或采样按[构建与复核](ARCHITECTURE.md#构建与复核)追加验证。
- PR 前选择未占用的新输出目录执行 `rtk make check DIST=dist/check-core-$(date +%Y%m%d-%H%M%S)`。该命令不隔离用户主目录，不代表实机验收或发布授权。
- 回退时保留原始日志、Cursor 导入、离线额度快照和旧索引。按[身份与回退](ARCHITECTURE.md#身份存储与回退)选择兼容的旧应用、计价规则和价目快照，重算后复核事件、日汇总、界面和 CSV。计量语义变更核对 `LogParser.revision`，价目缓存兼容性核对 `PricingCatalog.currentSchemaVersion`，实际计价变化核对 `RateCard.revision` 及已存事件重算。
