import Foundation

// The client is a filter shared by the timeline, calendar and export, not a destination.
nonisolated struct UsageSelection {
    var client: Agent?
    var metric = Metric.tokens
    var byModel = false
    var period = Period.today {
        didSet {
            focus = nil
            parent = nil
            activityReturn = nil
        }
    }
    var focus: Date?
    var activityDate: Date?
    var trendPeriod = Period.month
    var compositionPeriod = Period.month
    private var parent: Period?
    private var activityReturn: (period: Period, parent: Period?, focus: Date?)?

    var fromActivity: Bool { activityReturn != nil }

    var backTitle: String? {
        if activityReturn != nil { return "返回年度活动" }
        if focus != nil { return "返回" + period.title }
        if let parent { return "返回" + parent.title }
        if case .custom = period { return "返回今天" }
        return nil
    }

    mutating func back() {
        if let previous = activityReturn {
            period = previous.period
            parent = previous.parent
            focus = previous.focus
        } else if focus != nil {
            focus = nil
        } else {
            period = parent ?? .today
        }
    }

    mutating func selectTrend(_ day: Date, report: Report) {
        if report.monthly {
            let previous = period
            period = .custom(report.monthRange(for: day))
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
        let previous = activityReturn ?? (period, parent, focus)
        period = .today
        activityReturn = previous
        focus = day
        activityDate = day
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
        // Assigning period clears all three return points.
        let savedFocus = focus, savedParent = parent, savedActivity = activityReturn
        period = range(period)
        parent = savedParent.map(range)
        focus = savedFocus.map(day)
        activityDate = activityDate.map(day)
        activityReturn = savedActivity.map { (range($0.period), $0.parent.map(range), $0.focus.map(day)) }
    }

    mutating func showToday(for client: Agent?) {
        self.client = client
        period = .today
    }

    func report(in days: [DailyUsage], now: Date) -> Report {
        Report(days: days, period: period, agent: client, focus: focus, now: now)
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
