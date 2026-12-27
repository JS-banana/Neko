import Charts
import SwiftUI

struct TrendCard: View {
    @Environment(AppModel.self) private var app
    @State private var hover: Int?
    let report: Report
    var detailed = false
    @Environment(\.colorSchemeContrast) private var contrast

    private var tickIndices: [String] {
        let count = report.points.count
        let labels = min(count, 7)
        guard labels > 1 else { return ["0"] }
        return (0..<labels).map { String(($0 * (count - 1)) / (labels - 1)) }
    }

    private func hoverDate(_ date: Date) -> String {
        if report.monthly { return date.formatted(.dateTime.year().month().locale(L10n.locale)) }
        return Format.shortDate(date)
    }

    private var title: String {
        report.monthly ? L10n.text("按月") : L10n.text("按日")
    }

    var body: some View {
        if detailed {
            fullTrend
        } else {
            VStack(spacing: Layout.small) {
                chart
                if let hover, report.points.indices.contains(hover) {
                    let point = report.points[hover]
                    Text(
                        L10n.text(
                            "\(hoverDate(point.day)) · \(Format.tokens(point.usage.tokens.total)) Token · \(Format.cost(point.usage))"
                        )
                    )
                    .font(Layout.detail).lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    compactLabels
                }
            }
            .frame(height: 120)
            .monospacedDigit()
            .onChange(of: report.points.first?.day) { hover = nil }
        }
    }

    private var compactLabels: some View {
        let count = report.points.count
        let selected = app.selection.focus ?? report.rangeEnd
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        let weekdays = calendar.veryShortWeekdaySymbols
        return GeometryReader { geo in
            ForEach(report.points.indices, id: \.self) { index in
                let day = report.points[index].day
                let active = Calendar.current.isDate(
                    day, equalTo: selected, toGranularity: report.monthly ? .month : .day)
                if count <= 7 || index % max(1, (count + 3) / 4) == 0 {
                    let weekday = Calendar.current.component(.weekday, from: day)
                    let text =
                        count <= 7 && !report.monthly
                        ? weekdays[weekday - 1]
                        : Format.shortDate(day, monthly: report.monthly)
                    Text(text).font(.system(size: 12, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Color.primary : Color(.muted))
                        .position(
                            x: min(
                                geo.size.width - 14, max(14, geo.size.width * (CGFloat(index) + 0.5) / CGFloat(count))),
                            y: 8)
                }
            }
        }.frame(height: 16).accessibilityHidden(true)
    }

    private var fullTrend: some View {
        @Bindable var app = app
        return Surface {
            VStack(alignment: .leading, spacing: Layout.medium) {
                HStack(spacing: Layout.medium) {
                    if let hover, report.points.indices.contains(hover) {
                        let point = report.points[hover]
                        Text(
                            L10n.text(
                                "\(hoverDate(point.day)) · \(Format.tokens(point.usage.tokens.total)) Token · \(Format.cost(point.usage))"
                            )
                        )
                        .font(Layout.label).monospacedDigit().foregroundStyle(Color(.muted))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    } else {
                        Text(title + " · " + Format.range(report.selection))
                            .font(Layout.label).foregroundStyle(Color(.muted))
                    }
                    Spacer()
                    Segments(values: Metric.allCases, selection: $app.selection.metric) { Text($0.title) }
                        .frame(width: Layout.selectorWidth)
                }
                if report.total.requests == 0 {
                    Text("这段时间没有用量记录").foregroundStyle(Color(.muted)).frame(
                        maxWidth: .infinity, minHeight: Layout.chartHeight)
                } else if app.selection.metric == .cost && !report.points.contains(where: { $0.usage.cost > 0 }) {
                    ContentUnavailableView(
                        report.total.unpriced > 0 ? L10n.text("这段时间有记录缺少报价") : L10n.text("这段时间费用为零"),
                        systemImage: "dollarsign.circle",
                        description: Text("切换为 Token 可查看用量。")
                    )
                    .frame(height: Layout.chartHeight)
                } else {
                    chart
                        .frame(height: Layout.chartHeight + Layout.inset)
                        .onChange(of: report.points.first?.day) { hover = nil }
                    legend
                }
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(report.points.indices, id: \.self) { i in
                let point = report.points[i]
                if !detailed {
                    BarMark(
                        x: .value(L10n.text("日期"), String(i)),
                        y: .value(app.selection.metric.title, app.selection.metric.value(point.usage)),
                        width: .ratio(report.points.count <= 10 ? 0.52 : 0.72)
                    )
                    .foregroundStyle(
                        isHighlighted(i)
                            ? Color.accentColor : Color.primary.opacity(contrast == .increased ? 0.58 : 0.14)
                    )
                    .cornerRadius(report.points.count <= 10 ? 4 : 1)
                } else {
                    ForEach(report.agents) { agent in
                        let value = point.totals[agent] ?? Usage()
                        BarMark(
                            x: .value(L10n.text("日期"), String(i)),
                            y: .value(app.selection.metric.title, app.selection.metric.value(value)),
                            width: .ratio(report.points.count <= 10 ? 0.49 : 0.74)
                        )
                        .foregroundStyle(by: .value(L10n.text("客户端"), agent.title))
                        .cornerRadius(report.points.count < 12 ? 4 : 2)
                        .opacity(opacity(i))
                        .accessibilityLabel("\(Format.date(point.day)) \(agent.title)")
                        .accessibilityValue(
                            app.selection.metric == .cost
                                ? Format.cost(value) : L10n.text("\(value.tokens.total) Token"))
                    }
                }
            }
        }
        .chartForegroundStyleScale(domain: report.agents.map(\.title), range: report.agents.map(\.tint))
        .chartXScale(domain: report.points.indices.map { String($0) })
        .chartLegend(.hidden)
        .chartXAxis {
            if detailed {
                AxisMarks(values: tickIndices) { value in
                    // A categorical scale may still offer every domain value to the
                    // axis builder. Only emit the requested labels.
                    if let raw = value.as(String.self), tickIndices.contains(raw),
                        let x = Int(raw), report.points.indices.contains(x)
                    {
                        let date = report.points[x].day
                        AxisValueLabel(anchor: .top) {
                            Text(Format.shortDate(date, monthly: report.monthly))
                                .foregroundStyle(Color(.muted)).font(.caption.monospacedDigit())
                                .padding(.top, Layout.tiny)
                        }
                    }
                }
            }
        }
        .chartYAxis {
            if detailed {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(.primary.opacity(0.17))
                    if let y = value.as(Double.self) {
                        AxisValueLabel {
                            Text(axisLabel(y)).font(.caption.monospacedDigit()).foregroundStyle(Color(.muted))
                        }
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                hover = index(at: location, frame: frame)
                            case .ended: hover = nil
                            }
                        }
                        .onTapGesture { location in
                            guard let i = index(at: location, frame: frame) else { return }
                            app.selection.selectTrend(report.points[i].day, report: report)
                        }
                        .help(report.monthly ? L10n.text("点按查看当月的每日用量") : L10n.text("点按查看当天明细，再次点按取消筛选"))
                }
            }
        }
        .accessibilityRepresentation {
            ForEach(report.points) { point in
                let name =
                    report.monthly
                    ? point.day.formatted(.dateTime.year().month(.wide).locale(L10n.locale))
                    : Format.date(point.day, year: true)
                let details = L10n.joinClauses(
                    report.agents.compactMap { agent -> String? in
                        guard let usage = point.totals[agent], usage.requests > 0 else { return nil }
                        return agent.title + " "
                            + (app.selection.metric == .cost
                                ? Format.cost(usage) : L10n.text("\(usage.tokens.total) Token"))
                    }
                )
                Button(name) { app.selection.selectTrend(point.day, report: report) }
                    .accessibilityValue(
                        L10n.joinClauses([
                            L10n.text("\(point.usage.tokens.total) Token"), Format.cost(point.usage), details,
                        ])
                    )
                    .accessibilityAddTraits(app.selection.focus == point.day ? .isSelected : [])
            }
        }
    }

