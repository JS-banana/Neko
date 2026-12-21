import SwiftUI

struct MenuPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.nekoReduceMotion) private var reduceMotion
    let maxHeight: CGFloat
    let show: (Page) -> Void
    @State private var contentHeight: CGFloat = 0
    @State private var expanded = false

    var body: some View {
        let rows = app.connections.filter { $0.visibleInPopover(at: app.now) }
        let pinned = rows.first { $0.id == app.accounts.display.pinned }
        let others = rows.filter { $0.id != pinned?.id }
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: Layout.medium) {
                    if app.preferences.enabled && !app.preferences.panel.isEmpty {
                        PanelSystem(monitor: app.monitor, metrics: app.preferences.panel) { show(.system) }
                    }
                    if let pinned { connection(pinned, pinned: true) }
                    if let first = others.first { connection(first, pinned: false) }
                    if app.accounts.loadFailed {
                        Button("无法读取账户配置", systemImage: "exclamationmark.triangle") { show(.limits) }
                            .buttonStyle(.link)
                    } else if app.connections.isEmpty {
                        Button("连接服务", systemImage: "plus") {
                            show(.limits)
                            app.connecting = true
                        }
                        .buttonStyle(.borderless).help("连接服务  ⌘N")
                    }
                    today
                    ForEach(others.dropFirst()) { row in connection(row, pinned: false) }
                }
                .padding(.horizontal, Layout.medium).padding(.bottom, Layout.regular)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    contentHeight = $0
                }
            }
            .frame(height: min(maxHeight - 52, contentHeight > 0 ? contentHeight : 540))
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: Layout.menuWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(.canvas))
    }

    private var header: some View {
        @Bindable var app = app
        return HStack(spacing: Layout.small) {
            Menu {
                Button("设置…", systemImage: "gearshape") { show(.settings) }.keyboardShortcut(",")
                Button("额度") {
                    app.selectedAccount = nil; show(.limits)
                }
                Button("系统状态") { show(.system) }
                Divider()
                Picker("用量指标", selection: $app.selection.metric) {
                    ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("显示 Token 构成", isOn: $expanded)
            } label: {
                Text("Neko").font(.system(size: 17, weight: .bold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Neko 设置与更多").help("设置与更多")
            if app.updates.updateAvailable {
                Button("查看新版本", systemImage: "arrow.down.circle.fill") { app.updates.check() }
                    .buttonStyle(.borderless).labelStyle(.iconOnly)
                    .foregroundStyle(Color.accentColor).disabled(!app.updates.canCheck).help("查看 Neko 新版本")
            }
            Spacer()
            HStack(spacing: Layout.small) {
                Button("打开用量总览", systemImage: "chart.line.uptrend.xyaxis") {
                    app.selection.showToday(for: nil)
                    show(.overview)
                }
                .help("打开用量总览")
                ScanButton()
                Button("退出 Neko", systemImage: "power") { NSApp.terminate(nil) }
                    .keyboardShortcut("q").help("退出 Neko  ⌘Q")
            }
            .labelStyle(.iconOnly).buttonStyle(PanelActionStyle())
        }
        .padding(.horizontal, Layout.regular)
        .frame(height: 52)
    }

    private func connection(_ row: Connection, pinned: Bool) -> some View {
        Button {
            app.selectedAccount = row.id
            show(.limits)
        } label: {
            Surface(inset: Layout.regular) {
                AccountSummary(
                    row: row, now: app.now, pinned: pinned, compact: true,
                    error: app.accounts.errors[row.id], busy: app.accounts.loading.contains(row.id))
            }
        }
        .buttonStyle(PressFeedback(corner: Layout.corner))
        .help("查看 \(row.title) 额度")
    }

    private var today: some View {
        let items = app.snapshot.days.filter { Calendar.current.isDate($0.day, inSameDayAs: app.now) }
        let groups = Dictionary(grouping: items, by: \.agent).mapValues(\.totalUsage)
        let usage = items.totalUsage
        let metric = app.selection.metric
        let agents = groups.keys.filter { groups[$0]?.requests ?? 0 > 0 }.sorted {
            let a = metric.value(groups[$0]!), b = metric.value(groups[$1]!)
            return a == b ? $0.rawValue < $1.rawValue : a > b
        }
        return Surface(inset: Layout.regular) {
            VStack(alignment: .leading, spacing: Layout.medium) {
                Button {
                    app.selection.showToday(for: nil)
                    show(.overview)
                } label: {
                    VStack(alignment: .leading, spacing: Layout.small) {
                        HStack {
                            Text("今日用量").font(Layout.label).foregroundStyle(Color(.muted))
                            Spacer()
                            if app.scanError != nil || app.snapshot.incomplete {
                                Label("部分记录未更新", systemImage: "exclamationmark.triangle")
                                    .font(Layout.detail).foregroundStyle(Color(.inkLow))
                            } else if usage.requests > 0 {
                                Text("Token  ·  USD 折算").font(Layout.detail).foregroundStyle(Color(.muted))
                            }
                        }
                        if usage.requests > 0 {
                            HStack(alignment: .lastTextBaseline) {
                                Text(Format.tokens(usage.tokens.total)).font(
                                    metric == .tokens ? Layout.menuHero : Layout.menuStat)
                                Spacer(minLength: Layout.small)
                                Text(Format.cost(usage)).font(metric == .cost ? Layout.menuHero : Layout.menuStat)
                            }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
                        } else {
                            if app.scanError != nil || app.snapshot.incomplete {
                                Text("请查看本地数据来源").foregroundStyle(Color(.muted))
                            } else {
                                Text(app.isScanning ? "正在读取用量…" : "今天还没有用量记录").foregroundStyle(Color(.muted))
                            }
                        }
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看今日用量")
                if expanded && usage.requests > 0 {
                    TokenComposition(tokens: usage.tokens, compact: true)
                }
                if !agents.isEmpty {
                    Divider()
                    VStack(spacing: Layout.tiny) {
                        ForEach(agents) { agent in
                            if let total = groups[agent] {
                                Button {
                                    app.selection.showToday(for: agent)
                                    show(.overview)
                                } label: {
                                    HStack(spacing: Layout.small) {
                                        AgentMark(agent: agent, size: Layout.compactSymbol)
                                        Text(agent.title).fontWeight(.medium)
                                        Spacer(minLength: Layout.tiny)
                                        Text(metric == .cost ? Format.cost(total) : Format.tokens(total.tokens.total))
                                            .font(Layout.value).monospacedDigit().foregroundStyle(Color(.muted))
                                    }
                                    .lineLimit(1).minimumScaleFactor(0.85)
                                    .frame(minHeight: Layout.section).contentShape(Rectangle())
                                }
                                .buttonStyle(PressFeedback())
                                .help("查看 \(agent.title) 今日用量")
                            }
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : Layout.ease, value: expanded)
        }
    }
}

private struct PanelActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 28, height: 28)
            .background {
                Circle().fill(Color(.surface))
                    .shadow(color: .black.opacity(0.06), radius: 1.5, y: 0.5)
            }
            .overlay {
                Circle().fill(.primary.opacity(configuration.isPressed ? 0.12 : hovering && enabled ? 0.06 : 0))
            }
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .opacity(enabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : Layout.press, value: hovering)
            .animation(reduceMotion ? nil : Layout.press, value: configuration.isPressed)
    }
}

private struct PanelSystem: View {
    let monitor: SystemMonitor
    let metrics: [SystemMetric]
    let open: () -> Void

    var body: some View {
        let sample = monitor.latest
        Surface(inset: Layout.medium) {
            HStack(spacing: Layout.small) {
                ForEach(metrics, id: \.self) { metric in
                    if metric != metrics.first { Divider().frame(height: 52) }
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: Layout.tiny) {
                            Text(metric.title).font(Layout.label).foregroundStyle(Color(.muted))
                            switch metric {
                            case .cpu:
                                Text(
                                    sample?.cpu.map { $0.formatted(.number.precision(.fractionLength(0))) + "%" }
                                        ?? "采样中"
                                )
                                .font(Layout.heading)
                                SystemGraph(monitor: monitor, metric: .cpu, compact: true).frame(height: 13)
                            case .memory:
                                let total = Format.gigabytes(monitor.totalMemory)
                                if let used = sample?.memory {
                                    Text(Format.gigabytes(used) + " GB").font(Layout.heading)
                                } else {
                                    Text("采样中").font(Layout.label)
                                }
                                Text("共 \(total) GB" + (sample?.pressure.map { " · " + Format.pressure($0) } ?? ""))
                                    .font(.system(size: 11)).foregroundStyle(Color(.muted)).lineLimit(2)
                            case .network:
                                if let up = sample?.upload, let down = sample?.download {
                                    Text("↑ " + Format.speed(up)).accessibilityLabel("上传 " + Format.speed(up))
                                    Text("↓ " + Format.speed(down)).accessibilityLabel("下载 " + Format.speed(down))
                                } else {
                                    Text(sample?.offline == true ? "未连接" : "采样中")
                                }
                            }
                        }
                        .font(Layout.label).monospacedDigit().lineLimit(1).minimumScaleFactor(0.88)
                        .frame(
                            minWidth: metric == .memory ? 110 : metric == .network ? 86 : 60, maxWidth: .infinity,
                            minHeight: 58, alignment: .topLeading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedback()).help("查看\(metric.title)趋势")
                }
            }
        }
    }
}
