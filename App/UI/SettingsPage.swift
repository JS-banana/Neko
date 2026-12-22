import SwiftUI
import UniformTypeIdentifiers

struct SettingsPage: View {
    @Environment(AppModel.self) private var app
    @State private var showsNotices = false

    var body: some View {
        @Bindable var app = app
        @Bindable var updates = app.updates
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.inset) {
                group("菜单栏") {
                    HStack(spacing: Layout.regular) {
                        MenuPreview().frame(maxWidth: 360)
                        Spacer()
                        Button("恢复默认") {
                            app.preferences.restoreBar()
                            if !app.accounts.loadFailed { app.accounts.display.quotaStyle = .bars }
                        }
                        .help("恢复黑猫、Codex 周剩余、网络上下行和分段条样式")
                    }.padding(.vertical, Layout.medium)
                    if app.compactedBySystem {
                        Label("菜单栏空间不足，部分读数已收起。按住 ⌘ 拖动黑猫可调整位置。", systemImage: "menubar.rectangle")
                            .font(Layout.detail).foregroundStyle(Color(.muted)).padding(.bottom, Layout.medium)
                    }
                    Divider()
                    HStack {
                        icon("gauge.with.dots.needle.67percent")
                        Text("常驻用量")
                        Spacer()
                        Picker("常驻用量", selection: $app.preferences.menuMode) {
                            ForEach(MenuMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                        }
                        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                    }.frame(minHeight: 46).disabled(app.preferences.iconOnly)
                    Divider().padding(.leading, 28)
                    destination("系统采样", detail: metricDescription, symbol: "waveform.path.ecg") {
                        app.showSystemSettings = true
                    }
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("chart.bar")
                        Text("额度样式")
                        Spacer()
                        quotaStyles
                    }.frame(minHeight: 46)
                        .help("用于菜单栏弹层和额度页")
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("menubar.rectangle")
                        SwitchRow("仅显示图标", isOn: $app.preferences.iconOnly)
                    }.frame(minHeight: 46)
                    Divider().padding(.leading, 28)
                    HStack {
                        icon("dock.rectangle")
                        SwitchRow("在 Dock 中显示", isOn: $app.preferences.showInDock)
                    }.frame(minHeight: 46).help("关闭主窗口后仍保留 Dock 图标")
                }
                group("数据与额度") {
                    destination("本机用量", detail: scanDescription) { app.showUsageSources = true }
                    Divider()
                    HStack {
                        Text("联网额度刷新")
                        Spacer()
                        Picker("联网额度刷新", selection: $app.quotaInterval) {
                            ForEach([1, 3, 5, 10, 15], id: \.self) { minutes in
                                let suffix = minutes == AppModel.defaultQuotaInterval ? "（默认）" : ""
                                Text("每 \(minutes) 分钟\(suffix)").tag(minutes)
                            }
                            if app.quotaInterval == 30 || app.quotaInterval == 60 {
                                Text("每 \(app.quotaInterval) 分钟（原设置）").tag(app.quotaInterval)
                            }
                            Text("手动").tag(0)
                        }.labelsHidden().fixedSize()
                    }.frame(minHeight: 46).help("仅定时查询菜单栏常驻额度。打开弹层或额度页时按需查询，1 分钟内复用缓存。手动模式不自动查询。")
                    Divider()
                    destination("额度显示", detail: "账户与周期") {
                        app.selectedAccount = nil
                        app.page = .limits
                    }
                }
                group("软件更新") {
                    HStack(spacing: Layout.medium) {
                        Image(.nekoCat).renderingMode(.template).accessibilityHidden(true)
                        Text("Neko").font(Layout.heading)
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                        Spacer()
                        if updates.available {
                            if let checked = updates.lastCheck {
                                Text("上次检查 " + Format.observed(checked, now: app.now))
                                    .font(Layout.detail).foregroundStyle(Color(.muted))
                            }
                            Button(updates.checkTitle, systemImage: "arrow.clockwise") { updates.check() }
                                .buttonStyle(.borderless).labelStyle(.iconOnly).help(updates.checkTitle)
                                .disabled(!updates.canCheck)
                        } else {
                            Text("开发版不检查更新").font(Layout.detail).foregroundStyle(Color(.muted))
                        }
                    }.frame(minHeight: 60)
                    if updates.available {
                        Divider()
                        SwitchRow("自动检查更新", isOn: $updates.automatic).frame(minHeight: 44)
                        Divider()
                        SwitchRow("自动下载并安装更新", isOn: $updates.install)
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
                HStack {
                    Spacer(); Button("完成") { showsNotices = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(Layout.section).frame(width: 590, height: 480)
        }
    }

    private var metricDescription: String {
        let settings = app.preferences
        if !settings.enabled { return "已关闭" }
        if settings.iconOnly || settings.bar.isEmpty { return "选择读数与顺序" }
        return settings.bar.map { $0 == .network ? "网络上下行" : $0.title }.joined(separator: "、")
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
                        Circle().trim(from: 0, to: 0.68)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: 14, height: 14)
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
        if app.isScanning { return "正在扫描…" }
        if app.scanError != nil || app.snapshot.incomplete { return "检查来源" }
        if let date = app.snapshot.scannedAt { return Format.clock(date) + " 已扫描" }
        return "来源与导入"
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

    private func destination(_ title: String, detail: String, symbol: String? = nil, open: @escaping () -> Void)
        -> some View
    {
        Button(action: open) {
            HStack(spacing: Layout.small) {
                if let symbol { icon(symbol) }
                Text(title)
                Spacer()
                Text(detail).foregroundStyle(Color(.muted))
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color(.muted))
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
        VStack(alignment: .leading, spacing: Layout.large) {
            HStack {
                Text("系统采样与显示").font(Layout.heading)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            SwitchRow("启用系统采样", isOn: $app.preferences.enabled)
            Text("仅读取整机 CPU、内存和物理网络接口。最近 60 秒的读数保留在内存中，关闭后停止采样。")
                .font(Layout.detail).foregroundStyle(Color(.muted))
            MenuPreview()
            HStack(alignment: .top, spacing: Layout.large) {
                metrics("菜单栏", selection: $app.preferences.bar).disabled(app.preferences.iconOnly)
                metrics("弹层", selection: $app.preferences.panel)
            }.disabled(!app.preferences.enabled)
            if app.preferences.iconOnly {
                Text("菜单栏当前仅显示黑猫。在设置里关闭“仅显示图标”可恢复常驻读数。")
                    .font(Layout.detail).foregroundStyle(Color(.muted))
            }
            SwitchRow("缩短菜单栏速率单位", isOn: $app.preferences.compact)
                .disabled(
                    !app.preferences.enabled || !app.preferences.bar.contains(.network) || app.preferences.iconOnly)
        }
        .padding(Layout.section).frame(width: 530)
        .background(Color(.canvas))
    }

    private func metrics(_ title: String, selection: Binding<[SystemMetric]>) -> some View {
        let ordered = selection.wrappedValue
        let all = ordered + SystemMetric.allCases.filter { !ordered.contains($0) }
        return VStack(alignment: .leading, spacing: Layout.small) {
            Text(title).font(Layout.label).foregroundStyle(Color(.muted))
            Surface(inset: Layout.medium) {
                VStack(spacing: Layout.medium) {
                    ForEach(all, id: \.self) { metric in
                        HStack(spacing: Layout.small) {
                            Toggle(
                                metric.title,
                                isOn: Binding(
                                    get: { selection.wrappedValue.contains(metric) },
                                    set: { enabled in
                                        if enabled {
                                            selection.wrappedValue.append(metric)
                                        } else {
                                            selection.wrappedValue.removeAll { $0 == metric }
                                        }
                                    }
                                )
                            )
                            .toggleStyle(.checkbox)
                            .accessibilityLabel(title + "显示" + metric.title)
                            Spacer()
                            if let index = ordered.firstIndex(of: metric) {
                                ForEach([-1, 1], id: \.self) { step in
                                    let up = step < 0
                                    let name = (up ? "上移" : "下移") + metric.title
                                    Button(name, systemImage: up ? "chevron.up" : "chevron.down") {
                                        var values = selection.wrappedValue
                                        guard let current = values.firstIndex(of: metric),
                                            values.indices.contains(current + step)
                                        else { return }
                                        values.swapAt(current, current + step)
                                        selection.wrappedValue = values
                                    }
                                    .disabled(!ordered.indices.contains(index + step))
                                    .buttonStyle(.borderless).labelStyle(.iconOnly).help(name)
                                }
                            }
                        }.frame(minHeight: Layout.section)
                    }
                }
            }
        }
    }
}

private extension SourceStatus {
    var issue: String? {
        if !accessible { return "无法读取目录，请检查权限" }
        guard failed > 0 || skippedLines > 0 else { return nil }
        return [
            failed > 0 ? "\(failed) 个文件读取失败" : nil,
            skippedLines > 0 ? "跳过 \(skippedLines) 行" : nil,
        ].compactMap { $0 }.joined(separator: "，")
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
                Button(reading ? "正在读取…" : "导入用量…") { importing = true }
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
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(Layout.large)
            Form {
                Section {
                    Picker("本地刷新", selection: $app.interval) {
                        Text("智能刷新").tag(-1)
                        Text("每分钟").tag(1)
                        Text("每 5 分钟").tag(5)
                        Text("每 15 分钟").tag(15)
                        Text("手动").tag(0)
                    }
                    if app.interval == -1 {
                        Text(app.watchingFailed ? "暂时无法监听文件，已改为每 5 分钟核对一次。" : "日志变化后合并刷新，每 30 分钟完整核对一次。")
                            .font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                    HStack {
                        ScanStatus()
                        Button("刷新本地用量") { app.refresh() }.disabled(app.isScanning)
                    }
                }
                if app.page == .settings { cursorImport }
                Section {
                    ForEach(orderedAgents) { agent in
                        let source = app.snapshot.sources[agent] ?? SourceStatus()
                        let count =
                            source.files > 0 ? "\(source.files.formatted()) 个文件" : (app.isScanning ? "正在查找…" : "未找到记录")
                        let detail = source.issue ?? source.latest.map { "最近活动  " + Format.observed($0, now: app.now) }
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: Layout.tiny) {
                                if source.accessible { Text(count) }
                                if let detail {
                                    Text(detail).font(.caption)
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
                            [source.accessible ? count : nil, detail].compactMap { $0 }.joined(separator: "，")
                        )
                        .accessibilityHint(agent.location)
                    }
                    if let duration = app.lastScan {
                        Text(
                            "上次扫描用时 \(duration.formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 2))))"
                        ).foregroundStyle(Color(.muted))
                    }
                } header: {
                    Text("本地数据来源")
                } footer: {
                    Text("仅在本机统计。索引不保存对话正文、文件路径或登录凭证。")
                }

                if app.page != .settings { cursorImport }

                Section("统计口径") {
                    Text("总 Token = 非缓存输入 + 普通输出 + 缓存读取 + 缓存写入 + 推理。推理已从输出中扣除。")
                    Text("费用优先采用日志中记录的美元金额，否则按内置公开单价估算。未定价的请求只计 Token。订阅费用和服务商账单请以官方记录为准。")
                    LabeledContent("内置价目表", value: RateCard.revision)
                    Text("按本机时区归日，优先使用响应时间。仅有会话累计值的来源按最后活动日显示，未提供费用时不推算长上下文单价。")
                }
            }.formStyle(.grouped)
        }.frame(width: 610, height: 498)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .json]) { result in
                guard case let .success(url) = result else { importStatus = "无法打开文件，请重新选择。"; return }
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
                            importStatus = "已保存导入文件，但未能完整更新索引。请检查来源后刷新本地用量。"
                        } else {
                            importStatus = "已读取 \(count.formatted()) 条用量，重复记录只统计一次。"
                        }
                    } catch {
                        importStatus = "导入失败，请使用 Cursor 导出的完整用量 CSV 或 JSON（不超过 64 MB）。原有记录已保留。"
                    }
                }
            }
    }
}
