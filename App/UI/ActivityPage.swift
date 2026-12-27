import Charts
import SwiftUI

struct ActivityPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover: Date?
    let days: [Date: Usage]
    private var metric: Metric { app.selection.metric }

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: app.now)
        let start = calendar.date(byAdding: .day, value: -364, to: today)!
        let selected = min(today, max(start, app.selection.activityDate ?? today))
        let shown = hover ?? selected
        let selectedUsage = days[shown] ?? Usage()
        VStack(alignment: .leading, spacing: Layout.section) {
            Surface {
                VStack(alignment: .leading, spacing: Layout.medium) {
                    ActivityMap(
                        days: days, metric: metric, start: start, today: today,
                        selected: selected, hover: $hover
                    ) { day in
                        app.selection.openActivityDay(day)
                    }
                    Divider()
                    HStack(alignment: .center, spacing: Layout.regular) {
                        DatePicker(
                            "选择活动日期",
                            selection: Binding(
                                get: { shown },
                                set: { date in
                                    hover = nil
                                    app.selection.activityDate = calendar.startOfDay(for: date)
                                }
                            ), in: start...today, displayedComponents: .date
                        )
                        .datePickerStyle(.compact).labelsHidden()
                        .help("选择活动日期")
                        Text("\(Format.tokens(selectedUsage.tokens.total)) Token").font(Layout.value)
                        Text(Format.cost(selectedUsage)).font(Layout.value)
                        Spacer(minLength: 0)
                        Button {
                            app.selection.openActivityDay(shown)
                        } label: {
                            Label("查看明细", systemImage: "arrow.up.right")
                                .font(Layout.label)
                                .padding(.horizontal, Layout.small)
                                .frame(minHeight: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressFeedback(corner: 6))
                        .help("查看所选日期的明细")
                    }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            VStack(alignment: .leading, spacing: Layout.medium) {
                SectionTitle(title: L10n.text("每周习惯"), detail: L10n.text("过去 365 天 · \(metric.title)"))
                habits
            }
        }
    }

    @ViewBuilder private var habits: some View {
        let totals = weekdayTotals(days)
        let week = totals.map { metric.value($0) }
        let peak = days.max { metric.value($0.value) < metric.value($1.value) }
        let bestWeekday = week.indices.max { week[$0] < week[$1] } ?? 0
        Surface {
            VStack(alignment: .leading, spacing: Layout.large) {
                if let peak, week[bestWeekday] > 0 {
                    HStack(spacing: Layout.section) {
                        highlight(L10n.text("用量最多"), fullWeekdayLabel(bestWeekday), amount(week[bestWeekday]))
                        Divider().frame(height: 56)
                        highlight(
                            L10n.text("单日峰值"), amount(metric.value(peak.value)), Format.date(peak.key, year: true))
                    }
                    Chart(week.indices, id: \.self) { i in
                        BarMark(
                            x: .value(L10n.text("星期"), shortWeekdayLabel(i)), y: .value(metric.title, week[i]),
                            width: .ratio(0.50)
                        )
                        .foregroundStyle(
                            Color(.inkBlue).opacity(i == bestWeekday ? 1 : (contrast == .increased ? 0.55 : 0.38))
                        )
                        .cornerRadius(5)
                        .annotation(position: .top) {
                            Text(metric == .cost ? Format.cost(totals[i]) : amount(week[i])).font(
                                .caption.monospacedDigit()
                            )
                            .foregroundStyle(Color(.muted)).lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }
                    .chartXAxis {
                        AxisMarks {
                            AxisValueLabel()
                        }
                    }
                    .chartYAxis(.hidden)
                    .chartYScale(range: .plotDimension(startPadding: 0, endPadding: Layout.section))
                    .frame(height: Layout.chartHeight)
                } else if metric == .cost && days.values.contains(where: { $0.unpriced > 0 }) {
                    Text("所选范围内有记录缺少报价，切换为 Token 可查看用量。").foregroundStyle(Color(.muted))
                } else {
                    Text(
                        metric == .cost && !days.isEmpty
                            ? L10n.text("所选范围内费用为零，切换为 Token 可查看用量。")
                            : L10n.text("所选指标暂无数据。")
                    )
                    .foregroundStyle(Color(.muted))
                }
            }
        }
    }

    private static var localizedCalendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        return calendar
    }

    private func fullWeekdayLabel(_ mondayIndex: Int) -> String {
        Self.localizedCalendar.weekdaySymbols[(mondayIndex + 1) % 7]
    }

    private func shortWeekdayLabel(_ mondayIndex: Int) -> String {
        Self.localizedCalendar.shortWeekdaySymbols[(mondayIndex + 1) % 7]
    }

    private func weekdayTotals(_ days: [Date: Usage]) -> [Usage] {
        var week = [Usage](repeating: Usage(), count: 7)
        for (day, usage) in days {
            let i = (Calendar.current.component(.weekday, from: day) + 5) % 7
            week[i] = week[i] + usage
        }
        return week
    }

    private func amount(_ value: Double) -> String {
        metric == .tokens ? Format.tokens(Int(value)) : Format.dollars(value)
    }

    private func highlight(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Layout.small) {
            Text(title).font(Layout.label).foregroundStyle(Color(.muted))
            HStack(alignment: .lastTextBaseline, spacing: Layout.medium) {
                Text(value).font(Layout.stat).minimumScaleFactor(0.8).lineLimit(1)
                Text(detail).font(Layout.detail).foregroundStyle(Color(.muted)).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ActivityMap: View {
    let days: [Date: Usage]
    let metric: Metric
    let start: Date
    let today: Date
    let selected: Date
    @Binding var hover: Date?
    let select: (Date) -> Void

    private let leading: CGFloat = 36
    private let top: CGFloat = 22
    private let columns = 53
    private let height: CGFloat = 127

    var body: some View {
        var calendar = Calendar.current
        calendar.locale = L10n.locale
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        let first = calendar.date(byAdding: .day, value: -offset, to: start)!
        let peak = days.values.map(metric.value).max() ?? 0
        let rowHeight = (height - top) / 7
        let selectedUsage = days[selected] ?? Usage()
        let weekdayRows = [0, 2, 4, 6].map { ($0, calendar.shortWeekdaySymbols[($0 + 1) % 7]) }
        return VStack(alignment: .trailing, spacing: Layout.small) {
            GeometryReader { geo in
                let width = max(1, (geo.size.width - leading) / Double(columns))
                Canvas { context, _ in
                    for (row, text) in weekdayRows {
                        context.draw(
                            Text(text).font(.caption).foregroundColor(Color(.muted)),
                            at: CGPoint(x: 0, y: top + (Double(row) + 0.5) * rowHeight), anchor: .leading)
                    }
                    var previousMonth = -1
                    var lastMonthX: CGFloat = -.infinity
                    for column in 0..<columns {
                        let x = leading + width * CGFloat(column)
                        let monday = calendar.date(byAdding: .day, value: column * 7, to: first)!
                        let month = calendar.component(.month, from: monday)
                        if month != previousMonth && x - lastMonthX >= 34 && column < columns - 1 {
                            let label =
                                L10n.isChinese
                                ? "\(month)月"
                                : calendar.shortMonthSymbols[month - 1]
                            context.draw(
                                Text(label).font(.caption).foregroundColor(Color(.muted)),
                                at: CGPoint(x: x, y: 0), anchor: .topLeading)
                            lastMonthX = x
                        }
                        previousMonth = month
                        for row in 0..<7 {
                            let day = calendar.date(byAdding: .day, value: row, to: monday)!
                            guard day >= start, day <= today else { continue }
                            let y = top + rowHeight * Double(row)
                            let side = max(2, min(width, rowHeight) - 3)
                            let rect = CGRect(
                                x: x + (width - side) / 2, y: y + (rowHeight - side) / 2, width: side, height: side)
                            let value = metric.value(days[day] ?? Usage())
                            let fraction = peak > 0 ? pow(value / peak, 0.32) : 0
                            let shade =
                                value > 0 ? Color.accentColor.opacity(0.21 + fraction * 0.79) : .primary.opacity(0.075)
                            context.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(shade))
                            if day == (hover ?? selected) {
                                context.stroke(
                                    Path(roundedRect: rect.insetBy(dx: -1.4, dy: -1.4), cornerRadius: 3.4),
                                    with: .color(.primary), lineWidth: 1.3)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let location) = phase {
                        let day = date(at: location, first: first, width: width, rowHeight: rowHeight)
                        if hover != day { hover = day }
                    } else {
                        hover = nil
                    }
                }
                .onTapGesture { point in
                    if let day = date(at: point, first: first, width: width, rowHeight: rowHeight) { select(day) }
                }
            }.frame(height: height)
            HStack(spacing: Layout.tiny) {
                Text("少")
                ForEach(1...5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(Double(i) / 5))
                        .frame(width: Layout.medium, height: Layout.medium)
                }
                Text("多")
            }.font(.caption).foregroundStyle(Color(.muted))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("年度活动热力图，过去 365 天活跃 \(days.count) 天"))
        .accessibilityValue(
            L10n.text(
                "\(Format.date(selected, year: true))，\(selectedUsage.tokens.total) Token，\(Format.cost(selectedUsage))"
            )
        )
        .accessibilityHint("使用下方日期选择器切换日期并查看明细")
    }

    private func date(at point: CGPoint, first: Date, width: CGFloat, rowHeight: CGFloat) -> Date? {
        guard point.x >= leading, point.y >= top else { return nil }
        let column = Int((point.x - leading) / width)
        let row = Int((point.y - top) / rowHeight)
        guard column < columns, row < 7,
            let day = Calendar.current.date(byAdding: .day, value: 7 * column + row, to: first),
            day >= start, day <= today
        else { return nil }
        return day
    }
}
