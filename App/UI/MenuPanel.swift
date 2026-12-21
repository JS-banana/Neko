import SwiftUI

struct MenuPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.nekoReduceMotion) private var reduceMotion
    let maxHeight: CGFloat
    let show: (Page) -> Void
    @State private var contentHeight: CGFloat?
    @State private var expanded = false

    var body: some View {
        let rows = app.connections.filter { $0.visibleInPopover(at: app.now) }
        let pinned = rows.first { $0.id == app.accounts.display.pinned }
        let others = rows.filter { $0.id != pinned?.id }
        let metrics = app.preferences.enabled ? app.preferences.panel : []
        let calendar = Calendar.current
        let items = app.snapshot.days.filter {
            calendar.isDate($0.day, inSameDayAs: app.now) && $0.usage.requests > 0
        }
        VStack(spacing: 0) {
            header
            if !metrics.isEmpty || !rows.isEmpty || !items.isEmpty {
                ScrollView {
                    VStack(spacing: Layout.medium) {
                        if !metrics.isEmpty {
                            PanelSystem(monitor: app.monitor, metrics: metrics) { show(.system) }
                        }
                        if let pinned { connection(pinned, pinned: true) }
                        if let first = others.first { connection(first, pinned: false) }
                        if !items.isEmpty { today(items) }
                        ForEach(others.dropFirst()) { row in connection(row, pinned: false) }
                    }
                    .padding(.horizontal, Layout.medium)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        contentHeight = $0 > 0 ? $0 + Layout.regular : 0
                    }
                    .padding(.bottom, Layout.regular)
                }
                .frame(height: min(maxHeight - 52, contentHeight ?? 540))
                .scrollBounceBehavior(.basedOnSize)
            }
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
            if app.accounts.loadFailed {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Color(.inkLow)).accessibilityLabel("无法读取账户配置").help("无法读取账户配置")
            }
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

    private func today(_ items: [DailyUsage]) -> some View {
        let groups = Dictionary(grouping: items, by: \.agent).mapValues(\.totalUsage)
        let usage = items.totalUsage
        let metric = usage.hasPrice ? app.selection.metric : .tokens
        let agents = groups.keys.filter { metric == .tokens || groups[$0]?.hasPrice == true }.sorted {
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
                        HStack(spacing: Layout.tiny) {
                            Text("今日用量").font(Layout.label).foregroundStyle(Color(.muted))
                            if app.scanError != nil || app.snapshot.incomplete {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(Color(.inkLow)).accessibilityLabel("部分记录未更新")
                            }
                        }
                        HStack(alignment: .lastTextBaseline, spacing: Layout.small) {
                            Image(systemName: "square.stack.3d.up")
                                .font(Layout.heading).foregroundStyle(Color(.muted)).accessibilityHidden(true)
                            Text(Format.tokens(usage.tokens.total))
                                .font(metric == .tokens ? Layout.menuHero : Layout.menuStat)
                                .accessibilityLabel("\(usage.tokens.total.formatted()) Token")
                            Spacer(minLength: 0)
                            if usage.hasPrice {
                                Text(Format.cost(usage)).font(metric == .cost ? Layout.menuHero : Layout.menuStat)
                                    .accessibilityLabel("美元折算 \(Format.cost(usage))")
                            }
                        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(usage.hasPrice ? "查看今日 Token 用量与美元折算" : "查看今日 Token 用量")
                if expanded {
                    TokenComposition(tokens: usage.tokens, compact: true)
                }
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
        let readings = metrics.compactMap { MenuReading($0, sample: monitor.latest) }
        if !readings.isEmpty {
            Surface(inset: Layout.medium) {
                HStack(spacing: Layout.small) {
                    ForEach(readings) { reading in
                        let metric = reading.id
                        if metric != readings.first?.id { Divider().frame(height: 52) }
                        Button(action: open) {
                            HStack(spacing: Layout.small) {
                                VStack(alignment: .leading, spacing: Layout.tiny) {
                                    HStack(spacing: Layout.tiny) {
                                        Image(systemName: metric.symbol).accessibilityLabel(metric.title)
                                        if case .memory(_, let pressure?) = reading, pressure != .normal {
                                            Image(systemName: "exclamationmark.circle.fill")
                                                .foregroundStyle(Color(.inkLow)).accessibilityLabel(
                                                    Format.pressure(pressure))
                                        }
                                    }.font(Layout.row).foregroundStyle(Color(.muted))
                                    switch reading {
                                    case .cpu(let cpu):
                                        Text(cpu.formatted(.number.precision(.fractionLength(0))) + "%").font(
                                            Layout.heading)
                                        SystemGraph(monitor: monitor, metric: .cpu, compact: true).frame(height: 13)
                                    case .memory(let used, _):
                                        let total = Format.gigabytes(monitor.totalMemory)
                                        HStack(alignment: .lastTextBaseline, spacing: Layout.tiny) {
                                            Text(Format.gigabytes(used)).font(Layout.heading)
                                            Text("/ \(total) GB").font(Layout.detail).foregroundStyle(Color(.muted))
                                        }.accessibilityElement(children: .ignore)
                                            .accessibilityLabel("已用 \(Format.gigabytes(used)) GB，共 \(total) GB")
                                        SystemGraph(monitor: monitor, metric: .memory, compact: true).frame(height: 13)
                                    case .network(let up, let down):
                                        Text("↑ " + Format.speed(up)).accessibilityLabel("上传 " + Format.speed(up))
                                        Text("↓ " + Format.speed(down)).accessibilityLabel("下载 " + Format.speed(down))
                                    }
                                }
                                if readings.count == 1, metric == .network {
                                    SystemGraph(monitor: monitor, metric: .network, compact: true).frame(height: 42)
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
}
