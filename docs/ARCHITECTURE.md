# 工程与本地验收

Neko 面向 macOS 15 及以上，使用 Swift 6、默认 MainActor 隔离和并发检查。Xcode 同步目录将 App 与 Core 编入 Neko，将 Core 与 Tests 编入无宿主测试目标 NekoTests。CI 指定 Xcode 26.6。本地验证环境为 macOS 27.2、Xcode 27.3、Swift 6.4.4、Apple Silicon。

## 从哪里开始

- [应用入口](../App/NekoApp.swift)在启动 SwiftUI 之前处理状态栏回调。AppDelegate 持有单主窗口的 AppModel、NSStatusItem 和 NSPopover。关闭窗口后默认退出 Dock，仍可从黑猫打开主窗口。设置可保留 Dock 图标。
- [Dashboard](../App/UI/Dashboard.swift)管理侧栏、工具栏、快捷键、日期选择与文件保存。[UsageSelection](../Core/UsageSelection.swift)将客户端筛选应用到各区块，保存月份和单日的返回路径。总览、明细与导出共用日期。趋势与构成的日期范围独立，年度活动与每周习惯共用过去 365 天的数据。[Report](../Core/Report.swift)在内存中生成同一范围的数字、趋势与 CSV。首次建索引过程中可先看最近记录。扫描进行中或索引更新失败时暂停导出。时区切换后保留选定的日历日期，按新时区重新归日。
- [连接管理](../Core/Limits/Accounts.swift)维护账户配置、加载与错误状态。用户在额度页授权后，由 [CodexAccount](../Core/Limits/CodexAccount.swift)、[Antigravity](../Core/Limits/Antigravity.swift) 或 [QuotaClient](../Core/Limits/QuotaClient.swift) 查询。[Connections](../Core/Limits/Connection.swift)选择完整观测，同一账户共用套餐名与周期配置。独立的显示定时器在重置时间、过期点和午夜更新界面，唤醒时也会刷新。跨日、系统时间与时区通知可能从后台队列送达，入口不访问界面状态，统一切回主执行器后再读取当前时间。本机扫描和系统采样不直接查询账户。
- [系统采样](../Core/SystemMonitor.swift)与用量索引各自运行。实时读数只供 [系统页](../App/UI/SystemPage.swift)、[菜单栏弹层](../App/UI/MenuPanel.swift)和[状态项](../App/Platform/StatusArtwork.swift)使用。三处共用一份[显示偏好](../Core/MonitorPreferences.swift)。不记录进程、网址或流量内容。
- [软件更新](../Core/MacUpdates.swift)通过私有管道管理单独的 [更新助手](../MacUpdater/main.m)。仅助手加载 Sparkle，主应用保持库验证。打包、验签和本机更新演练见[更新流程](UPDATES.md)。

## 0.4.0 刷新策略与验收

- 额度页首次连接时说明使用的客户端或 API 目标。确认后立即查询，默认每 3 分钟刷新。旧版的本机快照、一次性查询和已保存账户都不推定为自动查询授权。所有账户共用频率，暂停、移除、手动模式、休眠和断网停止后台查询。失败退避，重置、唤醒和网络恢复后再检查到期项。
- 连接服务根据可用客户端、本机用量记录和明确的服务商环境变量发现来源。只在用户确认后将选定的 API Key 存入 Neko 钥匙串，不从其他应用的凭据文件导入。沿用原账户与索引，旧数据缺少联网授权时按未授权处理。
- 本机用量沿用 `intervalMinutes`，默认智能刷新（-1），手动为 0，定时可选 1、5、15 分钟。联网额度独立使用 `quotaIntervalMinutes`，手动为 0，定时可选 1、3、5、10、15 分钟。已保存的 30 或 60 分钟只在仍选中时显示，改选后不再提供。首次同意标记只存入对应连接的 `queryApproved` 字段。更换密钥、地址或移除连接后需重新确认。
- 菜单栏弹层右上角依次打开今日用量总览、刷新本机用量和退出 Neko。左上角的 Neko 菜单提供设置、额度、系统状态、用量指标与 Token 构成。更新提示在菜单旁单独显示。
- 缺少订阅、今日用量、价格或首次采样时收起对应内容，保留真实的零值。网速首次显示后，状态项和弹层在漏采、换网和掉线时保留原有位置。短暂漏采使用上次有效速度，换网和计数回退立即丢弃旧速度。趋势图始终使用原始样本，验收需检查首样、漏采、离线和恢复时的宽度。连接和配置在主窗口完成。
- 内存图高度表示已用比例，线色表示当前系统压力。警告用琥珀色，严重用珊瑚色，只有严重时曲线末端的光晕缓慢明暗变化。减少动态效果时保留静态标记。低额度优先通过进度条或圆环显示，真实错误保留原因和辅助功能说明。
- 初次扫描或等待缺失读数时，延迟 180 毫秒后只移动瞳孔。读取结束、睡眠或减少动态效果时保持静止。验收覆盖空数据、部分读数、正常数据、加载和恢复。
- 菜单栏按需采样，压缩固定留白。接口不变时保留计数基线，短暂读数缺失不清空有效显示，离线和换网不得借用旧接口的速度。
- 用临时目录和离线账户覆盖首次授权、重复查询、回退、过期与配置升级，对照增量与全量汇总。核对连接、设置、账户详情和菜单栏实机渲染，分开测量索引和系统采样的开销。

