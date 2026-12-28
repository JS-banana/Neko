import Charts
import SwiftUI

private struct ScrollEdge: Equatable {
    var canScrollUp = false
    var canScrollDown = false
}

struct MenuPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveringTitle = false
    let maxHeight: CGFloat
    let show: (Page) -> Void
    let shareToday: () -> Void
    @State private var contentHeight: CGFloat?
    @State private var todayExpanded = true
    @State private var scrollEdge = ScrollEdge()

    var body: some View {
        let rows = app.connections.filter { $0.visibleInPopover(at: app.now) }
        let metrics = app.preferences.enabled ? app.preferences.panel : []
        let items = app.todayRows.filter { $0.usage.requests > 0 }
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: Layout.medium) {
                    if !metrics.isEmpty {
                        PanelSystem(monitor: app.monitor, metrics: metrics) { show(.system) }
                    }
                    if !rows.isEmpty {
                        PanelCard(inset: Layout.tiny) {
                            VStack(spacing: 0) {
                                ForEach(rows) { row in
                                    if row.id != rows.first?.id { Divider().padding(.horizontal, Layout.medium) }
                                    connection(row)
                                }
                            }
                        }
                    }
                    today(items)
                    PanelWeek(
                        report: Report(
                            days: app.snapshot.days, period: .week, agent: nil, focus: nil, now: app.now),
                        show: show)
                }
                .padding(.horizontal, Layout.medium)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    contentHeight = $0 > 0 ? $0 + Layout.regular : 0
                }
                .padding(.bottom, Layout.regular)
            }
            .onScrollGeometryChange(for: ScrollEdge.self) { geo in
                ScrollEdge(
                    canScrollUp: geo.contentOffset.y + geo.contentInsets.top > 4,
                    canScrollDown: geo.contentSize.height > geo.containerSize.height + 4
                        && geo.contentOffset.y + geo.containerSize.height < geo.contentSize.height - 4)
            } action: { _, next in
                scrollEdge = next
            }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [.black.opacity(scrollEdge.canScrollUp ? 0 : 1), .black],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: scrollEdge.canScrollUp ? 12 : 0)
                    Color.black
                    LinearGradient(
                        colors: [.black, .black.opacity(scrollEdge.canScrollDown ? 0 : 1)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: scrollEdge.canScrollDown ? 18 : 0)
                }
            }
            .frame(height: min(maxHeight - 52, contentHeight ?? 540))
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: Layout.menuWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            // Limit how much a dark wallpaper can dim the light appearance.
            let solid = opaque || contrast == .increased
            Color(.canvas).opacity(solid ? 1 : scheme == .light ? 0.90 : 0.66)
                .overlay(Color.accentColor.opacity(scheme == .light ? 0.045 : 0))
        }
    }

    private var header: some View {
        HStack(spacing: Layout.small) {
            Button {
                show(app.page)
            } label: {
                HStack(spacing: Layout.tiny) {
                    Text("Neko").font(Layout.row)
                    Image(systemName: "arrow.up.right.square").font(Layout.label)
                }
                .padding(.horizontal, Layout.small).frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback(hover: false))
            .foregroundStyle(.primary.opacity(hoveringTitle || contrast == .increased ? 1 : 0.82))
            .onHover { hoveringTitle = $0 }
            .padding(.leading, -Layout.small)
            .accessibilityLabel("打开 Neko").help(L10n.text("打开 Neko · \(app.page.title)"))
            if app.accounts.loadFailed {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .foregroundStyle(Color(.muted)).accessibilityLabel("无法读取账户配置").help("无法读取账户配置")
            }
            if app.updates.updateAvailable {
                Button("查看新版本", systemImage: "arrow.down.circle.fill") { app.updates.check() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(PanelActionStyle(tint: Color.accentColor))
                    .disabled(!app.updates.canCheck).help("查看 Neko 新版本")
            }
            Spacer()
            HStack(spacing: Layout.small) {
                Button("打开用量总览", systemImage: "chart.line.uptrend.xyaxis") {
                    app.selection.showToday(for: nil)
                    show(.overview)
                }
                .help("打开用量总览")
                ScanButton().keyboardShortcut("r")
                Button("退出 Neko", systemImage: "power") { NSApp.terminate(nil) }
                    .keyboardShortcut("q").help("退出 Neko  ⌘Q")
            }
            .labelStyle(.iconOnly).buttonStyle(PanelActionStyle())
        }
        .padding(.horizontal, Layout.regular)
        .frame(height: 52)
    }

    private func connection(_ row: Connection) -> some View {
        Button {
            app.selectedAccount = row.id
            show(.limits)
        } label: {
            AccountSummary(
                row: row, now: app.now, compact: true,
                error: app.accounts.errors[row.id], busy: app.accounts.loading.contains(row.id)
            )
            .padding(Layout.medium)
        }
        .buttonStyle(PressFeedback(hover: false))
        .help("查看 \(row.title) 额度")
    }

    private func today(_ items: [DailyUsage]) -> some View {
        let clients = Dictionary(grouping: items, by: \.agent)
        let groups = clients.mapValues(\.totalUsage)
        let usage = items.totalUsage
        let agents = groups.keys.sorted {
            let a = groups[$0]!.tokens.total, b = groups[$1]!.tokens.total
            return a == b ? $0.rawValue < $1.rawValue : a > b
        }
        return PanelCard {
            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack(spacing: Layout.small) {
                    Button {
                        app.selection.showToday(for: nil)
                        show(.overview)
                    } label: {
                        HStack(spacing: Layout.small) {
                            Text("今天").font(Layout.row)
                            Text(Format.date(app.now)).font(Layout.detail).foregroundStyle(Color(.muted))
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(.muted)).accessibilityHidden(true)
                            Spacer()
                        }
                        .padding(.horizontal, Layout.small)
                        .frame(minHeight: Layout.section)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedback(corner: 6, hover: false))
                    .padding(.leading, -Layout.small)
                    .help("查看今天的用量")
                    if !items.isEmpty || app.todayReady {
                        Button {
                            shareToday()
                        } label: {
                            ShareReceiptGlyph()
                                .foregroundStyle(Color(.muted))
                                .frame(width: Layout.section, height: Layout.section)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFeedback(corner: 6, hover: false))
                        .disabled(!app.canShare)
                        .help("分享今天全部客户端的用量小票")
                        .accessibilityLabel("分享今日用量小票")
                    }
                    PanelDisclosure(title: L10n.text("今天"), expanded: $todayExpanded)
                }
                if !items.isEmpty || app.todayReady {
                    Button {
                        app.selection.showToday(for: nil)
                        show(.overview)
                    } label: {
                        HStack(alignment: .lastTextBaseline, spacing: Layout.small) {
                            VStack(alignment: .leading, spacing: Layout.tiny) {
                                Text(Format.tokens(usage.tokens.total)).font(Layout.menuHero)
                                Text("总 Token").font(Layout.label).foregroundStyle(Color(.muted))
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: Layout.tiny) {
                                Text(Format.cost(usage)).font(Layout.menuStat)
                                Text(Format.costTitle(usage)).font(Layout.label).foregroundStyle(Color(.muted))
                            }
                        }
                        .lineLimit(1).minimumScaleFactor(0.68)
                        .padding(.horizontal, Layout.small)
                        .padding(.vertical, Layout.tiny)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedback(corner: 8, hover: false))
                    .padding(.horizontal, -Layout.small)
                    .help("查看今天的用量")
                }
                if !app.todayReady {
                    if app.isScanning {
                        Text("正在扫描…").font(Layout.detail).foregroundStyle(Color(.muted))
                    } else {
                        Button {
                            app.showUsageSources = true
                            show(.overview)
                        } label: {
                            Label("用量可能不完整，检查本机来源", systemImage: "folder.badge.questionmark")
                                .font(Layout.detail)
                                .foregroundStyle(Color(.inkLow))
                                .padding(.horizontal, Layout.small)
                                .frame(minHeight: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFeedback(corner: 6, hover: false))
                        .padding(.leading, -Layout.small)
                    }
                }
                if todayExpanded && !items.isEmpty {
                    TokenComposition(tokens: usage.tokens, compact: true)
                    Divider()
                    VStack(spacing: Layout.small) {
                        ForEach(agents) { agent in
                            if let total = groups[agent], let rows = clients[agent] {
                                Button {
                                    app.selection.showToday(for: agent)
                                    show(.overview)
                                } label: {
                                    VStack(spacing: Layout.tiny) {
                                        HStack(spacing: Layout.small) {
                                            AgentMark(agent: agent, size: Layout.compactSymbol)
                                            Text(agent.title).fontWeight(.medium)
                                            Spacer(minLength: Layout.tiny)
                                            Text(Format.tokens(total.tokens.total) + " · " + Format.cost(total))
                                                .foregroundStyle(Color(.muted)).font(Layout.label).monospacedDigit()
                                        }
                                        let models = Dictionary(grouping: rows, by: \.model).mapValues(\.totalUsage)
                                        ForEach(Metric.tokens.orderedModels(models), id: \.self) { name in
                                            if let usage = models[name] {
                                                let displayName = L10n.modelName(name)
                                                HStack(spacing: Layout.small) {
                                                    ModelMark(model: name, size: 12)
                                                    Text(displayName).font(.system(size: 11, design: .monospaced))
                                                        .truncationMode(.middle).help(displayName)
                                                    Spacer(minLength: Layout.tiny)
                                                    Text(Format.tokens(usage.tokens.total))
                                                        .font(Layout.detail).monospacedDigit().fixedSize()
                                                }
                                                .padding(.leading, Layout.section).foregroundStyle(Color(.muted))
                                            }
                                        }
                                    }
                                    .padding(.vertical, Layout.tiny).padding(.horizontal, Layout.small)
                                    .lineLimit(1).minimumScaleFactor(0.92).contentShape(Rectangle())
                                }
                                .buttonStyle(PressFeedback(hover: false)).padding(.horizontal, -Layout.small)
                                .help("查看 \(agent.title) 今日用量")
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct PanelCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var inset: CGFloat = Layout.regular
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Layout.menuCorner)
        let solid = opaque || contrast == .increased
        content
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(Color(.surface).opacity(solid ? 1 : 0.96))
                    .overlay(shape.fill(.white.opacity(scheme == .dark ? 0.035 : 0)))
                    .shadow(color: .black.opacity(0.055), radius: Layout.tiny, y: 2)
            }
            .overlay {
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.38 : 0.085), lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
    }
}

private struct PanelDisclosure: View {
    let title: String
    @Binding var expanded: Bool
    @Environment(\.nekoReduceMotion) private var reduceMotion

    var body: some View {
        let action = expanded ? L10n.text("收起 \(title)") : L10n.text("展开 \(title)")
        Button {
            withAnimation(reduceMotion ? nil : Layout.ease) { expanded.toggle() }
        } label: {
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(Layout.label).foregroundStyle(Color(.muted))
                .frame(width: Layout.section, height: Layout.section).contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback(hover: false)).accessibilityLabel(action).help(action)
    }
}

private struct PanelWeek: View {
    @Environment(AppModel.self) private var app
    let report: Report
    let show: (Page) -> Void
    @State private var expanded = true
    @State private var hover: Int?

    var body: some View {
        @Bindable var app = app
        return PanelCard {
            VStack(alignment: .leading, spacing: Layout.small) {
                HStack(spacing: Layout.small) {
                    Text("最近 7 天").font(Layout.row).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Picker("趋势指标", selection: $app.menuMetric) {
                        ForEach(Metric.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                    .font(Layout.label).foregroundStyle(Color(.muted))
                    PanelDisclosure(title: L10n.text("最近 7 天"), expanded: $expanded)
                }
                if expanded {
                    if report.total.requests == 0 {
                        Text(
                            app.todayReady
                                ? L10n.text("最近 7 天暂无用量")
                                : app.isScanning ? L10n.text("正在扫描…") : L10n.text("请检查本机来源")
                        )
                        .font(Layout.detail).foregroundStyle(Color(.muted))
                    } else {
                        plot
                    }
                }
            }
            .onChange(of: expanded) { hover = nil }
            .onChange(of: report.today) { hover = nil }
        }
    }

    private var plot: some View {
        let metric = app.menuMetric
        let days = report.points
        let usage = days.map(\.usage)
        let peak = days.indices.max { metric.value(usage[$0]) < metric.value(usage[$1]) }
        let maximum = peak.map { metric.value(usage[$0]) } ?? 0
        let ink = Color(.inkTeal)
        let highlighted = hover ?? (maximum > 0 ? peak : nil)
        return Chart {
            ForEach(days.indices, id: \.self) { i in
                let x = PlottableValue.value(L10n.text("日期"), Double(i))
                let y = PlottableValue.value(metric.title, metric.value(usage[i]))
                AreaMark(x: x, y: y, stacking: .unstacked)
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [ink.opacity(0.22), ink.opacity(0.015)], startPoint: .top, endPoint: .bottom
                        ))
                LineMark(x: x, y: y)
                    .interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2)).foregroundStyle(ink)
                PointMark(x: x, y: y)
                    .symbolSize(i == highlighted ? 50 : days[i].day == report.today ? 32 : 12)
                    .foregroundStyle(ink)
                    .annotation(
                        position: .top, spacing: 3, overflowResolution: .init(x: .fit(to: .plot), y: .disabled)
                    ) {
                        if i == highlighted {
                            let count = usage[i].tokens.total
                            let cost = Format.cost(usage[i])
                            Text(
                                hover == nil
                                    ? (metric == .cost ? cost : Format.tokens(count))
                                    : "\(Format.tokensWithUnit(count)) · \(cost)"
                            )
                            .font(Layout.label).monospacedDigit().lineLimit(1).fixedSize()
                            .padding(.horizontal, Layout.tiny)
                            .background(Color(.surface).opacity(hover == nil ? 0 : 0.96), in: Capsule())
                        }
                    }
            }
        }
        .chartXScale(domain: -0.5...(Double(days.count) - 0.5))
        .chartYScale(domain: 0...(maximum > 0 ? maximum : 1))
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .frame(height: 72)
        .padding(.top, Layout.section)
        .padding(.bottom, Layout.section)
        .accessibilityHidden(true)
        .overlay {
            HStack(spacing: 0) {
                ForEach(days.indices, id: \.self) { i in
                    let day = days[i].day
                    let today = day == report.today
                    Button {
                        app.selection.showWeekDay(day, metric: metric)
                        show(.overview)
                    } label: {
                        Text(today ? L10n.text("今天") : Format.shortDate(day))
                            .font(today ? Layout.label : Layout.detail).monospacedDigit()
                            .foregroundStyle(today || hover == i ? Color.primary : Color(.muted))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hover = i } else if hover == i { hover = nil }
                    }
                    .accessibilityLabel(Format.date(day))
                    .accessibilityValue(L10n.text("\(usage[i].tokens.total) Token，\(Format.cost(usage[i]))"))
                    .accessibilityHint("打开当天的用量明细")
                }
            }
        }
    }
}

