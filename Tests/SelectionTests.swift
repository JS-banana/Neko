import Foundation
import Testing

struct SelectionTests {
    @Test func overviewPeriodsRemainIndependentAcrossDrillDown() {
        var selection = UsageSelection()
        #expect(selection.period == .today)
        #expect(selection.trendPeriod == .month && selection.compositionPeriod == .month)
        selection.trendPeriod = .week
        selection.compositionPeriod = .all
        selection.selectPeriod(.yesterday)
        selection.openActivityDay(Calendar.current.startOfDay(for: .now))
        selection.back()
        #expect(selection.period == .yesterday && selection.activityReturns == 1)
        selection.openActivityDay(Calendar.current.startOfDay(for: .now))
        selection.selectPeriod(.today)
        #expect(selection.focus == nil && selection.backTitle == nil && selection.activityReturns == 1)
        #expect(selection.trendPeriod == .week && selection.compositionPeriod == .all)
    }

    @Test func popoverDayOpensAllClientsAndReturnsToSevenDays() throws {
        let today = Calendar.current.startOfDay(for: .now)
        let day = try #require(Calendar.current.date(byAdding: .day, value: -6, to: today))
        var selection = UsageSelection()
        selection.client = .codex
        selection.openActivityDay(today)
        selection.showWeekDay(day, metric: .cost)
        #expect(selection.client == nil && !selection.fromActivity && selection.metric == .cost)
        #expect(selection.report(in: [], now: today).selection == day...day)
        selection.back()
        #expect(selection.report(in: [], now: today).selection == day...today)
    }

    @Test func switchingTimeZonesPreservesCivilDatesAndActivityReturn() throws {
        var east = Calendar(identifier: .gregorian)
        east.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        var west = east
        west.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        func day(_ date: Int, in calendar: Calendar) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: date))!
        }
        var selection = UsageSelection()
        selection.client = .codex
        selection.selectPeriod(.custom(day(4, in: east)...day(16, in: east)))
        selection.selectDay(day(8, in: east))
        selection.openActivityDay(day(9, in: east))
        selection.changeTimeZone(from: east.timeZone, to: west.timeZone)
        #expect(selection.activityDate == day(9, in: west))
        #expect(selection.focus == day(9, in: west))
        selection.back()
        #expect(selection.period == .custom(day(4, in: west)...day(16, in: west)))
        #expect(selection.focus == day(8, in: west))
        #expect(selection.client == .codex)
        selection.changeTimeZone(from: west.timeZone, to: east.timeZone)
        #expect(selection.period == .custom(day(4, in: east)...day(16, in: east)))
        #expect(selection.focus == day(8, in: east))
    }

    @Test func calendarRoundTripKeepsMonthDayClientAndMetric() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)
        func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        func row(_ day: Int, _ agent: Agent) -> DailyUsage {
            DailyUsage(
                day: date(day), agent: agent, model: "example", usage: Usage(tokens: Tokens(input: 10), requests: 1))
        }
        let rows = [row(-365, .codex), row(-364, .codex), row(-75, .codex), row(-75, .pi), row(0, .pi)]
        var selection = UsageSelection()
        selection.client = .codex
        selection.selectPeriod(.all)
        selection.metric = .cost
        let initial = selection.report(in: rows, now: today)
        #expect(initial.monthly)
        selection.selectTrend(date(-75), report: initial)
        let month = selection.report(in: rows, now: today)
        selection.selectTrend(date(-75), report: month)
        #expect(Set(selection.activity(in: rows, now: today).keys) == [date(-364), date(-75)])
        selection.openActivityDay(date(-12))
        selection.openActivityDay(date(-364))
        #expect(selection.fromActivity)
        let single = selection.report(in: rows, now: today)
        #expect(single.rows == [row(-364, .codex)])
        #expect(!single.monthly)
        #expect(single.csv.contains(",codex,"))
        #expect(!single.csv.contains(",pi,"))
        selection.back()
        #expect(!selection.fromActivity)
        #expect(selection.focus == date(-75))
        #expect(selection.activityDate == date(-364))
        #expect(selection.period == month.period)
        #expect(selection.metric == .cost)
        selection.back()
        #expect(selection.focus == nil)
        selection.back()
        #expect(selection.period == .all)
        selection.showToday(for: .claude)
        #expect(!selection.fromActivity)
        #expect(selection.report(in: rows, now: today).rows.isEmpty)
        selection.client = nil
        #expect(selection.report(in: rows, now: today).rows == [row(0, .pi)])
    }
}