    private func axisLabel(_ value: Double) -> String {
        if app.selection.metric == .tokens { return Format.tokens(Int(value)) }
        return "$" + value.formatted(.number.precision(.fractionLength(0...(value < 1 ? 3 : 1))))
    }

    private func isHighlighted(_ index: Int) -> Bool {
        if let hover { return hover == index }
        return Calendar.current.isDate(
            report.points[index].day, equalTo: app.selection.focus ?? report.rangeEnd,
            toGranularity: report.monthly ? .month : .day)
    }

    private func opacity(_ index: Int) -> Double {
        let dimmed = contrast == .increased ? 0.62 : 0.45
        if let hover { return hover == index ? 1 : dimmed }
        if let focus = app.selection.focus ?? (report.period == .yesterday ? report.rangeStart : nil) {
            return report.points[index].day == focus ? 1 : dimmed
        }
        return 1
    }

    private func index(at point: CGPoint, frame: CGRect) -> Int? {
        guard frame.contains(point), frame.width > 0 else { return nil }
        let i = Int((point.x - frame.minX) / frame.width * Double(report.points.count))
        return report.points.indices.contains(i) ? i : nil
    }

    private var legend: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 156), spacing: Layout.medium, alignment: .leading)],
            alignment: .leading, spacing: Layout.small
        ) {
            ForEach(report.agents) { agent in
                HStack(spacing: Layout.tiny) {
                    Circle().fill(agent.tint).frame(width: Layout.small, height: Layout.small)
                    Text(agent.title).lineLimit(1).truncationMode(.tail)
                    if let hover, report.points.indices.contains(hover) {
                        let usage = report.points[hover].totals[agent] ?? Usage()
                        Text(app.selection.metric == .cost ? Format.cost(usage) : Format.tokens(usage.tokens.total))
                            .foregroundStyle(.primary).monospacedDigit().lineLimit(1).layoutPriority(1)
                    }
                }
                .help(agent.title)
            }
        }
        .font(Layout.detail).foregroundStyle(Color(.muted))
        .frame(minHeight: Layout.regular)
    }
}
