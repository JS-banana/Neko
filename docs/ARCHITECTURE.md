# Neko 工程与维护

Neko 是本地优先的 macOS 菜单栏应用。客户端日志回答“用了多少”，账户快照和联网查询回答“还剩多少”，系统计数器回答“这台 Mac 现在怎样”。三类数据的身份、时效和刷新条件不同。变更前先确定问题出在哪条路径上。

## 从哪里开始

| 任务 | 代码入口 | 对照测试 |
| --- | --- | --- |
| 文件变化后漏记、重复或跨日 | [UsageWatcher](../Core/Index/UsageWatcher.swift) → [UsageIndex](../Core/Index/UsageIndex.swift) → [UsageStore](../Core/Index/UsageStore.swift) | [增量和轮转](../Tests/SmartRefreshTests.swift)、[计量回归](../Tests/UsageRegressionTests.swift) |
| 接入新客户端或模型 | [Agent 与 Tokens](../Core/Usage.swift)、[SourceFile](../Core/Index/SourceFile.swift)、[RateCard](../Core/RateCard.swift) | [客户端来源](../Tests/AgentSourceTests.swift)、[用量](../Tests/UsageTests.swift)、[公开价格](../Tests/OfficialPricingTests.swift) |
| 日期、下钻、汇总或导出 | [Dashboard](../App/UI/Dashboard.swift) → [UsageSelection](../Core/UsageSelection.swift) → [Report](../Core/Report.swift) | [筛选](../Tests/SelectionTests.swift)、[汇总](../Tests/ReportTests.swift) |
| 发现服务、授权或刷新额度 | [ConnectService](../App/UI/ConnectService.swift)、[ServiceDiscovery](../Core/Limits/ServiceDiscovery.swift)、[Accounts](../Core/Limits/Accounts.swift)、[Connection](../Core/Limits/Connection.swift) | [连接](../Tests/ConnectionTests.swift)、[Codex](../Tests/CodexAccountTests.swift)、[额度和钥匙串](../Tests/QuotaTests.swift) |
| 菜单栏、弹层或系统图表 | [MonitorPreferences](../Core/MonitorPreferences.swift) → [SystemMonitor](../Core/SystemMonitor.swift) → [StatusArtwork](../App/Platform/StatusArtwork.swift)、[MenuPanel](../App/UI/MenuPanel.swift)、[SystemPage](../App/UI/SystemPage.swift) | [采样与布局](../Tests/MonitorTests.swift)、[计数器](../Tests/SystemCounterTests.swift) |
| 升级、迁移或分发 | [LegacyMigration](../Core/LegacyMigration.swift)、[MacUpdates](../Core/MacUpdates.swift)、[更新助手](../MacUpdater/main.m)、[发布流程](UPDATES.md) | [迁移](../Tests/MigrationTests.swift)、[更新](../Tests/UpdateTests.swift)、[打包与发布](../scripts/test_updates.py) |

