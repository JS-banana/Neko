import SwiftUI

struct Overview: View {
    @Environment(AppModel.self) private var app
    let report: Report
    @State private var chooseDates = false

    var body: some View {
        @Bindable var app = app
        let usage = report.total
        let days = app.selection.activity(in: app.snapshot.days, now: report.today)
        let trend = Report(
            days: app.snapshot.days, period: app.selection.trendPeriod, agent: app.selection.client,
            focus: nil, now: report.today)
        let composition =
            app.selection.compositionPeriod == trend.period
            ? trend.total
            : Report(
                days: app.snapshot.days, period: app.selection.compositionPeriod, agent: app.selection.client,
                focus: nil, now: report.today
            ).total
        VStack(alignment: .leading, spacing: Layout.inset) {
            VStack(alignment: .leading, spacing: Layout.regular) {
                if report.selection != report.today...report.today {
                    let today = app.todayRows.filter { app.selection.client == nil || $0.agent == app.selection.client }
                        .totalUsage
                    Button {
                        app.selection.selectPeriod(.today)
                    } label: {
                        HStack(spacing: Layout.medium) {
                            Text("今天").font(Layout.row)
                            if today.requests > 0 || app.todayReady {
                                Text(L10n.text("\(Format.tokens(today.tokens.total)) Token"))
                                Text(Format.cost(today))
                            } else {
                                Text(app.isScanning ? L10n.text("正在扫描…") : L10n.text("待检查来源"))
                            }
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .font(Layout.label).monospacedDigit().foregroundStyle(Color(.muted))
                        .padding(.horizontal, Layout.small)
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedback(corner: 6))
                    .padding(.leading, -Layout.small)
                    .help("查看今天的用量，保留客户端筛选")
                }
                HStack(spacing: Layout.medium) {
                    dateControls
                    Spacer(minLength: Layout.tiny)
                    clientFilter
                    Segments(values: Metric.allCases, selection: $app.selection.metric) { Text($0.title) }
                        .frame(width: Layout.selectorWidth)
                    Button {
                        app.openShare()
                    } label: {
                        ShareReceiptGlyph()
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressFeedback())
                    .disabled(!app.canShare)
                    .help("分享当前用量小票  ⇧⌘S")
                    .accessibilityLabel("分享当前用量小票")
                }
                HStack(spacing: Layout.section) {
                    VStack(alignment: .leading, spacing: Layout.small) {
                        primaryReading
                        if let change = report.relativeChange(app.selection.metric) {
                            let single = report.selection.lowerBound == report.selection.upperBound
                            let sign = change > 0 ? "+" : (change < 0 ? "−" : "")
                            let delta = sign + Format.percent(abs(change))
                            let text =
                                single
                                ? (report.selection.lowerBound == report.today
                                    ? L10n.text("较昨日 \(delta)") : L10n.text("较前一天 \(delta)"))
                                : L10n.text("较上一周期 \(delta)")
                            Text(text)
                                .font(Layout.label).foregroundStyle(Color(.muted)).monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !report.agents.isEmpty {
                        TrendCard(report: report)
                            .containerRelativeFrame(.horizontal) { width, _ in min(248, width * 0.28) }
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Layout.section) {
                        secondaryReading
                        statistics
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: Layout.small) {
                        secondaryReading
                        HStack(spacing: Layout.regular) { statistics }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack {
                    SectionTitle(
                        title: L10n.text("用量明细"), detail: app.selection.client == nil ? nil : L10n.text("按模型"))
                    Spacer()
                    if app.selection.client == nil {
                        Segments(values: [false, true], selection: $app.selection.byModel) { value in
                            Text(value ? L10n.text("模型") : L10n.text("客户端"))
                        }.frame(width: 160)
                    }
                }
                if usage.requests > 0 {
                    Breakdown(report: report, metric: app.selection.metric, client: app.selection.client)
                } else {
                    ContentUnavailableView {
                        Label(
                            usage.failures > 0 ? L10n.text("只有零用量失败记录") : L10n.text("这段时间没有用量记录"),
                            systemImage: "calendar")
                    } actions: {
                        if app.selection.client != nil {
                            Button("清除客户端筛选") { app.selection.client = nil }
                        } else if report.period == .all && app.selection.focus == nil {
                            Button("查看数据来源") { app.page = .settings }
                        } else {
                            Button("查看全部记录") { app.selection.selectPeriod(.all) }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack(spacing: Layout.medium) {
                    SectionTitle(title: L10n.text("用量趋势"))
                    Spacer()
                    periodPicker(
                        L10n.text("趋势范围"), selection: $app.selection.trendPeriod, choices: [.week, .month, .all])
                }
                TrendCard(report: trend, detailed: true)
            }
            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack {
                    SectionTitle(title: L10n.text("Token 构成"))
                    Spacer()
                    periodPicker(
                        L10n.text("构成范围"), selection: $app.selection.compositionPeriod, choices: Period.presets)
                }
                Surface {
                    if composition.requests > 0 {
                        TokenComposition(tokens: composition.tokens)
                    } else {
                        Text("这段时间没有用量记录").foregroundStyle(Color(.muted))
                    }
                }
            }
            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack {
                    SectionTitle(
                        title: L10n.text("年度活动"),
                        detail: L10n.text("过去 365 天 · \(days.count) 个活跃日"))
                    Spacer()
                    Segments(values: Metric.allCases, selection: $app.selection.metric) { Text($0.title) }
                        .frame(width: Layout.selectorWidth)
                }
                ActivityPage(days: days)
            }.id("activity")
        }
    }

    private func periodPicker(_ title: String, selection: Binding<Period>, choices: [Period]) -> some View {
        Picker(title, selection: selection) {
            ForEach(choices) { period in Text(period.title).tag(period) }
        }
        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
    }

    private var clientFilter: some View {
        @Bindable var app = app
        return Picker("筛选客户端", selection: $app.selection.client) {
            Text("全部客户端").tag(Agent?.none)
            Divider()
            ForEach(app.availableClients) { agent in Text(agent.title).tag(Optional(agent)) }
        }
        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
        .help("筛选客户端")
    }

    private var dateControls: some View {
        let dates = report.selection
        let single = dates.lowerBound == dates.upperBound
        return HStack(spacing: Layout.small) {
            Menu {
                ForEach(Period.presets) { period in
                    Button {
                        app.selection.selectPeriod(period)
                    } label: {
                        if period == report.period && app.selection.focus == nil {
                            Label(period.title, systemImage: "checkmark")
                        } else {
                            Text(period.title)
                        }
                    }
                }
                Divider()
                Button("自定日期…", systemImage: "calendar") { chooseDates = true }
            } label: {
                Text(
                    app.selection.focus != nil
                        ? (dates.lowerBound == report.today ? L10n.text("今天") : L10n.text("当日"))
                        : report.period.title
                )
                .font(.system(size: 13, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("选择总览、用量明细和导出的日期范围")
            .popover(isPresented: $chooseDates) {
                DateRangePicker(selection: dates, today: report.today) { range in
                    app.selection.selectPeriod(.custom(range))
                    chooseDates = false
                }
            }
            Text(single ? Format.date(dates.lowerBound, year: true) : Format.range(dates))
                .font(Layout.label).foregroundStyle(Color(.muted)).lineLimit(1)
        }
        .monospacedDigit()
        .frame(minHeight: Layout.section)
    }

    @ViewBuilder private var primaryReading: some View {
        let usage = report.total
        let token = Format.tokenReading(usage.tokens.total)
        if app.selection.metric == .cost {
            PricingButton(report: report, rows: report.rows, corner: Layout.tileCorner) {
                HStack(alignment: .firstTextBaseline, spacing: Layout.small) {
                    Text(Format.cost(usage)).font(Layout.hero)
                    if usage.hasPrice { Text("USD").font(Layout.heroUnit) }
                }
                .padding(.horizontal, Layout.small)
                .padding(.vertical, 2)
                .lineLimit(1).minimumScaleFactor(0.56)
                .accessibilityLabel(Format.cost(usage, missing: L10n.text("暂无报价")))
            }
            .padding(.leading, -Layout.small)
        } else {
            Button {
                app.selection.metric = .cost
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Layout.small) {
                    Text(token.number).font(Layout.hero)
                    Text(token.unit).font(Layout.heroUnit)
                }
                .padding(.horizontal, Layout.small)
                .padding(.vertical, 2)
                .lineLimit(1).minimumScaleFactor(0.65)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback(corner: Layout.tileCorner))
            .padding(.leading, -Layout.small)
            .help(L10n.text("\(usage.tokens.total) Token · 切换为费用"))
            .accessibilityLabel(L10n.text("\(usage.tokens.total) Token"))
            .accessibilityHint("切换为费用")
        }
    }

    @ViewBuilder private var secondaryReading: some View {
        let usage = report.total
        if app.selection.metric == .tokens {
            PricingButton(report: report, rows: report.rows, corner: 6) {
                stat(Format.costTitle(usage), Format.cost(usage))
                    .padding(.horizontal, Layout.small)
                    .frame(minHeight: 24)
            }
            .padding(.leading, -Layout.small)
        } else {
            Button {
                app.selection.metric = .tokens
            } label: {
                stat(Metric.tokens.title, Format.tokens(usage.tokens.total))
                    .padding(.horizontal, Layout.small)
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback(corner: 6))
            .padding(.leading, -Layout.small)
            .help("切换为 Token")
        }
    }

    @ViewBuilder private var statistics: some View {
        let usage = report.total
        stat(usage.aggregates > 0 ? L10n.text("有效记录") : L10n.text("请求"), usage.requests.formatted())
            .help("只计有用量的生成记录。汇总来源按记录计数。")
        if let ratio = usage.tokens.hitRate {
            stat(L10n.text("缓存命中率"), Format.percent(ratio)).help("缓存读取 ÷（非缓存输入 + 缓存读取 + 缓存写入）")
        }
    }

    private func stat(_ label: String, _ number: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Layout.small) {
            Text(label).font(Layout.label).foregroundStyle(Color(.muted))
            Text(number).font(Layout.value)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

struct TokenComposition: View {
    let tokens: Tokens
    var compact = false
    private var parts: [(String, Int, Color)] {
        let all: [(String, Int, Color)] = [
            (L10n.text("输入"), tokens.input, Color(.tokenInput)),
            (L10n.text("输出"), tokens.output, Color(.tokenOutput)),
            (L10n.text("缓存读取"), tokens.read, Color(.inkCache)),
            (L10n.text("缓存写入"), tokens.write, Color(.tokenCacheWrite)),
            (L10n.text("推理"), tokens.reasoning, Color(.tokenReasoning)),
        ]
        if compact && tokens.total > 0 {
            let nonZero = all.filter { $0.1 > 0 }
            if !nonZero.isEmpty { return nonZero }
        }
        return all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.medium) {
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(parts.indices, id: \.self) { index in
                        let part = parts[index]
                        let fraction = Double(part.1) / Double(max(1, tokens.total))
                        part.2.frame(width: geometry.size.width * fraction)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: compact ? Layout.track : Layout.medium)
            .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                if !compact {
                    HStack(spacing: Layout.medium) {
                        ForEach(parts.indices, id: \.self) { legend($0) }
                    }
                }
                LazyVGrid(
                    columns: [
                        .init(.adaptive(minimum: compact ? 125 : 175), spacing: Layout.medium, alignment: .leading)
                    ],
                    alignment: .leading, spacing: Layout.small
                ) {
                    ForEach(parts.indices, id: \.self) { legend($0) }
                }
            }
        }
    }

    private func legend(_ i: Int) -> some View {
        let (title, count, tint) = parts[i]
        let ratio = Double(count) / Double(max(tokens.total, 1))
        return HStack(spacing: Layout.small) {
            Circle().fill(tint).frame(width: Layout.small, height: Layout.small)
            Text(title).foregroundStyle(Color(.muted))
            Text(Format.tokens(count)).monospacedDigit().fontWeight(.medium)
            if !compact {
                Text(Format.percent(ratio)).foregroundStyle(Color(.muted)).monospacedDigit()
            }
        }
        .font(Layout.detail)
        .fixedSize()
        .help(L10n.text("\(title) · \(count) · 占全部 Token \(Format.percent(ratio))"))
        .accessibilityElement(children: .combine)
    }
}

private struct DateRangePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    let today: Date
    let apply: (ClosedRange<Date>) -> Void

    init(selection: ClosedRange<Date>, today: Date, apply: @escaping (ClosedRange<Date>) -> Void) {
        _start = State(initialValue: selection.lowerBound)
        _end = State(initialValue: selection.upperBound)
        self.today = today
        self.apply = apply
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.regular) {
            Text("自定日期").font(.headline)
            DatePicker("从", selection: $start, in: ...today, displayedComponents: .date)
                .onChange(of: start) { if end < start { end = start } }
            DatePicker("至", selection: $end, in: ...today, displayedComponents: .date)
                .onChange(of: end) { if start > end { start = end } }
            HStack {
                Button("本月") {
                    start = Calendar.current.dateInterval(of: .month, for: today)!.start
                    end = today
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用") { apply(min(start, end)...max(start, end)) }.keyboardShortcut(.defaultAction)
            }
        }.datePickerStyle(.compact).padding(Layout.large).frame(width: 300)
    }
}
