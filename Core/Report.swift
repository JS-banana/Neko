import Foundation

nonisolated enum Period: Hashable, Identifiable, Sendable {
    case today, yesterday, week, month, all
    case custom(ClosedRange<Date>)
    static let presets: [Period] = [.today, .yesterday, .week, .month, .all]
    var id: Self { self }
    var title: String {
        switch self {
        case .today: L10n.text("今天")
        case .yesterday: L10n.text("昨天")
        case .week: L10n.text("7 天")
        case .month: L10n.text("30 天")
        case .all: L10n.text("全部")
        case .custom: L10n.text("自定日期")
        }
    }
}

nonisolated enum Metric: String, CaseIterable, Identifiable {
    case tokens = "Token"
    case cost = "费用"
    var id: Self { self }

    var title: String {
        switch self {
        case .tokens: L10n.text("Token")
        case .cost: L10n.text("费用")
        }
    }

    func value(_ usage: Usage) -> Double {
        self == .tokens ? Double(usage.tokens.total) : usage.cost
    }
}

nonisolated struct Report {
    struct Point: Identifiable {
        let day: Date
        let totals: [Agent: Usage]
        var id: Date { day }
        var usage: Usage { totals.values.reduce(Usage(), +) }
    }

    let rows: [DailyUsage]
    let total: Usage
    let points: [Point]
    let agents: [Agent]
    let period: Period
    let monthly: Bool
    let rangeStart: Date
    let rangeEnd: Date
    let selection: ClosedRange<Date>
    let previous: Usage?
    let today: Date
    let timeZone: TimeZone
    let rateCardRevision: String
    let catalog: PricingCatalog?
    var hasMatchingRates: Bool { rateCardRevision == RateCard.revision(for: catalog) }

    init(
        days: [DailyUsage], period: Period, agent: Agent?, focus: Date?, now: Date,
        rateCardRevision: String = RateCard.revision, catalog: PricingCatalog? = RateCard.activeCatalog
    ) {
        self.rateCardRevision = rateCardRevision
        // A saved report may outlive the active catalog. Never explain its
        // amounts using prices from a different revision.
        self.catalog = rateCardRevision == RateCard.revision(for: catalog) ? catalog : nil
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        self.today = today
        timeZone = calendar.timeZone
        self.period = period
        let filtered = days.filter { (agent == nil || $0.agent == agent) && $0.day <= today }
        let start, end: Date
        switch period {
        case .today, .yesterday:
            start = calendar.date(byAdding: .day, value: period == .today ? 0 : -1, to: today)!
            end = start
        case .week, .month:
            start = calendar.date(byAdding: .day, value: period == .week ? -6 : -29, to: today)!
            end = today
        case .all:
            start = filtered.map(\.day).min() ?? today
            end = today
        case .custom(let dates):
            start = min(today, calendar.startOfDay(for: dates.lowerBound))
            end = min(today, calendar.startOfDay(for: dates.upperBound))
        }
        rangeStart = start
        rangeEnd = end
        let range: ClosedRange<Date>
        if let focus {
            let day = min(today, calendar.startOfDay(for: focus))
            range = day...day
        } else {
            range = start...end
        }
        selection = range
        rows = filtered.filter { range.contains($0.day) }
        total = rows.totalUsage
        if period == .all && focus == nil {
            previous = nil
        } else {
            let span = calendar.dateComponents([.day], from: range.lowerBound, to: range.upperBound).day! + 1
            let prior = calendar.date(byAdding: .day, value: -span, to: range.lowerBound)!
            let comparison = filtered.filter { $0.day >= prior && $0.day < range.lowerBound }.totalUsage
            previous = comparison.requests > 0 ? comparison : nil
        }
        var chartEnd = end
        var chartStart = start
        if period == .today || period == .yesterday {
            chartEnd = today
            chartStart = calendar.date(byAdding: .day, value: -6, to: today)!
        }
        if let focus, focus < chartStart || focus > chartEnd,
            let week = calendar.dateInterval(of: .weekOfYear, for: focus)
        {
            chartStart = week.start
            chartEnd = min(today, calendar.date(byAdding: .day, value: -1, to: week.end)!)
        }
        let component: Calendar.Component =
            calendar.dateComponents([.day], from: chartStart, to: chartEnd).day! > 62
            ? .month : .day
        monthly = component == .month
        var buckets: [Date: [Agent: Usage]] = [:]
        let entries = filtered.filter { $0.day >= chartStart && $0.day <= chartEnd }
        let clients = Set(entries.map(\.agent))
        agents = Agent.allCases.filter { clients.contains($0) }
        for row in entries {
            let date = calendar.dateInterval(of: component, for: row.day)!.start
            buckets[date, default: [:]][row.agent] = (buckets[date]?[row.agent] ?? Usage()) + row.usage
        }
        var points: [Point] = []
        var step = calendar.dateInterval(of: component, for: chartStart)!.start
        while step <= chartEnd {
            points.append(Point(day: step, totals: buckets[step] ?? [:]))
            step = calendar.date(byAdding: component, value: 1, to: step)!
        }
        self.points = points
    }

    func monthRange(for day: Date) -> ClosedRange<Date> {
        let cal = Calendar.current
        let month = cal.dateInterval(of: .month, for: day)!
        return max(rangeStart, month.start)...min(rangeEnd, cal.date(byAdding: .day, value: -1, to: month.end)!)
    }

    func relativeChange(_ metric: Metric) -> Double? {
        guard let previous, metric.value(previous) > 0, total.requests > 0 else { return nil }
        if metric == .cost && (previous.unpriced > 0 || total.unpriced > 0) { return nil }
        return metric.value(total) / metric.value(previous) - 1
    }

    var csv: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        func usd(_ value: Double) -> String {
            // A single cache hit can cost $0.000000003. Preserve nanodollars
            // without changing the existing eight-place representation otherwise.
            var text = String(format: "%.9f", locale: Locale(identifier: "en_US_POSIX"), value)
            if text.last == "0" { text.removeLast() }
            return text
        }
        var result =
            "date,client,model,requests,input,output,cache_read,cache_write,reasoning,total_tokens,estimated_usd,unpriced_requests,"
            + "zero_usage_errors,aggregate_records,reported,client_estimates,free,rate_matched,long_requests,long_surcharge_usd,cache_cost_usd,cache_savings_usd,rate_card\r\n"
        for row in rows {
            let t = row.usage.tokens
            var model = row.model.replacingOccurrences(of: "\"", with: "\"\"")
            if let first = model.first, "=+-@\t\r".contains(first) { model = "'" + model }
            let date = formatter.string(from: row.day)
            let cost = row.usage.hasPrice ? usd(row.usage.cost) : ""
            let p = row.usage.pricing
            result += "\(date),\(row.agent.rawValue),\"\(model)\",\(row.usage.requests),"
            result +=
                "\(t.input),\(t.output),\(t.read),\(t.write),\(t.reasoning),\(t.total),\(cost),\(row.usage.unpriced),"
            result +=
                "\(row.usage.failures),\(row.usage.aggregates),\(p.reported),\(p.clientEstimated),\(p.free),\(p.explained),"
            result +=
                p.explained > 0
                ? "\(p.longRequests),\(usd(p.surcharge)),\(usd(p.cacheCost)),\(usd(p.cacheSavings))," : ",,,,"
            result += "\(rateCardRevision)\r\n"
        }
        return result
    }
}