private struct PanelActionStyle: ButtonStyle {
    var tint: Color = .primary
    @Environment(\.isEnabled) private var enabled
    @Environment(\.nekoReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background {
                Circle().fill(Color(.surface))
                    .shadow(color: .black.opacity(0.06), radius: 1.5, y: 0.5)
            }
            .overlay {
                Circle().fill(.primary.opacity(configuration.isPressed ? 0.12 : 0))
            }
            .contentShape(Circle())
            .opacity(enabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : Layout.press, value: configuration.isPressed)
    }
}

private struct PanelSystem: View {
    let monitor: SystemMonitor
    let metrics: [SystemMetric]
    let open: () -> Void

    var body: some View {
        let readings = metrics.compactMap {
            MenuReading($0, sample: monitor.statusSample, hasShownNetwork: monitor.hasShownNetwork)
        }
        if !readings.isEmpty {
            PanelCard(inset: Layout.medium) {
                HStack(spacing: Layout.small) {
                    ForEach(readings) { reading in
                        let metric = reading.id
                        if metric != readings.first?.id { Divider().frame(height: 52) }
                        Button(action: open) {
                            HStack(spacing: Layout.small) {
                                VStack(alignment: .leading, spacing: Layout.tiny) {
                                    Label(metric.title, systemImage: metric.symbol)
                                        .font(Layout.label).foregroundStyle(Color(.muted))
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
                                        Text("↑ " + Format.speed(up)).accessibilityLabel(
                                            L10n.text("上传 \(Format.speed(up))"))
                                        Text("↓ " + Format.speed(down)).accessibilityLabel(
                                            L10n.text("下载 \(Format.speed(down))"))
                                    case .networkGap(let state):
                                        Image(systemName: state.symbol)
                                            .font(Layout.heading).foregroundStyle(Color(.muted))
                                            .frame(height: 32).accessibilityLabel(state.title)
                                    }
                                }
                                .frame(minWidth: metric == .network ? 86 : nil, alignment: .leading)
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
                        .buttonStyle(PressFeedback(hover: false)).help(help(reading))
                    }
                }
            }
        }
    }

    private func help(_ reading: MenuReading) -> String {
        switch reading {
        case .memory(_, let pressure?): L10n.text("内存\(Format.pressure(pressure))，查看趋势")
        case .networkGap(let state): state.title
        default: L10n.text("查看 \(reading.id.title) 趋势")
        }
    }
}
