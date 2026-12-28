import SwiftUI
import UniformTypeIdentifiers

struct SettingsPage: View {
    private enum MenuChoice: Hashable {
        case account(String), tokens, cost, off
    }

    @Environment(AppModel.self) private var app
    @State private var showsNotices = false

    var body: some View {
        @Bindable var app = app
        @Bindable var updates = app.updates
        @Bindable var sharing = app.sharePreferences
        let activeConnections = app.connections.filter { !$0.paused }
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.inset) {
                group(L10n.text("菜单栏")) {
                    HStack(spacing: Layout.regular) {
                        MenuPreview().frame(maxWidth: 360)
                        Spacer()
                        Button("恢复默认") {
                            let defaultID =
                                activeConnections.first(where: { $0.id == "codex" })?.id
                                ?? activeConnections.first?.id
                            app.preferences.restoreBar(defaultAccountID: defaultID)
                            if !app.accounts.loadFailed { app.accounts.display.quotaStyle = .bars }
                        }
                        .help("恢复黑猫、默认服务额度、网络上下行和分段条样式")
                    }.padding(.vertical, Layout.medium)
                    if app.compactedBySystem {
                        Label("菜单栏空间不足，部分读数已收起。按住 ⌘ 拖动黑猫可调整位置。", systemImage: "menubar.rectangle")
                            .font(Layout.detail).foregroundStyle(Color(.muted)).padding(.bottom, Layout.medium)
                    }
                    Divider()
                    HStack {
                        icon("gauge.with.dots.needle.67percent")
                        Text("菜单栏主读数")
                        Spacer()
                        Picker("菜单栏主读数", selection: menuChoiceBinding) {
                            ForEach(activeConnections) { row in
                                Text(row.title).tag(MenuChoice.account(row.id))
                            }
                            if let activeID = app.preferences.activeMenuAccountID,
                                !activeConnections.contains(where: { $0.id == activeID })
                            {
                                Text(activeID == "codex" ? "Codex" : activeID).tag(MenuChoice.account(activeID))
                            }
                            if !activeConnections.isEmpty || app.preferences.activeMenuAccountID != nil {
                                Divider()
                            }
                            Text("今日 Token").tag(MenuChoice.tokens)
                            Text("今日估算费用").tag(MenuChoice.cost)
                            Divider()
                            Text("不显示").tag(MenuChoice.off)
                        }
                        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                    }.frame(minHeight: 46).disabled(app.preferences.iconOnly)
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("app.badge")
                        SwitchRow(L10n.text("显示服务图标"), isOn: $app.preferences.showMenuIcon)
                    }
                    .frame(minHeight: 46)
                    .disabled(app.preferences.iconOnly || app.preferences.menuMode != .account)
                    .help("在菜单栏读数前显示对应服务的图标")
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("arrow.left.and.right")
                        Text("菜单栏间距")
                        Spacer()
                        Segments(values: MenuSpacing.allCases, selection: $app.preferences.menuSpacing, height: 30) {
                            tier in
                            Text(tier.title)
                        }
                        .frame(width: 224)
                    }
                    .frame(minHeight: 46)
                    .disabled(app.preferences.iconOnly)
                    .help("调整菜单栏图标、读数和系统采样之间的空隙")
                    Divider().padding(.leading, 28)
                    destination(L10n.text("系统采样"), detail: metricDescription, symbol: "waveform.path.ecg") {
                        app.showSystemSettings = true
                    }
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("menubar.rectangle")
                        SwitchRow(L10n.text("仅显示图标"), isOn: $app.preferences.iconOnly)
                    }.frame(minHeight: 46)
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("dock.rectangle")
                        SwitchRow(L10n.text("在 Dock 中显示"), isOn: $app.preferences.showInDock)
                    }.frame(minHeight: 46).help("关闭主窗口后仍保留 Dock 图标")
                }
                group(L10n.text("数据与额度")) {
                    destination(L10n.text("本机用量"), detail: scanDescription, symbol: "folder") {
                        app.showUsageSources = true
                    }
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("arrow.clockwise")
                        Text("联网额度刷新")
                        Spacer()
                        Picker("联网额度刷新", selection: $app.quotaInterval) {
                            ForEach([1, 3, 5, 10, 15], id: \.self) { minutes in
                                Text(
                                    minutes == AppModel.defaultQuotaInterval
                                        ? L10n.text("每 \(minutes) 分钟（默认）")
                                        : L10n.text("每 \(minutes) 分钟")
                                ).tag(minutes)
                            }
                            if app.quotaInterval == 30 || app.quotaInterval == 60 {
                                Text(L10n.text("每 \(app.quotaInterval) 分钟（原设置）")).tag(app.quotaInterval)
                            }
                            Text("手动").tag(0)
                        }
                        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                    }.frame(minHeight: 46).help("仅定时查询菜单栏常驻服务额度。打开弹层或额度页时按需查询，1 分钟内复用缓存。手动模式不自动查询。")
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("chart.bar")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("额度样式")
                            Text("用于额度页和弹层")
                                .font(Layout.detail)
                                .foregroundStyle(Color(.muted))
                        }
                        Spacer()
                        quotaStyles
                    }.frame(minHeight: 54)
                    Divider().padding(.leading, 28)
                    destination(
                        L10n.text("额度显示"), detail: L10n.text("账户与周期"), symbol: "gauge.with.dots.needle.67percent",
                        trailing: "arrow.up.right"
                    ) {
                        app.selectedAccount = nil
                        app.page = .limits
                    }
                }
                group(L10n.text("分享小票")) {
                    HStack {
                        ShareReceiptGlyph().frame(width: Layout.symbol).foregroundStyle(Color(.muted))
                        SwitchRow(L10n.text("跳过打印动画"), isOn: $sharing.skipPrintAnimation)
                    }
                    .frame(minHeight: 46)
                    .help("直接打开分享面板。开启系统减少动态效果时始终跳过动画。")
                }
                group(L10n.text("通用")) {
                    HStack {
                        icon("globe")
                        Text("语言")
                        Spacer()
                        Picker("语言", selection: $app.language) {
                            ForEach(AppLanguage.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                    }.frame(minHeight: 46)
                    if app.language.requiresRestart() {
                        HStack(spacing: Layout.small) {
                            Text("重新打开 Neko 后生效。")
                                .font(Layout.detail).foregroundStyle(Color(.muted))
                            Spacer(minLength: 0)
                            Button("退出 Neko") { NSApp.terminate(nil) }
                                .buttonStyle(.link)
                                .font(Layout.detail)
                        }
                        .padding(.leading, 28)
                        .padding(.bottom, Layout.medium)
                    }
                }
                group(L10n.text("软件更新")) {
                    HStack(spacing: Layout.medium) {
                        Image(.nekoCat).renderingMode(.template).accessibilityHidden(true)
                        Text("Neko").font(Layout.heading)
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                            .font(Layout.detail).monospacedDigit().foregroundStyle(Color(.muted))
                        Spacer()
                        if updates.available {
                            if let checked = updates.lastCheck {
                                Text(L10n.text("上次检查 \(Format.observed(checked, now: app.now))"))
                                    .font(Layout.detail).monospacedDigit().foregroundStyle(Color(.muted))
                            }
                            Button {
                                updates.check()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressFeedback())
                            .accessibilityLabel(updates.checkTitle)
                            .help(updates.checkTitle)
                            .disabled(!updates.canCheck)
                        } else {
                            Text("开发版不检查更新").font(Layout.detail).foregroundStyle(Color(.muted))
                        }
                    }.frame(minHeight: 60)
                    if updates.available {
                        Divider()
                        SwitchRow(L10n.text("自动检查更新"), isOn: $updates.automatic).frame(minHeight: 44)
                        Divider()
                        SwitchRow(L10n.text("自动下载并安装更新"), isOn: $updates.install)
                            .disabled(!updates.automatic).frame(minHeight: 44)
                        if let error = updates.error {
                            Label(error, systemImage: "arrow.down.circle")
                                .foregroundStyle(Color(.muted)).padding(.bottom, Layout.medium)
                        }
                        Text("通过 GitHub 获取签名清单，不上传用量。开启自动安装后，退出 Neko 时安装已验证的更新。")
                            .font(Layout.detail).foregroundStyle(Color(.muted)).padding(.bottom, Layout.regular)
                    }
                }
                Button("第三方许可") { showsNotices = true }.buttonStyle(.link)
            }
            .frame(maxWidth: Layout.maxDetail).padding(Layout.inset).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .sheet(isPresented: $showsNotices) {
            VStack(alignment: .leading, spacing: Layout.regular) {
                Text("第三方许可").font(.title2.bold())
                ScrollView {
                    if let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
                        let text = try? String(contentsOf: url, encoding: .utf8)
                    {
                        Text(text).font(.callout.monospaced()).textSelection(.enabled)
                    }
                }
                .scrollIndicators(.never)
                HStack {
                    Spacer(); Button("完成") { showsNotices = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(Layout.section).frame(width: 590, height: 480)
        }
    }

    private var menuChoiceBinding: Binding<MenuChoice> {
        Binding(
            get: {
                switch app.preferences.menuMode {
                case .account:
                    guard let id = app.preferences.menuAccountID else { return .off }
                    return .account(id)
                case .tokens: return .tokens
                case .cost: return .cost
                case .off: return .off
                }
            },
            set: { choice in
                switch choice {
                case .account(let id): app.preferences.setMenuAccount(id)
                case .tokens: app.preferences.setMenuMode(.tokens)
                case .cost: app.preferences.setMenuMode(.cost)
                case .off: app.preferences.setMenuAccount(nil)
                }
            }
        )
    }

    private var metricDescription: String {
        let settings = app.preferences
        if !settings.enabled { return L10n.text("已关闭") }
        if settings.iconOnly || settings.bar.isEmpty { return L10n.text("选择显示的读数") }
        return L10n.list(settings.bar.map { $0 == .network ? L10n.text("网络上下行") : $0.title })
    }

    private var quotaStyles: some View {
        let display = app.accounts.display
        let legacy = display.quotaStyle == nil && display.options.values.contains { $0.style != .bars }
        let styles = QuotaStyle.allCases.map(Optional.some)
        return HStack {
            if legacy { Text("沿用各账户设置").font(Layout.detail).foregroundStyle(Color(.muted)) }
            Segments(
                values: styles,
                selection: Binding(
                    get: { legacy ? nil : display.quotaStyle ?? .bars },
                    set: { app.accounts.display.quotaStyle = $0 }
                ), height: 32
            ) { style in
                Group {
                    switch style {
                    case .bars: QuotaTrack(ratio: 0.68).frame(width: 44, height: 9)
                    case .ring:
                        ZStack {
                            Circle().stroke(Color.accentColor.opacity(0.22), lineWidth: 2.5)
                            Circle().trim(from: 0, to: 0.68)
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 14, height: 14)
                    case .number: Text("68%").font(Layout.value)
                    case nil: EmptyView()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(style?.title ?? "")
                .help(style?.title ?? "")
            }.frame(width: 216)
        }.disabled(app.accounts.loadFailed)
    }

    private var scanDescription: String {
        if app.isScanning { return L10n.text("正在扫描…") }
        if app.scanError != nil || app.snapshot.incomplete { return L10n.text("检查来源") }
        if let date = app.snapshot.scannedAt { return L10n.text("\(Format.clock(date)) 已扫描") }
        return L10n.text("来源与导入")
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Layout.medium) {
            SectionTitle(title: title)
            Surface(inset: 0) {
                VStack(alignment: .leading, spacing: 0) { content() }.padding(.horizontal, Layout.large)
            }
        }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).frame(width: Layout.symbol).foregroundStyle(Color(.muted)).accessibilityHidden(true)
    }

    private func destination(
        _ title: String, detail: String, symbol: String? = nil, trailing: String = "chevron.right",
        open: @escaping () -> Void
    ) -> some View {
        Button(action: open) {
            HStack(spacing: Layout.small) {
                if let symbol { icon(symbol) }
                Text(title)
                Spacer()
                Text(detail).monospacedDigit().foregroundStyle(Color(.muted))
                Image(systemName: trailing).font(.caption).foregroundStyle(Color(.muted))
            }
            .padding(.horizontal, Layout.medium)
            .frame(minHeight: 38).contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback())
        .padding(.horizontal, -Layout.medium).padding(.vertical, Layout.tiny)
    }
}

struct MonitorSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Layout.large) {
                Text("系统采样与显示").font(Layout.heading)
                MenuPreview()
                    .opacity(app.preferences.enabled ? 1 : 0.45)
                Surface(inset: Layout.medium) {
                    VStack(alignment: .leading, spacing: Layout.medium) {
                        VStack(alignment: .leading, spacing: Layout.tiny) {
                            SwitchRow(L10n.text("启用系统采样"), isOn: $app.preferences.enabled)
                            Text("仅读取整机 CPU、内存和物理网络接口。最近 60 秒的读数保留在内存中，关闭后停止采样。")
                                .font(Layout.detail).foregroundStyle(Color(.muted))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Divider()
                        SwitchRow(L10n.text("缩短菜单栏速率单位"), isOn: $app.preferences.compact)
                            .disabled(
                                !app.preferences.enabled || !app.preferences.bar.contains(.network)
                                    || app.preferences.iconOnly)
                    }
                }
                HStack(alignment: .top, spacing: Layout.large) {
                    metrics(L10n.text("菜单栏"), selection: $app.preferences.bar).disabled(app.preferences.iconOnly)
                    metrics(L10n.text("弹层"), selection: $app.preferences.panel)
                }.disabled(!app.preferences.enabled)
                if app.preferences.iconOnly {
                    Text("菜单栏当前仅显示黑猫。在设置里关闭“仅显示图标”可恢复常驻读数。")
                        .font(Layout.detail).foregroundStyle(Color(.muted))
                }
            }
            .padding(Layout.section)
            Divider()
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Layout.section)
            .padding(.vertical, Layout.regular)
        }
        .frame(width: 530)
        .background(Color(.canvas))
    }

    private func metrics(_ title: String, selection: Binding<[SystemMetric]>) -> some View {
        VStack(alignment: .leading, spacing: Layout.small) {
            Text(title).font(Layout.label).foregroundStyle(Color(.muted))
            Surface(inset: Layout.medium) {
                VStack(alignment: .leading, spacing: Layout.medium) {
                    ForEach(SystemMetric.allCases, id: \.self) { metric in
                        Toggle(
                            metric.title,
                            isOn: Binding(
                                get: { selection.wrappedValue.contains(metric) },
                                set: { enabled in
                                    let current = Set(selection.wrappedValue)
                                    selection.wrappedValue = SystemMetric.allCases.filter { item in
                                        item == metric ? enabled : current.contains(item)
                                    }
                                }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(L10n.text("\(title)显示\(metric.title)"))
                        .frame(minHeight: Layout.section, alignment: .leading)
                    }
                }
            }
        }
    }
}

private extension SourceStatus {
    var issue: String? {
        if !accessible { return L10n.text("无法读取目录，请检查权限") }
        guard failed > 0 || skippedLines > 0 else { return nil }
        return L10n.joinClauses([
            failed > 0 ? L10n.text("\(failed) 个文件读取失败") : "",
            skippedLines > 0 ? L10n.text("跳过 \(skippedLines) 行") : "",
        ])
    }
}

struct UsageSources: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var importStatus: String?
    @State private var reading = false

    private var orderedAgents: [Agent] {
        let sources = app.snapshot.sources
        return Agent.allCases.sorted { sources[$0]?.incomplete == true && sources[$1]?.incomplete != true }
    }

    private var cursorImport: some View {
        Section("Cursor 用量") {
            HStack {
                Text("从 Cursor 的用量页导出 CSV 或 JSON，导入后可与其他客户端一起查看。")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(reading ? L10n.text("正在读取…") : L10n.text("导入用量…")) { importing = true }
                    .disabled(reading)
            }
            if let importStatus { Text(importStatus).font(.callout).textSelection(.enabled) }
            Text("仅保留时间、模型、Token 和费用，按用量记录去重。不会登录 Cursor。")
                .font(.caption).foregroundStyle(Color(.muted))
        }
    }

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            HStack {
                Text("本机用量").font(Layout.heading)
                Spacer()
            }
            .padding(.horizontal, Layout.large)
            .padding(.vertical, Layout.regular)
            Form {
                Section {
                    Picker("本机刷新", selection: $app.interval) {
                        Text("智能刷新").tag(-1)
                        Text("每分钟").tag(1)
                        Text("每 5 分钟").tag(5)
                        Text("每 15 分钟").tag(15)
                        Text("手动").tag(0)
                    }
                    if app.interval == -1 {
                        Text(
                            app.watchingFailed
                                ? L10n.text("暂时无法监听文件，已改为每 5 分钟核对一次。")
                                : L10n.text("日志变化后合并刷新，每 30 分钟完整核对一次。")
                        )
                        .font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                    HStack {
                        ScanStatus()
                        Button("刷新本机用量") { app.refresh() }.disabled(app.isScanning)
                    }
                }
                Section {
                    ForEach(orderedAgents) { agent in
                        let source = app.snapshot.sources[agent] ?? SourceStatus()
                        let count =
                            source.files > 0
                            ? L10n.text("\(source.files) 个文件")
                            : (app.isScanning ? L10n.text("正在查找…") : L10n.text("未找到记录"))
                        let detail =
                            source.issue ?? source.latest.map { L10n.text("最近活动 \(Format.observed($0, now: app.now))") }
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: Layout.tiny) {
                                if source.accessible { Text(count).monospacedDigit() }
                                if let detail {
                                    Text(detail).font(.caption).monospacedDigit()
                                        .foregroundStyle(source.incomplete ? Color(.inkClay) : Color(.muted))
                                }
                            }
                        } label: {
                            HStack(spacing: Layout.medium) {
                                AgentMark(agent: agent)
                                VStack(alignment: .leading, spacing: Layout.tiny) {
                                    Text(agent.title)
                                    Text(agent.location).font(.caption.monospaced()).foregroundStyle(Color(.muted))
                                        .lineLimit(2).truncationMode(.middle).help(agent.location)
                                }
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(agent.title)
                        .accessibilityValue(
                            L10n.joinClauses([source.accessible ? count : "", detail ?? ""])
                        )
                        .accessibilityHint(agent.location)
                    }
                    if let duration = app.lastScan {
                        Text(
                            L10n.text(
                                "上次扫描用时 \(duration.formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 2)).locale(L10n.locale)))"
                            )
                        ).monospacedDigit().foregroundStyle(Color(.muted))
                    }
                } header: {
                    Text("本机数据来源")
                } footer: {
                    Text("仅在本机统计。索引不保存对话正文、文件路径或登录凭证。")
                }

                cursorImport

                Section("统计口径") {
                    Text("总 Token = 非缓存输入 + 普通输出 + 缓存读取 + 缓存写入 + 推理。推理已从输出中扣除。")
                    Text(
                        "费用优先采用日志金额。其余按本机缓存的价目表（OpenRouter 与 models.dev）估算，缺价时使用内置单价。更新价目表只重算已收录的记录。订阅费用和服务商账单请以官方记录为准。"
                    )
                    LabeledContent("模型价目表") {
                        HStack(spacing: Layout.medium) {
                            if let catalog = app.pricingCatalog {
                                Text(
                                    L10n.text("远程 · \(catalog.entries.count) 个模型 · \(Format.clock(catalog.fetchedAt))")
                                )
                                .foregroundStyle(Color(.muted)).monospacedDigit()
                            } else {
                                Text("内置兜底 · \(RateCard.builtinRevision)")
                                    .foregroundStyle(Color(.muted)).monospacedDigit()
                            }
                            Button(app.isSyncingPricing ? L10n.text("更新中…") : L10n.text("更新价目表")) {
                                app.syncPricingCatalog(force: true)
                            }
                            .disabled(app.isSyncingPricing)
                        }
                    }
                    if let syncError = app.pricingSyncError {
                        Text(syncError).font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                    Text("按本机时区归日，优先使用响应时间。仅有会话累计值的来源按最后活动日显示，未提供费用时不推算长上下文单价。")
                }
            }.formStyle(.grouped)
                .scrollIndicators(.never)
            Divider()
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Layout.large)
            .padding(.vertical, Layout.regular)
        }.frame(width: 610, height: 520)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .json]) { result in
                let url: URL
                switch result {
                case .success(let selected):
                    url = selected
                case .failure(let error):
                    if (error as? CocoaError)?.code == .userCancelled { return }
                    importStatus = L10n.text("无法打开文件，请重新选择。")
                    return
                }
                importStatus = nil
                reading = true
                Task {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer {
                        if scoped { url.stopAccessingSecurityScopedResource() }
                        reading = false
                    }
                    do {
                        let count = try await app.importCursor(url)
                        if app.scanError != nil || app.snapshot.sources[.cursor]?.incomplete == true {
                            importStatus = L10n.text("已保存导入文件，但未能完整更新索引。请检查来源后刷新本机用量。")
                        } else {
                            importStatus = L10n.text("已读取 \(count) 条用量，重复记录只统计一次。")
                        }
                    } catch {
                        importStatus = L10n.text("导入失败，请使用 Cursor 导出的完整用量 CSV 或 JSON（不超过 64 MB）。原有记录已保留。")
                    }
                }
            }
    }
}
