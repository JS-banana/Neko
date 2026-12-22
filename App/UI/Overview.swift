import SwiftUI

struct Overview: View {
    @Environment(AppModel.self) private var app
    @State private var showMissing = false
    let report: Report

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
                                Text(Format.tokens(today.tokens.total) + " Token")
                                Text(Format.cost(today))
                            } else {
                                Text(app.isScanning ? "正在扫描…" : "待检查来源")
                            }
                            Image(systemName: "chevron.right").font(.caption)
                        }.font(Layout.label).monospacedDigit().foregroundStyle(Color(.muted))
                    }
                    .buttonStyle(.plain).help("查看今天的用量，保留客户端筛选")
                }
                HStack(spacing: Layout.medium) {
                    dateControls
                    Spacer(minLength: Layout.tiny)
                    clientFilter
                    Segments(values: Metric.allCases, selection: $app.selection.metric) { Text($0.rawValue) }
                        .frame(width: Layout.selectorWidth)
                }
                HStack(spacing: Layout.section) {
                    VStack(alignment: .leading, spacing: Layout.small) {
                        primaryReading
                        if let change = report.relativeChange(app.selection.metric) {
                            let single = report.selection.lowerBound == report.selection.upperBound
                            let comparison =
                                single ? (report.selection.lowerBound == report.today ? "较昨日" : "较前一天") : "较上一周期"
                            let sign = change > 0 ? "+" : (change < 0 ? "−" : "")
                            Text(comparison + "  " + sign + Format.percent(abs(change)))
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
                if usage.failures > 0 || usage.aggregates > 0 || usage.unpriced > 0 {
                    HStack(spacing: Layout.regular) {
                        if usage.unpriced > 0 {
                            Button("\(usage.unpriced.formatted()) 条未定价", systemImage: "questionmark.circle") {
                                showMissing = true
                            }
                            .buttonStyle(.link)
                            .help("查看哪些模型只计入了 Token")
                            .popover(isPresented: $showMissing) { missingPrices }
                        }
                        if usage.failures > 0 { Text("另有 \(usage.failures.formatted()) 次零用量失败") }
                        if usage.aggregates > 0 { Text("含 \(usage.aggregates.formatted()) 条会话汇总，按最后活动日显示") }
                    }.font(Layout.detail).foregroundStyle(Color(.muted))
                }
            }

            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack {
                    SectionTitle(title: "用量明细", detail: app.selection.client == nil ? nil : "按模型")
                    Spacer()
                    if app.selection.client == nil {
                        Segments(values: [false, true], selection: $app.selection.byModel) { value in
                            Text(value ? "模型" : "客户端")
                        }.frame(width: 160)
                    }
                }
                if usage.requests > 0 {
                    if app.selection.metric == .cost && usage.unpriced > 0 && usage.cost > 0 {
                        Text("占比仅按已定价费用计算").font(Layout.detail).foregroundStyle(Color(.muted))
                    }
                    Breakdown(rows: report.rows, metric: app.selection.metric, client: app.selection.client)
                } else {
                    ContentUnavailableView {
                        Label(usage.failures > 0 ? "只有零用量失败记录" : "这段时间没有用量记录", systemImage: "calendar")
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
                    SectionTitle(title: "用量趋势")
                    Spacer()
                    clientFilter
                    periodPicker("趋势范围", selection: $app.selection.trendPeriod, choices: [.week, .month, .all])
                }
                TrendCard(report: trend, detailed: true)
            }
            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack {
                    SectionTitle(title: "Token 构成")
                    Spacer()
                    periodPicker("构成范围", selection: $app.selection.compositionPeriod, choices: Period.presets)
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
                    SectionTitle(title: "年度活动", detail: "过去 365 天 · \(days.count) 个活跃日")
                    Spacer()
                    Segments(values: Metric.allCases, selection: $app.selection.metric) { Text($0.rawValue) }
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
        .labelsHidden().pickerStyle(.menu).fixedSize()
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
            } label: {
                Text(
                    app.selection.focus != nil ? (dates.lowerBound == report.today ? "今天" : "当日") : report.period.title
                )
                .font(.system(size: 13, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("选择总览、用量明细和导出的日期范围")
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
            PricingButton(rows: report.rows) {
                HStack(alignment: .firstTextBaseline, spacing: Layout.small) {
                    Text(Format.cost(usage)).font(Layout.hero)
                    if usage.hasPrice || usage.requests == 0 { Text("USD").font(Layout.heroUnit) }
                }.lineLimit(1).minimumScaleFactor(0.56)
            }
        } else {
            Button {
                app.selection.metric = .cost
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Layout.small) {
                    Text(token.number).font(Layout.hero)
                    Text(token.unit).font(Layout.heroUnit)
                }
                .lineLimit(1).minimumScaleFactor(0.65)
            }
            .buttonStyle(.plain)
            .help("\(usage.tokens.total.formatted()) Token · 切换为费用")
            .accessibilityLabel("\(usage.tokens.total.formatted()) Token")
            .accessibilityHint("切换为费用")
        }
    }

    @ViewBuilder private var secondaryReading: some View {
        let usage = report.total
        if app.selection.metric == .tokens {
            PricingButton(rows: report.rows) {
                HStack(spacing: Layout.small) {
                    stat(costLabel, Format.cost(usage))
                    Image(systemName: "info.circle").font(Layout.detail).foregroundStyle(Color(.muted))
                }
            }
        } else {
            Button {
                app.selection.metric = .tokens
            } label: {
                stat("Token", Format.tokens(usage.tokens.total))
            }
            .buttonStyle(.plain).help("切换为 Token")
        }
    }

    private var costLabel: String {
        let usage = report.total
        if usage.pricing.reported == usage.requests && usage.requests > 0 { return "日志金额" }
        if usage.pricing.clientEstimated == usage.requests && usage.requests > 0 { return "客户端估算" }
        if usage.pricing.reported + usage.pricing.clientEstimated > 0 { return "费用折算" }
        return usage.pricing.longRequests > 0 ? "API 分档估算" : "API 估算"
    }

    @ViewBuilder private var statistics: some View {
        let usage = report.total
        stat(usage.aggregates > 0 ? "有效记录" : "请求", usage.requests.formatted())
            .help("只计有用量的生成记录。汇总来源按记录计数。")
        if let ratio = usage.tokens.hitRate {
            stat("缓存命中率", Format.percent(ratio)).help("缓存读取 ÷（非缓存输入 + 缓存读取 + 缓存写入）")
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

    private var missingPrices: some View {
        let missing = Dictionary(grouping: report.rows.filter { $0.usage.unpriced > 0 }, by: \.agent)
        return VStack(alignment: .leading, spacing: Layout.medium) {
            Text("未定价记录").font(Layout.heading)
            Text("这些记录已计入 Token，费用合计只包含能定价的部分。")
                .font(Layout.detail).foregroundStyle(Color(.muted))
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.medium) {
                    ForEach(Agent.allCases) { agent in
                        if let rows = missing[agent] {
                            let models = Dictionary(grouping: rows, by: \.model).mapValues(\.totalUsage)
                            HStack {
                                AgentMark(agent: agent, size: Layout.compactSymbol)
                                Text(agent.title).font(.headline)
                            }
                            ForEach(models.keys.sorted(), id: \.self) { name in
                                HStack {
                                    Text(name).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                                    Spacer()
                                    Text("\((models[name]?.unpriced ?? 0).formatted()) 条").monospacedDigit()
                                }
                            }
                        }
                    }
                }
            }.frame(maxHeight: 300).scrollBounceBehavior(.basedOnSize)
        }.frame(width: 330).padding(Layout.large)
    }
}

struct TokenComposition: View {
    let tokens: Tokens
    var compact = false
    private var parts: [(String, Int, Color)] {
        [
            ("输入", tokens.input, Color(red: 0.23, green: 0.49, blue: 0.96)),
            ("输出", tokens.output, Color(red: 0.03, green: 0.63, blue: 0.57)),
            ("缓存读取", tokens.read, Color(.inkCache)),
            ("缓存写入", tokens.write, Color(red: 0.64, green: 0.32, blue: 0.93)),
            ("推理", tokens.reasoning, Color(red: 0.08, green: 0.67, blue: 0.31)),
        ]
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
                    HStack(spacing: 0) {
                        ForEach(parts.indices, id: \.self) { i in
                            if i != 0 { Spacer(minLength: Layout.medium) }
                            legend(i)
                        }
                    }.fixedSize(horizontal: true, vertical: true)
                }
                LazyVGrid(
                    columns: [.init(.adaptive(minimum: compact ? 125 : 170), alignment: .leading)],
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
        .help("\(title)  \(count.formatted())  ·  占全部 Token \(Format.percent(ratio))")
        .accessibilityElement(children: .combine)
    }
}