## 用量索引

[文件监听](../Core/Index/UsageWatcher.swift)通过 FSEvents 接收文件变化。每个客户端最多为最近四个普通 JSONL 文件添加写入监听，覆盖长时间保持文件打开的客户端。按第一条事件起算，合并三秒内的变化，扫描期间到达的事件排入下一轮。已知日志从断点续读，数据库、归档变化和文件轮转按来源处理。只有已完整枚举且可访问的来源可以移除缺失记录。普通索引写入不触发扫描。

智能模式每 30 分钟、唤醒以及系统报告事件丢失或监听根目录变化时全量核对。监听启动失败会降级到每 5 分钟核对。只为已存在的目录或其可用上级建立订阅，后来安装的新客户端可能要等下一次核对或手动刷新。手动刷新、导入、时区变化和恢复采集仍可主动核对。

[SourceFile](../Core/Index/SourceFile.swift)只枚举支持的来源。SQLite 来源同时检查 WAL 修改时间。遇到 OpenCode 旧版文件时先读取已迁移的 ID，排除数据库里已有的副本。

[UsageIndex](../Core/Index/UsageIndex.swift) 在独立 actor 中按最近修改时间处理文件，最多并行解析三个。JSONL 保存最后完整行偏移和后续配对所需的计数与模型。压缩文件和数据库变化后整份重读。暂停 Codex 额度期间仍计 Token，恢复时重读错过额度的文件。扫描期间若暂停、移除或重新连接服务，会在返回结果前按当前配置补扫。

[LogParser](../Core/Index/LogParser.swift)处理 Codex、Claude、Pi 与 agy 备用日志。[AgyDatabase](../Core/Index/AgyDatabase.swift)处理生成和检查点。[AgentLog](../Core/Index/AgentLog.swift)、[AgentDatabase](../Core/Index/AgentDatabase.swift)和 [CursorUsage](../Core/Index/CursorUsage.swift)处理其他客户端。计量、去重和价格定义见[数据口径](SOURCES.md)。

[UsageStore](../Core/Index/UsageStore.swift)独占索引写入，将同一文件的事件和游标放在一个事务里提交。按客户端和事件标识选择最完整的副本，再按本地日历归日。增量汇总也比较范围外的副本，在写入前查找受影响的最早日期。扫描中断后重读已提交的结果。替换文件、移除来源或变更时区会重算汇总。

数据库为 `usage-v4.sqlite`，`PRAGMA user_version` 为 4。索引保存散列后的文件和事件标识、日期、客户端、模型、用量和价格拆分、解析游标与本地额度快照。表 `revisions` 记录解析和计价版本。计数规则变化时递增 `LogParser.revision`，费率变化时更新 `RateCard.revision` 并保留历史分界。只改费率时按原事件重算，失败则回滚整个调价事务。

## 系统读数与动效

