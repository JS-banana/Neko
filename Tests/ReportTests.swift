import Foundation
import Testing

struct ReportTests {
    @Test func solVersionsAndCachePricesStayDistinct() {
        let now = Date.now
        #expect(RateCard.lookup("openai/gpt-6-sol", prompt: 272_000, at: now) == RateCard(2, 10, 0.2, write: 2.5))
        #expect(RateCard.lookup("gpt-6-sol", prompt: 272_001, at: now) == RateCard(4, 15, 0.4, write: 5))
        #expect(RateCard.lookup("gpt-6.1-sol", prompt: 272_001, at: now)?.read == 0.2)
        #expect(RateCard.lookup("gpt-5.6-sol", prompt: 272_001, at: now)?.write == 12.5)
        #expect(RateCard.lookup("gpt-5.6-terra", prompt: 272_000, at: now)?.output == 12)
        #expect(RateCard.lookup("gpt-5.4-nano", prompt: 272_001, at: now)?.read == 0.02)
        #expect(RateCard.lookup("gpt-4o-mini", prompt: 272_001, at: now)?.read == 0.075)
        #expect(RateCard.lookup("gpt-6-sol-custom", prompt: 400, at: now) == nil)
    }

    @Test func pricingDetailsAndCSVStayOnTheSameRevision() throws {
        let a = try PricingSample.catalog()
        let c = try PricingSample.catalog(top: 2, replacing: a)
        let date = Calendar.current.startOfDay(for: .now)
        let revision = RateCard.revision(for: a)
        let row = DailyUsage(
            day: date, agent: .codex, model: "qwen3-coder-flash",
            usage: Usage(tokens: Tokens(input: 300_000), requests: 1, cost: 0.48))
        func report(using catalog: PricingCatalog) -> Report {
            Report(
                days: [row], period: .today, agent: nil, focus: nil, now: date,
                rateCardRevision: revision, catalog: catalog)
        }
        let original = report(using: a)
        let stale = report(using: c)
        #expect(
            original.hasMatchingRates && original.catalog?.lookup(row.model, prompt: 300_000, at: date)?.input == 1.6)
        #expect(!stale.hasMatchingRates && stale.catalog == nil)
        #expect(original.csv == stale.csv && original.csv.hasSuffix(",\(revision)\r\n"))
    }

    @Test func aHistoricalDayKeepsItsChartAndExportInScope() throws {
        let calendar = Calendar.current
        let now = Date.now
        let today = calendar.startOfDay(for: now)
        let earlier = try #require(calendar.date(byAdding: .day, value: -21, to: today))
        let rows = [
            DailyUsage(day: today, agent: .codex, model: "test", usage: Usage(tokens: Tokens(input: 5), requests: 1)),
            DailyUsage(
                day: earlier, agent: .claude, model: "=example",
                usage: Usage(
                    tokens: Tokens(input: 12, output: 3, read: 8, write: 2, reasoning: 1), requests: 1, unpriced: 1)),
        ]
        let report = Report(days: rows, period: .today, agent: nil, focus: earlier, now: now)
        #expect(report.points.count == 7)
        #expect(report.points.contains { $0.day == earlier })
        #expect(report.points.map(\.usage.tokens.total).reduce(0, +) == 26)
        #expect(report.total.tokens.total == 26)
        #expect(report.csv.contains("\"'=example\",1,12,3,8,2,1,26,,1"))
        #expect(!report.csv.contains("codex"))
        let week = Report(days: rows, period: .week, agent: nil, focus: nil, now: now)
        #expect(week.total.tokens.total == 5)
        let filtered = Report(days: rows, period: .month, agent: .claude, focus: nil, now: now)
        #expect(filtered.rows.count == 1)
        #expect(!filtered.total.hasPrice)
    }

    @Test func datesAreInclusiveAndMonthDrillDownKeepsTheParentBounds() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)
        func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        let days = (-120...0).map { n in
            DailyUsage(
                day: date(n), agent: .pi, model: "test",
                usage: Usage(
                    tokens: Tokens(input: 10), requests: 1, cost: 1))
        }
        let range = date(-103)...date(-3)
        let report = Report(days: days, period: .custom(range), agent: nil, focus: nil, now: today)
        #expect(report.monthly)
        #expect(report.total.requests == 101)
        #expect(report.points.map(\.usage.requests).reduce(0, +) == 101)
        let firstMonth = report.monthRange(for: try #require(report.points.first?.day))
        let lastMonth = report.monthRange(for: try #require(report.points.last?.day))
        #expect(firstMonth.lowerBound == range.lowerBound)
        #expect(lastMonth.upperBound == range.upperBound)
        let child = Report(days: days, period: .custom(firstMonth), agent: .pi, focus: nil, now: today)
        #expect(!child.monthly)
        #expect(child.total == report.points.first?.usage)
        let yesterday = Report(days: days, period: .yesterday, agent: nil, focus: nil, now: today)
        #expect(yesterday.selection == date(-1)...date(-1))
        #expect(yesterday.points.count == 7)
        #expect(yesterday.relativeChange(.tokens) == 0)
        let selected = Report(days: days, period: .custom(range), agent: .pi, focus: date(-8), now: today)
        #expect(selected.rows.count == 1)
        #expect(selected.csv.split(separator: "\r\n").count == 2)
    }

    @Test func pricingBreakdownAndCsvKeepIncompleteAmountsDistinct() throws {
        let today = Calendar.current.startOfDay(for: Date.now)
        let usage = Usage(
            tokens: Tokens(input: 5, read: 90), requests: 2, cost: 0.0001, unpriced: 1, failures: 3,
            pricing: Pricing(
                clientEstimated: 1, explained: 1, longRequests: 1, surcharge: 0.00005, cacheCost: 0.00004,
                cacheSavings: 0.00036))
        let todayRow = DailyUsage(day: today, agent: .codex, model: "test", usage: usage)
        let yesterday = DailyUsage(
            day: Calendar.current.date(byAdding: .day, value: -1, to: today)!, agent: .codex,
            model: "test", usage: Usage(tokens: Tokens(input: 190), requests: 1, cost: 0.1))
        let report = Report(days: [todayRow, yesterday], period: .today, agent: nil, focus: nil, now: today)
        #expect(report.relativeChange(.tokens) == -0.5)
        #expect(report.relativeChange(.cost) == nil)
        #expect(report.total.costPerMillion == nil)
        let priced = Usage(tokens: Tokens(input: 1_000_000), requests: 1, cost: 10)
        #expect(priced.costPerMillion == 10)
        #expect((priced + Usage(tokens: Tokens(input: 1_000_000), requests: 1, unpriced: 1)).costPerMillion == nil)
        #expect(report.csv.contains("0.00010000,1,3,0,0,1,0,1,1,0.00005000,0.00004000,0.00036000"))
    }

    @Test func priceThresholdsArePerCallAndIncludeCachedInput() throws {
        let day = try #require(Timestamp.parse("2026-12-01T10:00:00Z"))
        for (model, limit) in [("gpt-6.3-astra", 272000), ("claude-haiku-5-5", 100000)] {
            let normal = try #require(
                Generation(id: "a", date: day, model: model, tokens: Tokens(input: 1, read: limit - 1)))
            let long = try #require(Generation(id: "b", date: day, model: model, tokens: Tokens(input: 1, read: limit)))
            #expect(normal.surcharge == nil)
            #expect((long.surcharge ?? 0) > 0)
            let logged = try #require(
                Generation(id: "r", date: day, model: model, tokens: long.tokens, reportedUSD: 0.005))
            #expect(logged.cost == 0.005)
            #expect(logged.surcharge == nil)
            #expect(logged.cacheSavings == nil)
        }
        let date = try #require(Timestamp.parse("2027-01-01T00:00:00Z"))
        #expect(RateCard.lookup("gemini-3.8-flash-high", prompt: 1, at: date.addingTimeInterval(-1))?.input == 0.75)
        #expect(RateCard.lookup("gemini-3.8-flash-high", prompt: 1, at: date)?.input == 1.5)
    }

    @Test func deepSeekRatesFollowUTCCutoffsAndCSVKeepsTinyPrices() throws {
        let monday = try #require(Timestamp.parse("2026-12-14T00:00:00Z"))
        let model = "deepseek-v4.1-flash"
        for (hour, rate) in [(0, 0.15), (1, 0.3), (4, 0.15), (6, 0.3), (10, 0.15), (121, 0.15)] {
            let stamp = monday.addingTimeInterval(Double(hour * 3600))
            #expect(RateCard.lookup(model, prompt: 1, at: stamp)?.input == rate)
        }
        let tiny = try #require(Generation(id: "a", date: monday, model: model, tokens: Tokens(read: 1)))
        let cost = try #require(tiny.cost)
        #expect(abs(cost - 0.000000003) < 1e-15)
        let day = Calendar.current.startOfDay(for: monday)
        let row = DailyUsage(
            day: day, agent: .dsh, model: model,
            usage: Usage(tokens: tiny.tokens, requests: 1, cost: cost, pricing: Pricing(explained: 1, cacheCost: cost)))
        let csv = Report(days: [row], period: .today, agent: nil, focus: nil, now: day).csv
        #expect(csv.contains(",1,0.000000003,0,"))
        #expect(csv.contains(",0.000000003,0.00000000,\(RateCard.revision)"))
        let large = DailyUsage(
            day: day, agent: .pi, model: "example",
            usage: Usage(tokens: Tokens(input: 1), requests: 1, cost: 1234567.89))
        let export = Report(days: [large], period: .today, agent: nil, focus: nil, now: day).csv
        #expect(export.contains(",1234567.89000000,0,"))
        let logged = try #require(
            Generation(id: "b", date: monday, model: model, tokens: tiny.tokens, reportedUSD: 0.000000009))
        #expect(logged.cacheCost == nil)
    }
}
