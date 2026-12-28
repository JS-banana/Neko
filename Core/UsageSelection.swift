import Foundation

// The client is a filter shared by the timeline, calendar and export, not a destination.
nonisolated struct UsageSelection {
    var client: Agent?
    var metric = Metric.tokens
    var byModel = false
    private(set) var period = Period.today
    private(set) var focus: Date?
    var activityDate: Date?
    var trendPeriod = Period.month
    var compositionPeriod = Period.month
    private var parent: Period?
    private var activityReturn: (period: Period, parent: Period?, focus: Date?)?

    // Leaving a calendar day via Today or another preset stays at the summary.
    private(set) var activityReturns = 0
    var fromActivity: Bool { activityReturn != nil }

    var backTitle: String? {
        if activityReturn != nil { return L10n.text("返回年度活动") }
        if focus != nil { return Self.backLabel(period.title) }
        if let parent { return Self.backLabel(parent.title) }
        if case .custom = period { return L10n.text("返回今天") }
        return nil
    }

    private static func backLabel(_ title: String) -> String {
        if L10n.isChinese {
            guard let first = title.first, first.isASCII && first.isNumber else { return "返回" + title }
            return "返回 " + title
        }
        return L10n.text("返回 \(title)")
    }

    mutating func selectPeriod(_ period: Period) {
        self.period = period
        focus = nil
        parent = nil
        activityReturn = nil
    }

    mutating func back() {
        if let previous = activityReturn {
            (period, parent, focus) = previous
            activityReturns += 1
            activityReturn = nil
        } else if focus != nil {
            focus = nil
        } else {
            selectPeriod(parent ?? .today)
        }
    }

    mutating func selectTrend(_ day: Date, report: Report) {
        if report.monthly {
            let previous = period
            selectPeriod(.custom(report.monthRange(for: day)))
            parent = previous
        } else if day == focus {
            back()
        } else {
            selectDay(day)
        }
    }

    mutating func selectDay(_ day: Date) {
        focus = day
        if activityReturn != nil { activityDate = day }
    }

    mutating func openActivityDay(_ day: Date) {
        if activityReturn == nil { activityReturn = (period, parent, focus) }
        period = .today
        parent = nil
        selectDay(day)
    }

    // Dates in the picker and the back stack describe calendar days, not instants.
    mutating func changeTimeZone(from old: TimeZone, to new: TimeZone) {
        var source = Calendar.current
        source.timeZone = old
        var destination = source
        destination.timeZone = new
        func day(_ value: Date) -> Date {
            let parts = source.dateComponents([.era, .year, .month, .day], from: value)
            return destination.startOfDay(for: destination.date(from: parts) ?? value)
        }
        func range(_ value: Period) -> Period {
            guard case .custom(let dates) = value else { return value }
            return .custom(day(dates.lowerBound)...day(dates.upperBound))
        }
        period = range(period)
        parent = parent.map(range)
        focus = focus.map(day)
        activityDate = activityDate.map(day)
        activityReturn = activityReturn.map { (range($0.period), $0.parent.map(range), $0.focus.map(day)) }
    }

    mutating func showToday(for client: Agent?) {
        self.client = client
        selectPeriod(.today)
    }

    mutating func showWeekDay(_ day: Date, metric: Metric) {
        client = nil
        self.metric = metric
        selectPeriod(.week)
        selectDay(day)
    }

    func report(in days: [DailyUsage], now: Date, rateCardRevision: String = RateCard.revision) -> Report {
        Report(days: days, period: period, agent: client, focus: focus, now: now, rateCardRevision: rateCardRevision)
    }

    func activity(in days: [DailyUsage], now: Date) -> [Date: Usage] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -364, to: today)!
        var result: [Date: Usage] = [:]
        for row in days
        where start...today ~= row.day && (client == nil || client == row.agent) && row.usage.requests > 0 {
            result[row.day] = (result[row.day] ?? Usage()) + row.usage
        }
        return result
    }
}