[SystemCounters](../Core/SystemCounters.swift)只读取整机计数器。CPU 取 Mach 总时钟里相邻样本的非空闲占比。已用内存按 Mach 的 [host_page_size](https://developer.apple.com/documentation/kernel/1502512-host_page_size) 换算，避免 Rosetta 转译进程的页长与整机不同，统计扣除可清除页的匿名内存、[联动内存](https://support.apple.com/zh-cn/guide/activity-monitor/actmntr1004/mac)和压缩器物理占用。界面 1 GB 按 2³⁰ 字节显示。压力仅识别 XNU 返回的正常、警告和严重三个等级，读取不到就省略。网络只统计连接中的 Wi-Fi 和以太网物理接口，逐接口计算 64 位字节差再除以单调时钟实耗。KB/s 和 MB/s 采用十进制，VPN 流量只计下层传输。

详情和弹层按需每秒采样，菜单栏有网速时每两秒采样，仅 CPU 或内存时每三秒采样。仅常驻网速时，若上下行都低于 32 KB/s，约 8 秒更新一次均速。稳定传输时约 4 秒更新一次。某一方向跨过 32 KB/s，或活跃方向与显示值相差超过 15%，当次采样立即更新。均速按累计字节差和实际时长计算。首样、接口变化和计数器回退不会产生假零值。网络路径通知只触发物理接口复核，接口不变时保留基线。菜单栏单次读取失败最多保留 4.5 秒的有效速度，图表仍保留空缺。确认离线、换接口或计数器回退时立即弃用旧读数。默认菜单栏组合的预留宽度为 150 pt。

最近 60 秒的样本仅存在内存中，最多 64 个。禁用、系统或屏幕休眠、无显示需求时取消采样。使用 [ContinuousClock](https://developer.apple.com/documentation/swift/continuousclock) 计入睡眠的时间，恢复后重新建立差分基线，历史中断处断开曲线。

状态栏按实际可用宽度缩短单位、收回次要指标，再收回用量文字。系统可自行隐藏状态项，不能仅凭 `NSStatusItem.isVisible` 断定图标在屏幕上。按住 ⌘ 拖动可调整位置。菜单栏和 Dock 使用同一只歪头猫，Dock 静止。点击反馈只运行一次。额度详情滑动时整块移动，切换账户时图标和文字保持对齐。图表仅平移一段取样时间，不补造中间读数。系统开启“减少动态效果”时直接切换。

## 身份、存储与回退

跨客户端只读访问采用非沙盒分发。Release 使用 Hardened Runtime。应用不要求辅助功能、完全磁盘访问或浏览器权限。Debug 的视图验收只抓取本进程指定的窗口，不采集桌面、音频和真实账户。

| 目标 | 标识 |
| --- | --- |
| Release | `io.github.js-banana.neko` |
| Debug | `io.github.js-banana.neko.dev` |
| 测试 | `io.github.js-banana.neko.tests` |
| 更新助手 | 宿主标识加 `.updater` |

支持目录为 `~/Library/Application Support/<bundle-id>/`，偏好域及钥匙串服务按包标识隔离。从 0.3.1 起，安装包中的文件名为 `Neko.app`。应用标识沿用 0.3.0，存储位置不随文件名变化。

1. [首次迁移](../Core/LegacyMigration.swift)只对正式 Neko 标识执行。将 `app.tokenscope.mac` 的未设置偏好和缺少的账户配置复制过来，保留目标已有值。仅缺失的状态栏快照会写入。每份 Cursor 文件独立校验，部分失败不阻止其他文件，下次刷新重试。旧的 `usage-v1.sqlite` 和 `usage-v3.sqlite` 不会被改写。
2. `Cursor/*.scopeusage` 是导入数据。它和 `claude-limits.json`、`agy-limits.json` 都应保留。手动重建时先退出应用，只将 v4 索引和对应 WAL、SHM 一起移到别处。运行中需要备份时使用 SQLite 备份接口。
3. 偏好域的 `accounts.v1` 保存名称、类型、目标地址和待迁移标记。`connections.v1` 保存别名、暂停与移除状态、置顶和周期显示选择，以及防止切号沿用旧设置的脱敏标识。`monitor.v1` 保存菜单栏和系统采样偏好。主动查询结果只在内存中保留。
4. API 密钥服务为 `<bundle-id>.api`，账户键与 HTTPS 地址绑定。实际迁移凭据前同时检查宿主和钥匙串服务标识。仅在用户确认后复制对应的旧密钥，不覆盖新密钥，不删除旧密钥。移除账户时先删除密钥，失败则保留配置和重试入口。
5. 回退时退出 Neko，打开旧版并恢复原状态栏命令。Neko 上新增的导入和配置不会自动同步回旧版。回退前请保留原版应用和支持目录。

## 构建与复核

需要完整 Xcode 和 Python 3.9 以上版本。首次构建拉取 [Zstandard 1.6.0](https://github.com/meta/zstd/releases/tag/v1.6.0)，版本由 [Package.resolved](../Neko.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) 锁定。打包器校验 Sparkle 官方发行包后嵌入更新助手。第三方许可随应用提供。

| 命令 | 用途 |
| --- | --- |
| `make run` | 运行独立身份的开发版。只读本机用量，使用自己的索引 |
| `make previews` | 用合成数据渲染浅深色、默认和最小窗口、额度档位、异常状态及菜单栏。关窗后分别从后台发送跨日、调时和时区通知，核对日期刷新及窗口重开 |
| `make motion` | 开发版先跟随系统偏好（`standard`），再强制减弱动效（`reduced`），不改变系统设置。系统已开启「减弱动态效果」时两次都减弱。macOS 26 以上在窗口被遮挡时可录制应用自己的窗口或弹层视图（`view-`）。状态项被遮挡或不在本进程可录窗口中时，录制提交给菜单栏的模板图（`artwork-`）。两种回放都不能验证系统合成效果 |
| `make measure` | 用合成用量和真实整机计数对照详情、关闭、仅常驻、弹层及收起后的开销。测试进程按全宽菜单栏和可用详情运行，测弹层时由脚本控制关闭。每段首尾核对主窗口、弹层和采样需求，状态不符则停止。记录窗口可见性，并向本进程的委托模拟屏幕和系统休眠顺序，核对采样停用及恢复基线 |
| `NEKO_MEASURE=resident make measure` | 关闭开发版窗口，每分钟记录一次常驻进程开销，持续一小时 |
| `make format` / `make lint` | 用当前 Xcode 的 swift-format 格式化或检查 |
| `make test` | 离线 Swift Testing，默认跳过临时钥匙串及上游价目表比对 |
| `TEST_RUNNER_NEKO_TEST_KEYCHAIN=1 make test` | 在隔离服务中验证随机临时密钥，测试不连接服务商 |
| `make prices` | 只下载 OpenAI 和 Anthropic 的公开价格表并比对标准文本价格，不改应用数据 |
| `make check` | 格式、Swift 测试、通用 Release、DMG 挂载与 ZIP 对照、发布清单与校验和、验签及更新测试 |
| `make check DIST=dist/候选目录` | 将产物写入独立目录，保留其他版本 |

预览和录屏的输出位置见命令末行。最小外框按 868 × 590 pt 验收，SwiftUI 按实际安全区换算最小内容高度。预览会检查四个页面的默认和最小外框、关窗驻留及重新打开状态。开发版仍须用真实窗口验证鼠标、键盘、可访问性、CSV 和导入。远程 CI、实体 Intel 设备、最低系统运行、真实登录和线上更新须各自验证。

### 在 Apple Silicon 上补测 Intel 架构

已安装 Rosetta 的 Mac 可从独立构建目录运行 x86_64 测试。检查结果中的架构，确认测试确实在转译进程中运行。这项检查只覆盖转译路径。物理 Intel 机仍需另测。

```sh
xcodebuild -scheme Neko -configuration Debug -derivedDataPath .build/Intel \
  -disableAutomaticPackageResolution -destination 'generic/platform=macOS' \
  ONLY_ACTIVE_ARCH=NO ARCHS=x86_64 build-for-testing
xcodebuild test-without-building -xctestrun .build/Intel/Build/Products/Neko_*-x86_64.xctestrun \
  -destination 'platform=macOS,arch=x86_64'
```