功能和安装方式见[项目首页](../README.zh.md)，版本变化见[更新记录](../CHANGELOG.md)。待合入的改动、构建结果和公开版本分别见 [PR](https://github.com/JS-banana/Neko/pulls)、[Actions](https://github.com/JS-banana/Neko/actions) 和 [Releases](https://github.com/JS-banana/Neko/releases)。

## 界面与调度

[应用入口](../App/NekoApp.swift)中的 `Launcher` 先处理 `--capture-usage`，状态栏管道写入快照后直接退出。正常启动时由 `AppDelegate` 管理主窗口、菜单栏状态项和弹层，`AppModel` 协调各条数据路径。关闭主窗口默认从 Dock 隐藏，仍驻留菜单栏。可在设置中保留 Dock 图标。

| 路径 | 调度位置 | 触发与限制 |
| --- | --- | --- |
| 本机用量 | `AppModel.schedule`、`enqueue`、`refresh` | 启动时读取。偏好 `intervalMinutes` 默认智能（-1），也支持手动（0）和 1、5、15 分钟。文件变化只触发本机扫描 |
| 联网额度 | `AppModel.scheduleQuotas` 与 `Accounts.nextQuery` | `quotaIntervalMinutes` 独立控制全局间隔。只为已授权、未暂停的连接计算下一次查询时间。重置、退避、休眠和恢复规则见[账户及周期](SOURCES.md#账户及周期) |
| 系统监控 | `AppDelegate.configureSampling` 与 `MonitorPreferences.demand` | 按当前界面和可见指标合并请求。主窗口隐藏时菜单栏仍可取样。无需求或休眠时停止 |
| 日期与过期 | `AppModel.updateClock` | 在午夜、重置、过期、唤醒或系统时间变化时重新计算。通知可能来自后台队列，先回主执行器。切换时区保留所选日历日期，再按新时区归日 |

主窗口的刷新命令经过 `refreshPage`。仅在额度页同时向已授权账户发起查询。弹层的刷新按钮只刷新本机数据。定时联网与手动刷新分别判断，不能把文件事件当作联网授权。

总览、明细和 CSV 共用顶部筛选。趋势和 Token 构成各自选择日期范围，年度活动与每周习惯共用过去 365 天。检查下钻时同时测试返回与跨时区。首次建库可先显示最近的部分结果，扫描中或失败时禁止导出。计算规则见[总览和导出](SOURCES.md#读懂总览和导出)。

服务发现只给出候选。账户信息由一次完整观测提供，避免跨账号拼接套餐和额度。Codex 和 Antigravity 的官方 CLI 分别由 [CodexAccount](../Core/Limits/CodexAccount.swift) 和 [Antigravity](../Core/Limits/Antigravity.swift) 调用。Claude Code 和 Claude HUD 通过 [SnapshotReader](../Core/Quota.swift) 读取快照。API 余额与套餐查询走 [QuotaClient](../Core/Limits/QuotaClient.swift)。

## 用量索引

1. **发现与监听。** [SourceFile](../Core/Index/SourceFile.swift) 定义枚举和接受规则。新增来源时同时核对 `UsageLocations` 的目录与事件路由，包含 SQLite 的 WAL。FSEvents 监听已有目录或可用上级。每个客户端最多额外监听最近四个可追加的 JSONL 文件，处理写入方长期不关文件的情况。
2. **批处理。** 从首条变化起合并 3 秒，扫描期间收到的变更留给下一轮。智能模式每 30 分钟核对全部来源，唤醒、事件丢失或监听根目录变化时也会补查。监听启动失败时改为每 5 分钟核对。新装客户端可能要等下一轮核对或手动刷新。
3. **解析。** `UsageIndex` 在独立 actor 内最多并行解析三个文件。满足断点条件的日志从上次完整行继续，压缩文件、数据库和替换文件重新读取。扫描域外的记录不能删除。只有完整枚举且可访问的来源才能清理已消失的文件。恢复 Codex 额度时补读暂停期间跳过的快照。
4. **入库与汇总。** `UsageStore` 在同一事务提交每个文件的事件和游标。按客户端与事件标识比较不同副本的完整度。流式响应可能跨午夜，增量汇总从受影响的最早日期重算，并比较范围外的副本。中断后以已提交的记录为准。扫描期间时区或额度排除范围改变时，补扫后才提交最终界面结果。

[LogParser](../Core/Index/LogParser.swift) 处理 Codex、Claude、Pi 和 agy 备用日志。[AgyDatabase](../Core/Index/AgyDatabase.swift) 处理生成与检查点。其他来源从 [AgentLog](../Core/Index/AgentLog.swift)、[AgentDatabase](../Core/Index/AgentDatabase.swift) 和 [CursorUsage](../Core/Index/CursorUsage.swift) 进入。逐客户端路径和去重依据见[用量来源](SOURCES.md#用量来源)。

索引的 `revisions` 表分别记录解析和计价版本。计量语义变化时递增 `LogParser.revision`，使旧游标与事件重新生成。仅费率变化时更新 `RateCard.revision` 并保留历史分界，按原事件时间重新计价，保留日志实报金额。失败应整笔回滚。用同一份合成数据比较冷启动、增量、轮转、缺失字段和中断恢复。

## 系统读数与动效

[SystemCounters](../Core/SystemCounters.swift) 读取整机数据，不采集进程、网址或流量内容。CPU 取相邻 Mach 样本的非空闲占比。已用内存按 [host_page_size](https://developer.apple.com/documentation/kernel/1502512-host_page_size) 换算，避免 Rosetta 转译进程页长与整机不同。统计扣除可清除页的匿名内存、[联动内存](https://support.apple.com/zh-cn/guide/activity-monitor/actmntr1004/mac)和压缩器物理占用。界面 1 GB 按 2³⁰ 字节显示。网速按活动 Wi-Fi 和以太网物理接口分别计算字节差，再除以实际经过的时间。KB/s 与 MB/s 采用十进制，VPN 只计下层传输。

- 系统详情及有监控指标的弹层每秒采样。常驻菜单栏有网速时每 2 秒采样，仅 CPU 或内存时每 3 秒采样。仅网速常驻时，双向低于 32 KB/s 约每 8 秒更新一次均速，稳定传输约每 4 秒更新。跨阈值或活跃方向变化超过 15% 时及时更新。
- `history` 只在内存保留最近 60 秒、最多 64 个原始样本。图表留出实际中断，使用 `ContinuousClock` 计入睡眠时间。`statusSample` 供读数显示，同一链路短暂漏采时可保留距最近有效采样不超过 4.5 秒的速度。路径通知先复查物理接口，确认离线、换网或计数器回退时弃用旧速度。
- 核对菜单时区分首次缺失、漏采和真实零值。网速首次显示后，恢复和离线图标占用同一位置。空间不足先缩短速率单位，再收起次要指标和主读数。实际可见性要在桌面核实，不能只看 `NSStatusItem.isVisible`。
- 内存曲线高度表示已用比例，颜色表示系统当前压力。警告用琥珀色，严重用珊瑚色，未知状态不推断。低额度通过进度条、圆环或数字提示。保留悬停和辅助功能说明。
- `StatusArtwork` 按[单色猫图标](../App/Resources/Assets.xcassets/NekoCat.imageset/NekoCat.svg)的 40 × 32 坐标绘制菜单栏图案。[Dock 图标](../App/Resources/AppIcon.icon/icon.json)始终静止。
- 首次扫描或等待缺失读数超过 180 毫秒时移动瞳孔，加载结束即停。点击只眨眼一次。严重压力时仅曲线端点的光晕变化。减少动态效果时保留静态信息。
- 弹层右上角依次打开今日总览、刷新本机用量和退出 Neko。左上角菜单提供设置、额度、系统状态及用量显示选项。缺失的订阅、用量和费用收起，真实的 0% 和零网速保留。服务连接在主窗口完成。

## 身份、存储与回退

Neko 以非沙盒方式只读访问客户端记录，Release 启用 Hardened Runtime。应用不要求辅助功能、完全磁盘访问或浏览器权限。使用不同构建时，先核对包标识及实际数据目录。

| 目标 | 标识 |
| --- | --- |
| Release | `io.github.js-banana.neko` |
| Debug | `io.github.js-banana.neko.dev` |
| 测试 | `io.github.js-banana.neko.tests` |
| 更新助手 | 宿主标识加 `.updater` |

支持目录为 `~/Library/Application Support/<bundle-id>/`，偏好域及钥匙串服务按包标识隔离。从 0.3.1 起，安装包中的文件名为 `Neko.app`。应用标识沿用 0.3.0，存储位置不随文件名变化。

1. [首次迁移](../Core/LegacyMigration.swift)只对正式 Neko 标识执行。将 `app.tokenscope.mac` 的未设置偏好和缺少的账户配置复制过来，保留目标已有值。仅缺失的状态栏快照会写入。每份 Cursor 文件独立校验，部分失败不阻止其他文件，下次刷新重试。旧的 `usage-v1.sqlite` 和 `usage-v3.sqlite` 不会被改写。
2. `Cursor/*.scopeusage` 是导入数据。它和 `claude-limits.json`、`agy-limits.json` 都应保留。手动重建时先退出应用，只将 `usage-v4.sqlite` 和对应 WAL、SHM 一起移到别处。运行中需要备份时使用 SQLite 备份接口。索引的 `PRAGMA user_version` 为 4，保存散列后的文件与事件标识、计量字段、游标和本机额度快照，不保存对话正文。
3. 偏好域的 `accounts.v1` 保存名称、类型、目标地址和待迁移标记。`connections.v1` 保存联网授权 `queryApproved`、别名、暂停与移除状态、置顶和周期显示选择，以及防止切号沿用旧设置的脱敏标识。`monitor.v1` 保存菜单栏和系统采样偏好。主动查询结果只在内存中保留。
4. API 密钥服务为 `<bundle-id>.api`，账户键与 HTTPS 地址绑定。实际迁移凭据前同时检查宿主和钥匙串服务标识。仅在用户确认后复制对应的旧密钥，不覆盖新密钥，不删除旧密钥。移除账户时先删除密钥，失败则保留配置和重试入口。
5. 回退时退出 Neko，打开旧版并恢复原状态栏命令。Neko 上新增的导入和配置不会自动同步回旧版。回退前请保留原版应用和支持目录。

## 构建与复核

需要 macOS 15 或更高版本、完整 Xcode 和 Python 3.9 或更高版本。使用 Swift 6 并默认隔离到 MainActor。[工程文件](../Neko.xcodeproj/project.pbxproj)定义目录同步与目标，[构建设置](../Config/Base.xcconfig)定义部署下限和源码版本，CI 所用 Xcode 见 [macOS 工作流](../.github/workflows/macOS.yml)。[Package.resolved](../Neko.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) 固定 Zstandard 版本。[打包器](../scripts/updates.py)单独校验并嵌入 Sparkle。

从仓库根目录运行 [Makefile](../Makefile) 中的目标。需要隔离编译缓存时指定 `DATA`，需要隔离分发产物时指定 `DIST`。两者都不会隔离用户主目录、偏好或钥匙串。

| 任务 | 命令与验证范围 |
| --- | --- |
| 开发 | `make debug` 只构建。`make run` 启动开发版，使用独立的索引、偏好和钥匙串服务，不检查软件更新。它仍可读取用户主目录中的真实日志，并使用开发版已获授权的连接 |
| 格式和测试 | `make lint` 检查格式，`make format` 会改写文件。`make test` 跑离线 Swift 测试，默认跳过钥匙串和上游费率检查。首次解析依赖可能需要网络 |
| 钥匙串与价格 | `TEST_RUNNER_NEKO_TEST_KEYCHAIN=1 make test` 使用临时密钥。`make prices` 下载 OpenAI 和 Anthropic 的公开价目表核对标准费率，不改内置价格 |
| 界面与动效 | `make previews` 和 `make motion` 使用合成用量和账户，跳过真实索引和联网查询。输出路径见命令末行 |
| 采样 | `NEKO_MEASURE=quick make measure` 只核对状态切换。`make measure` 逐段测系统详情、关闭监控、常驻、弹层和收起后的开销。`NEKO_MEASURE=resident make measure` 记录一小时常驻趋势 |
| 分发 | `make release` 编译通用 Release，`make package` 再嵌入助手并生成分发文件。`make check DIST=dist/candidate` 加上格式、离线测试、DMG 挂载、ZIP 对照、清单、校验和及验签测试。选择未用的输出目录。发布权限和签名步骤见[更新流程](UPDATES.md) |

### 如何解读结果

- [界面预览](../App/Previews.swift)检查浅色、深色、默认外框和最小外框（868 × 590 pt），覆盖缺失数据、恢复、关闭驻留、后台日期通知和重开。[动效回放](../App/PreviewMotion.swift)先跟随系统偏好，再强制减少动态效果。若系统已经开启，两次都减少动效。检查刷新失败与恢复、切号、中断、下钻与返回的中间帧。
- macOS 26 以上有两种备用回放。`view-` 录制本进程视图，`artwork-` 录制菜单栏模板图。两者都不能证明系统实际合成效果。交互验收要在真实开发窗口检查焦点、鼠标、键盘、辅助功能、导入与 CSV。使用合成数据和独立测试身份，先核对实际写入位置，避免修改在用应用或用户数据。
- [采样测量](../App/PreviewPerformance.swift)使用真实整机计数器，关闭用量扫描和额度查询。核对每段首尾的界面状态与采样需求。用同一轮的 `bar` 减去 `off`，记录进程 CPU 和内存增量、架构和时长。一小时常驻趋势单独报告。索引扫描、真实休眠与换网、实体 Intel 设备、最低系统和线上升级要分别验证。
- 纯文档改动按[工作流路径规则](../.github/workflows/macOS.yml)核对是否跳过 CI。检查本地链接、锚点、图片、双语说明和示例命令。修改版本标题时用 `scripts/updates.py` 的 `release_notes` 核对实际提取结果。

### 在 Apple Silicon 上补测 Intel 架构

已安装 Rosetta 的 Mac 可从独立构建目录运行 x86_64 测试。检查结果中的架构，确认测试确实在转译进程中运行。这项检查只覆盖转译路径。物理 Intel 机仍需另测。

```sh
xcodebuild -scheme Neko -configuration Debug -derivedDataPath .build/Intel \
  -disableAutomaticPackageResolution -destination 'generic/platform=macOS' \
  ONLY_ACTIVE_ARCH=NO ARCHS=x86_64 build-for-testing
xcodebuild test-without-building -xctestrun .build/Intel/Build/Products/Neko_*-x86_64.xctestrun \
  -destination 'platform=macOS,arch=x86_64'
```
