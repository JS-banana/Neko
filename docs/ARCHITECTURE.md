# Neko 工程维护

## 排查入口

主窗口和菜单栏共用 [AppModel](../App/NekoApp.swift)。先区分本机记录、账户观测和整机采样，再查相应路径。新 Swift 文件放入 Xcode 同步目录；`Core/` 同时编入应用和无宿主测试。

| 现象 | 从这里查 | 回归测试 |
| --- | --- | --- |
| 追加、轮转后漏记或重复 | [发现](../Core/Index/SourceFile.swift) → [监听](../Core/Index/UsageWatcher.swift) → [索引](../Core/Index/UsageIndex.swift) → [入库](../Core/Index/UsageStore.swift) | [增量与轮转](../Tests/SmartRefreshTests.swift)、[跨日与重算](../Tests/UsageRegressionTests.swift) |
| 客户端计数或金额不符 | [来源与口径](SOURCES.md#用量来源)、[计量](../Core/Usage.swift)、[动态价目表](../Core/PricingCatalog.swift)、[费率](../Core/RateCard.swift)和[生成表](../Core/StandardRates.swift) | [来源](../Tests/AgentSourceTests.swift)、[用量](../Tests/UsageTests.swift)、[价目同步](../Tests/PricingCatalogTests.swift)、[公开价格](../Tests/OfficialPricingTests.swift) |
| 日期、下钻、导出不符 | [总览](../App/UI/Dashboard.swift) → [选择与返回](../Core/UsageSelection.swift) → [汇总与 CSV](../Core/Report.swift) | [筛选](../Tests/SelectionTests.swift)、[汇总](../Tests/ReportTests.swift) |
| 分享范围、隐私、图片或文字不符 | [入口](../App/NekoApp.swift) → [小票数据](../Core/ShareReceipt.swift) → [分享面板](../App/Share/ShareStudioView.swift) → [导出](../App/Share/ShareExport.swift) | [小票测试](../Tests/ShareReceiptTests.swift)、[合成预览](../App/Previews.swift) |
| 发现、授权、额度过期 | [连接入口](../App/UI/ConnectService.swift)、[查询调度](../Core/Limits/Accounts.swift)、[身份与展示](../Core/Limits/Connection.swift) | [授权](../Tests/ConnectionTests.swift)、[Codex](../Tests/CodexAccountTests.swift)、[快照与钥匙串](../Tests/QuotaTests.swift) |
| 菜单缺项、读数中断 | [采样需求](../Core/MonitorPreferences.swift)、[监控](../Core/SystemMonitor.swift)、[状态项](../App/Platform/StatusArtwork.swift)、[弹层](../App/UI/MenuPanel.swift) | [采样与布局](../Tests/MonitorTests.swift)、[计数器](../Tests/SystemCounterTests.swift) |
| 升级或迁移 | [旧数据](../Core/LegacyMigration.swift)、[宿主](../Core/MacUpdates.swift)、[助手](../MacUpdater/main.m)、[发布流程](UPDATES.md) | [迁移](../Tests/MigrationTests.swift)、[更新](../Tests/UpdateTests.swift)、[分发](../scripts/test_updates.py) |
| 多语言与本地化 | [本地化入口](../Core/Localization.swift)、[词库](../Core/Resources/Localizable.xcstrings)、[菜单栏与文案](../App/UI/Theme.swift) | [多语言测试](../Tests/LocalizationTests.swift)、[小票测试](../Tests/ShareReceiptTests.swift) |

## 分享小票

- 总览小票按钮、工具栏和 ⇧⌘S 使用相同的日期、下钻日、客户端和主指标。菜单栏「今天」只取当天全部客户端，不改变总览的筛选或返回路径。打开时固定报表、时区、价格版本和出具时间，打印、撕票和编辑沿用同一份数据。分享不触发扫描、联网或额度查询。
- [分享会话](../App/Share/ShareSession.swift)只在本次切换主指标。背景、隐藏费用、隐藏模型明细和跳过打印动画保存为本机偏好，无需迁移索引。隐藏费用时强制用 Token，隐私设置同时约束预览、导出、文字和辅助功能。缺价与免费分开表示。新扫描或价格版本可用时，点击「重新生成」才替换旧报表。
- [打印动画](../App/Share/SharePrintOverlay.swift)支持空格跳过、回车或下拉撕票、Esc 取消，减少动态效果时直接打开面板。点按预览放大，右键可重播或复制摘要。图片与文字分别用 ⌘C 和 ⇧⌘C，⌘S 保存 PNG。[图片](../App/Share/ShareCardView.swift)与[背景](../App/Share/SharePalette.swift)合成后，保存、拖放和系统分享共用本次渲染结果。每次文件传输使用独立临时目录，启动和下一次传输时清理超过一天的残留。
- 用合成数据验证单日下钻、跨日、部分缺价、刷新与隐私切换。对照最小窗口、浅深色、正常与减少动态效果，实测打印中断、缩放、复制、保存、系统分享菜单和取消，不向第三方发送测试数据。

## 菜单栏与额度

- [弹层](../App/UI/MenuPanel.swift)的顶栏固定。左侧打开当前页面，图表进入今天总览，刷新和弹层内的 ⌘R 读取本机记录并查询弹层所需的已授权额度。系统监控和额度按可见性显示，今天与最近 7 天独立开合。全应用滚动视图通过 `.scrollIndicators(.never)` 隐藏滚动条，弹层移除悬停灰底并保留按压反馈、滚动与按键导航。从弹层打开主窗口时在 `NekoApp.body` 预绑定 `openWindow`、通过 `openingWindow` 避免关闭弹层触发的 `observeDisplay()` 提前回落 `.accessory`，并同步关闭弹层、解最小化及按需移至当前空间后激活主窗（适配台前调度）。七天图取全部客户端本地自然日，连续绘制全部日期曲线。默认只标最高点，悬停改标选中日，静态预览覆盖首尾日期的长金额。切换指标只影响弹层，点击某日才改变总览的日期、客户端和指标。返回时显示最近 7 天。
- 用户选中的常驻指标决定采样需求，状态项宽度只影响排版。屏幕变化稳定 400 毫秒后按同屏刘海右侧区域计算空间，普通屏幕交给系统布局。收起时依次先压缩为「紧凑」间距、缩短网速单位、再收起系统采样与主读数，始终保留黑猫，并每 5 秒复查。恢复采样时重新建立网速基线。
- [调度](../App/NekoApp.swift)分别记录锁屏、会话切出、显示器和整机睡眠。锁屏信号使用系统分布式通知，启动与唤醒时补查会话字典中的可选锁定标记。这两个锁屏信号并非公开保证，不能用于授权。任一暂停条件仍存在时不恢复。暂停会取消查询、定时器和本机监听，迟到响应不改写缓存或失败退避。恢复后按本机刷新设置补扫，重新计算常驻需求，不补发错过的请求。
- [账户调度](../Core/Limits/Accounts.swift)用打开界面时的时间戳判断一次性需求。关闭时移除对应需求，不从时钟更新或唤醒推断用户打开了界面。周期勾选额外保存可选字段 `hasSelectedPeriod`，用于重启后没有快照的情况。旧配置只在没有隐藏周期或已知仍有勾选时请求，打开额度页可重新获取完整周期。
- 「设置 → 数据与额度」中的额度样式同时作用于弹层和额度页，不影响顶部菜单栏读数。旧版各账户的样式保留到第一次选择统一样式。顶部菜单栏由 `MonitorPreferences.menuAccountID`、`menuPeriods`（1–2 项）、`showMenuIcon`（默认关闭）与 `menuSpacing`（紧凑 / 标准 / 宽松）控制，单行紧邻拼接、双行按列宽右对齐，与「设置 → 菜单栏主读数」互斥同步。保留旧版解码所需的置顶字段，不再影响显示。旧版隐藏或暂停的服务均保持关闭，可从额度页重新开启。查询与快照写入共用停用名单，见[账户及周期](SOURCES.md#账户及周期)。
- 菜单栏黑猫由 `CatAnimator` 纯事件驱动（零空闲定时器），静息帧与 `NekoCat.svg` 完全一致。弹层开合眨眼并移视线向下/回正；加载时左右扫视并偶发抖耳；读数更新或悬停（均带冷却）轻瞥抖耳；手动刷新等本机扫描和本次所需的所有额度查询都成功后才呈现弯眼笑眨，工具栏勾号与它共用成功信号；额度低于 15%、内存高压或扫描出错时微眯侧望；唤醒轻眨恢复。开启减少动态效果或休眠锁屏时停用过渡动画并保持静态姿态。

## 索引一致性

- 新增来源同时核对全量发现和事件路由，包括 SQLite WAL。只清理本轮完整枚举且可访问的来源；文件未关闭时也要能增量更新。暂停额度不能中断计量，恢复时补读跳过的快照。
- 同一份合成数据比较增量和冷启动，覆盖半行、轮转、跨午夜流式副本及中断恢复。事件和游标按文件一起提交；即使重试时没有新文件，也要看见上次已提交的结果。局部汇总仍需与日期范围外的副本去重。
- 计量语义变化递增 `LogParser.revision`，不解码旧游标。内置或远程价目表修订变化时，`RateCard.revision` 随之更新，[按事件时间重算](SOURCES.md#费用估算)，不重读日志。仅变更价格不递增解析版本。是否需要换版须按变更内容判断。
- [价目同步](../App/NekoApp.swift)等待正在进行的扫描结束后调用 [UsageIndex.reprice](../Core/Index/UsageIndex.swift)，期间排队处理独立的日志变化。不枚举本机来源，不修改扫描时间、来源状态或额度快照。解析版本不匹配时只能由正常扫描重建。用量快照携带索引的费率版本。报表保留同版价目供费用明细和导出使用。仅有历史汇总而找不到对应版本时，保留金额和版本，隐藏无法核对的单价。
- 价格变更时，在 SQLite 事务内重算事件、更新版本、读取日汇总并原子替换 JSON。汇总或写盘失败时回滚数据库。替换后遇到取消或提交失败时恢复原缓存。若恢复也失败，保留原内容，在唤醒或下次同步检查有效期前先重试本地恢复。若进程在替换和提交之间退出，下次启动扫描按磁盘价目校准索引。两处写入均完成后才发布内存价目和快照。恰好在提交后暂停时，恢复使用后先发布已提交的结果，再检查有效期，手动模式无需补扫。
- 切时区保留所选日历日期和返回路径，重新归日后再导出。区分扫描中、扫描失败和部分来源缺失；后者有警告，不等于整次扫描失败。

### Gemini CLI 本地解析助手

Xcode 的 Tokens 目标通过[构建脚本](../scripts/build_tokens.sh)生成 `Contents/Helpers/neko-tokens`，应用和无宿主测试各带一份。只有这个构建目标关闭脚本沙盒，供 Cargo 访问工具链和依赖缓存。Cargo 按[固定提交](../Tokens/Cargo.toml)和[锁文件](../Tokens/Cargo.lock)构建各架构，助手先签名，随后由 Xcode 嵌入。依赖许可由[生成脚本](../scripts/tokens_notices.py)汇集到应用资源。Rust 构建缓存位于 `.build/tokens`。

[GeminiUsage](../Core/Index/GeminiUsage.swift) 在每轮刷新首次遇到新增、变更或重试的 Gemini 会话时启动[助手](../Tokens/src/main.rs)。同一轮复用进程，结束时关闭管道，助手读到 EOF 后退出。没有待处理的 Gemini 文件时不启动。子进程环境为空，路径只经私有管道传入，每行是一个 JSON 字符串。

助手顺序调用上游单文件解析器，每个文件返回一行 JSON。数组只含去重标识、时间、模型、汇总标志和五项计数。单文件错误返回 `null`，保留上次用量并继续处理下一份会话。超时、取消或传输中断时丢弃连接，避免残留数据混进下一个文件。Swift 校验计数和文件状态后才替换旧事件。重算日期涵盖新旧事件及其跨文件副本，包含已删除事件可能重新显现的旧副本。回归见[来源测试](../Tests/AgentSourceTests.swift)、[混合刷新](../Tests/SmartRefreshTests.swift)和[分发测试](../scripts/test_updates.py)。

### 本地扫描失败与恢复

[Antigravity 会话库](../Core/Index/AgyDatabase.swift)优先走 SQLite 只读事务，包含 WAL 中已提交的记录。遇到 `SQLITE_CANTOPEN` 时，[SQLite 读取器](../Core/Index/SQLite.swift)仅对不超过 64 MiB、没有 `-wal`、`-shm` 或 `-journal` 的独立 WAL 格式主库尝试内存读取。复制前后核对文件身份、大小、时间和辅助文件。按 [SQLite 的反序列化要求](https://www.sqlite.org/c3ref/deserialize.html)只调整内存副本的格式标记，原库保持只读。不能对活跃库跳过锁或忽略 WAL。

遇到可重试的数据库错误，`UsageIndex` 等待 250 毫秒后重新检查该文件一次。失败时保留已有用量，按文件记录异常。无关来源继续增量更新，也不能清除该异常。再次读到有效记录或在完整枚举中确认文件已移除后才解除提示。辅助文件移除会触发 Antigravity 复查。回归用例见[增量刷新测试](../Tests/SmartRefreshTests.swift)。

总览已有数据时，工具栏的文件夹图标打开「本机用量」，异常来源排在前面。可在面板内重试，或在总览用 ⌘R 刷新。空状态和索引写入错误仍提供说明。使用隔离开发版核对图标、来源排序、快捷键与恢复后的总量。

## 身份、存储与回退

以实际包标识为准：正式版 `io.github.js-banana.neko`，开发版加 `.dev`。支持目录为 `~/Library/Application Support/<bundle-id>/`，偏好域和钥匙串服务也按标识隔离。更改应用文件名不改变存储身份。

- **计价事实**。解析器 7 使用独立 `usage-v5.sqlite`。首次只从本机现存来源和 Cursor 导入重建。保留 v4 及更早版本供回退，不解码旧游标，不从旧金额推断时长。事件以 `model` 保存计价型号，原始型号不同时另存 `raw_model`。只保留已识别的公开服务 ID，渠道前缀不代表结算身份。5m、1h、30m、12h 均为写入总数的子集，未分配的余量表示未知。相同用量与金额来源的副本优先保留时长更完整的一份。
- **计价依据**。同版 `revisions.rate_card` 适用于所有事件。`events.rule_id` 指向按内容去重的 `price_rules`，保存实际匹配键、内置或合并来源、档位、单价、推导写价及适用的 12h 价。空字段保留缺项含义，实报与估价不一致、免费和汇总不虚构匹配规则。规则 ID 仅在事务提交后跨文件复用。重新定价同步更新规则引用并回收不再使用的规则。主动激活若导致已有匹配的估算缺价，整笔回滚。
- **重建索引**。退出应用，只将 `usage-v5.sqlite` 和对应的 `-wal`、`-shm` 一起移走。运行中备份用 SQLite 备份接口。保留 `Cursor/*.scopeusage`、`claude-limits.json`、`agy-limits.json`、旧目录及旧索引。索引不保存对话正文。
- **价目缓存**。`pricing-catalog.json` 版本 4 保存各来源的型号清单、每档的实际缓存报价和合并内容修订。版本 1 到 3 缺档或无法区分字段来源，启动时保留文件但不启用。读取会核对格式、修订、时间、来源清单和规则。首次更新失败时暂用内置表，原文件保留到新缓存写入成功。
- **候选校验**。合并前按来源检查型号、同名冲突与分档报价。已识别的上下文档和分时时段必须各自提供有效的输入价和输出价，缺项时拒绝整次更新。合并后再对照内置和上版规则检查门槛、时段和缓存字段，即使修订相同也要校验。已核实的例外通过 `ReviewedChange` 精确限定旧规则和替代规则，确认下线时保留旧价用于历史记录。当前无默认豁免。12h 价格从同档匹配的内置快照单独查用。价格版本组合了本地规则修订、离线快照语义摘要和可选远程修订。
- **TokenScope 迁移**：仅正式身份从 `app.tokenscope.mac` 复制缺项。目标已有值优先，部分导入失败下次刷新重试。复制旧密钥前核对宿主和钥匙串服务身份，逐账户确认，不覆盖新密钥、不删旧密钥。
- **回退**：先保留旧应用和支持目录。退出 Neko，打开旧版并恢复原状态栏命令。新导入与配置不会反向同步。

## 构建与复核

环境与钩子见[贡献指南](../CONTRIBUTING.md)，命令见 [Makefile](../Makefile)。`DATA` 只隔离编译缓存，`DIST` 只隔离分发产物，都不隔离主目录、偏好或钥匙串。`make run` 仍可读真实日志并使用开发版已授权的连接。

| 目的 | 方法与限制 |
| --- | --- |
| 离线回归 | `make test-pricing` 校验生成表和维护脚本。`make test` 默认跳过钥匙串和上游价格。首次解析依赖可能联网。临时钥匙串用 `TEST_RUNNER_NEKO_TEST_KEYCHAIN=1 make test` |
| 界面 | `make previews`、`make motion` 用合成数据，输出目录见末行。可用 `-AppleLanguages '(en)'` 和 `-AppleLanguages '(zh-Hans)'` 分别验证中英文界面与小票排版。查浅深色、最小窗口、切号、中断与返回，核对减少动态效果。系统已启用时两轮都可能减少动效 |
| 小票 | 检查 `share-*.png`、`share-standard.mp4` 和 `share-reduced.mp4`。自动回放用独立剪贴板。交互预览时同时设 `NEKO_TEST_PASTEBOARD=1` 可隔离复制小票的快捷键和按钮，不改动通用剪贴板。普通启动忽略此变量 |
| 实机 | `view-`、`artwork-` 回放不能证明系统合成效果。运行 `make debug` 后用 `NEKO_PREVIEWS=interactive .build/DerivedData/Build/Products/Debug/Neko.app/Contents/MacOS/Neko` 保持合成数据窗口打开。确认进程仍在运行再操作，退出后不要通过应用名自动重启。检查菜单栏实际可见性、键鼠、焦点、辅助功能、导入与导出。首次缺失、短时漏采、换网、离线、真实零值要分开验证 |
| 采样 | `make measure` 用真实整机计数器，关闭用量扫描和额度查询。用同轮 `bar` 减 `off` 记录进程 CPU 和内存增量，注明架构、时长。`NEKO_MEASURE=quick` 用实际菜单栏空间核对状态切换和收起时的采样，并在进程内模拟锁屏、睡眠、唤醒、解锁及用户切换，`NEKO_MEASURE=resident` 跑一小时。实际休眠与换网另测 |
| 分发 | `make check DIST=dist/candidate` 用未占用的目录，含格式、离线测试、通用包、DMG/ZIP 对照、清单和验签。不会发布，依赖未缓存时可能联网 |

对照系统读数时注意单位：内存按宿主页大小换算，显示的 1 GB 为 2³⁰ 字节；网速用十进制 KB/s、MB/s，VPN 只计底层物理接口。只采整机计数器，不采集进程、网址或流量内容。

Apple Silicon 装有 Rosetta 时可补测转译路径。核对测试结果确为 x86_64；不代替物理 Intel、最低系统或线上升级测试。

```sh
xcodebuild -scheme Neko -configuration Debug -derivedDataPath .build/Intel \
  -disableAutomaticPackageResolution -destination 'generic/platform=macOS' \
  ONLY_ACTIVE_ARCH=NO ARCHS=x86_64 build-for-testing
xcodebuild test-without-building -xctestrun .build/Intel/Build/Products/Neko_*-x86_64.xctestrun \
  -destination 'platform=macOS,arch=x86_64'
```
