import Foundation
import Testing

@Suite("Share Receipt")
struct ShareReceiptTests {
    private func makeReceipt(
        snapshot: Snapshot, scope: Period, now: Date, options: ShareOptions,
        locale: Locale = Locale(identifier: "zh-Hans")
    ) -> ShareReceipt {
        L10n.$testLocale.withValue(locale) {
            var selection = UsageSelection()
            selection.selectPeriod(scope)
            return ShareReceipt(
                source: ShareSource(snapshot: snapshot, selection: selection, now: now), options: options)
        }
    }

    private func makeDay(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return Calendar.current.startOfDay(for: Calendar.current.date(from: components)!)
    }

    private func makeSampleSnapshot(today: Date) -> Snapshot {
        let cal = Calendar.current
        var snapshot = Snapshot()
        snapshot.scannedAt = today
        snapshot.days = [
            DailyUsage(
                day: today,
                agent: .codex,
                model: "gpt-6.3-astra",
                usage: Usage(
                    tokens: Tokens(
                        input: 16_700_000, output: 2_000_000, read: 2_280_000_000, write: 0, reasoning: 300_000),
                    requests: 520,
                    cost: 1084.20,
                    pricing: Pricing(explained: 520)
                )
            ),
            DailyUsage(
                day: today,
                agent: .codex,
                model: "gpt-6.2-sol",
                usage: Usage(
                    tokens: Tokens(input: 500_000, output: 120_000, read: 14_000_000),
                    requests: 40,
                    cost: 16.45,
                    pricing: Pricing(explained: 40)
                )
            ),
            DailyUsage(
                day: today,
                agent: .agy,
                model: "gemini-4-neon",
                usage: Usage(
                    tokens: Tokens(input: 320_000, output: 90_000, read: 6_200_000),
                    requests: 85,
                    cost: 6.24,
                    pricing: Pricing(explained: 85)
                )
            ),
            DailyUsage(
                day: cal.date(byAdding: .day, value: -1, to: today)!,
                agent: .claude,
                model: "claude-opus-5-5",
                usage: Usage(
                    tokens: Tokens(input: 400_000, output: 80_000, read: 8_000_000),
                    requests: 60,
                    cost: 42.00,
                    pricing: Pricing(explained: 60)
                )
            ),
            DailyUsage(
                day: cal.date(byAdding: .day, value: -2, to: today)!,
                agent: .codex,
                model: "gpt-6.3-astra",
                usage: Usage(
                    tokens: Tokens(input: 300_000, output: 70_000, read: 6_000_000),
                    requests: 50,
                    cost: 28.00,
                    pricing: Pricing(explained: 50)
                )
            ),
        ]
        return snapshot
    }

    @Test("Today receipt builds cost hero, streak, vs average day, and hierarchical agent breakdown")
    func todayCostReceipt() {
        let today = makeDay(2026, 12, 26)
        let snapshot = makeSampleSnapshot(today: today)
        let receipt = makeReceipt(
            snapshot: snapshot,
            scope: .today,
            now: today,
            options: ShareOptions(metric: .cost)
        )

        #expect(receipt.heading == "今日 AI 用量小票")
        #expect(receipt.heroEyebrow == "API 估算费用")
        #expect(receipt.heroValue == "$1.1K")
        #expect(receipt.metaRows.first?.label == "日期")
        #expect(receipt.trendBars.isEmpty)
        #expect(receipt.kpiRows.first(where: { $0.label == "连续活跃" })?.value == "3 天")
        #expect(receipt.kpiRows.first(where: { $0.label == "有效请求" })?.value == "645")
        #expect(receipt.kpiRows.first(where: { $0.label == "对比活跃日均" }) != nil)
        #expect(receipt.groups.count == 2)
        #expect(receipt.groups[0].agent == .codex)
        #expect(receipt.groups[0].models.count == 2)
        #expect(receipt.summaryRows.first(where: { $0.label == "总 Token" })?.value == "23.2亿")
        #expect(receipt.summaryRows.first(where: { $0.label == "缓存命中率" })?.value == "99.2%")
    }

    @Test("Tokens mode swaps hero to total tokens and moves cost to summary section")
    func tokensModeSwap() {
        let today = makeDay(2026, 12, 26)
        let snapshot = makeSampleSnapshot(today: today)
        let receipt = makeReceipt(
            snapshot: snapshot,
            scope: .today,
            now: today,
            options: ShareOptions(metric: .tokens)
        )

        #expect(receipt.heading == "今日 AI 用量小票")
        #expect(receipt.heroEyebrow == "总 Token 用量")
        #expect(receipt.heroValue == "23.2亿")
        #expect(receipt.heroFootnote.contains("Token"))
        #expect(receipt.breakdownRightHeader == "Token")
        #expect(receipt.summaryRows.first?.label == "API 估算费用")
        #expect(receipt.summaryRows.first?.value == "$1.1K")
        #expect(receipt.plainTextSummary().contains("非实际账单"))
    }

    @Test("Privacy hideCost removes all dollar amounts and hideModels removes all model names")
    func privacyRedactionIsStrict() {
        let today = makeDay(2026, 12, 26)
        let snapshot = makeSampleSnapshot(today: today)
        let receipt = makeReceipt(
            snapshot: snapshot,
            scope: .today,
            now: today,
            options: ShareOptions(metric: .cost, hideCost: true, hideModels: true)
        )

        #expect(receipt.breakdownRightHeader == "Token")
        #expect(!receipt.heroValue.contains("$"))
        #expect(!receipt.heroFootnote.contains("$"))
        #expect(receipt.summaryRows.allSatisfy { !$0.value.contains("$") && !($0.detail?.contains("$") ?? false) })
        #expect(
            receipt.groups.allSatisfy { $0.models.isEmpty && $0.hiddenModelCount == 0 && !$0.valueText.contains("$") })
        let text = receipt.plainTextSummary()
        #expect(!text.contains("$"))
        #expect(!text.contains("gpt-6.3-astra"))
        #expect(!text.contains("gemini-4-neon"))
    }

    @Test("Unpriced and partial-price usage is reported honestly without fabricating zero cost")
    func pricingHonesty() {
        let today = makeDay(2026, 12, 26)
        var unpricedSnapshot = Snapshot(scannedAt: today)
        unpricedSnapshot.days = [
            DailyUsage(
                day: today,
                agent: .pi,
                model: "mystery-model",
                usage: Usage(tokens: Tokens(input: 4000, output: 1000), requests: 3, unpriced: 3)
            )
        ]
        let unpricedReceipt = makeReceipt(
            snapshot: unpricedSnapshot,
            scope: .today,
            now: today,
            options: ShareOptions(metric: .cost)
        )
        #expect(unpricedReceipt.heroValue == "—")
        #expect(unpricedReceipt.heroEyebrow == "暂无报价")

        var partialSnapshot = unpricedSnapshot
        partialSnapshot.days.append(
            DailyUsage(
                day: today,
                agent: .codex,
                model: "gpt-6.3-astra",
                usage: Usage(
                    tokens: Tokens(input: 5000, output: 2000), requests: 2, cost: 1.50, pricing: Pricing(explained: 2))
            )
        )
        let partialReceipt = makeReceipt(
            snapshot: partialSnapshot,
            scope: .today,
            now: today,
            options: ShareOptions(metric: .cost)
        )
        #expect(partialReceipt.heroEyebrow == "已知费用")
        #expect(partialReceipt.heroValue == "$1.50")
        #expect(partialReceipt.pricingNotice?.contains("3") == true)
    }

    @Test("Multi-day week scope populates trend bars and caps dense 12-client breakdowns")
    func weekTrendAndDensityFolding() {
        let today = makeDay(2026, 12, 26)
        let cal = Calendar.current
        var snapshot = Snapshot(scannedAt: today)
        for (idx, agent) in Agent.allCases.enumerated() {
            let day = cal.date(byAdding: .day, value: -(idx % 5), to: today)!
            for m in 0..<4 {
                snapshot.days.append(
                    DailyUsage(
                        day: day,
                        agent: agent,
                        model: "model-\(idx)-\(m)",
                        usage: Usage(
                            tokens: Tokens(input: 10_000 * (idx + 1), output: 2_000 * (m + 1)),
                            requests: 5,
                            cost: Double(idx + 1) * 1.25 + Double(m) * 0.1,
                            pricing: Pricing(explained: 5)
                        )
                    )
                )
            }
        }

        let receipt = makeReceipt(
            snapshot: snapshot,
            scope: .week,
            now: today,
            options: ShareOptions(metric: .cost)
        )

        #expect(receipt.metaRows.first?.label == "周期")
        #expect(receipt.trendBars.count == 7)
        #expect(receipt.groups.count == 5)
        #expect(receipt.hiddenAgentCount == Agent.allCases.count - 5)
        #expect(receipt.hiddenAgentsValueText != nil)
        #expect(receipt.groups.allSatisfy { $0.models.count == 2 && $0.hiddenModelCount == 2 })
    }

    @Test("Empty period renders calm zero state without crashing")
    func emptyPeriodReceipt() {
        let today = makeDay(2026, 12, 26)
        let snapshot = Snapshot(scannedAt: today)
        let receipt = makeReceipt(
            snapshot: snapshot,
            scope: .today,
            now: today,
            options: ShareOptions(metric: .cost)
        )

        #expect(receipt.kpiRows.last?.value == "0")
        #expect(receipt.heroValue == "$0.00")
        #expect(receipt.groups.isEmpty)
        #expect(receipt.emptyBreakdownMessage != nil)
    }

    @Test("ShareTempFiles isolates concurrent exports into UUID subdirectories and cleans stale folders")
    func tempFileIsolationAndCleanup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("NekoShareTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let a = try ShareTempFiles.writeTemporaryPNG(
            data: Data([1, 2, 3]), baseFilename: "Neko/Today:1", rootDirectory: root)
        let b = try ShareTempFiles.writeTemporaryPNG(
            data: Data([4, 5, 6]), baseFilename: "Neko/Today:1", rootDirectory: root)

        #expect(a.directoryURL != b.directoryURL)
        #expect(a.fileURL.lastPathComponent == "Neko-Today-1.png")
        #expect(try Data(contentsOf: a.fileURL) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: b.fileURL) == Data([4, 5, 6]))

        let staleDir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staleDir, withIntermediateDirectories: true)
        let oldDate = Date().addingTimeInterval(-48 * 60 * 60)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: staleDir.path)

        ShareTempFiles.cleanupStaleTransfers(in: root, fileManager: fm, now: Date())
        #expect(!fm.fileExists(atPath: staleDir.path))
        #expect(fm.fileExists(atPath: a.directoryURL.path))
    }

    @Test("A focused day uses the captured client, selection, prices and clock until an explicit update")
    func frozenDrillDown() {
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            let today = makeDay(2026, 12, 26)
            var snapshot = makeSampleSnapshot(today: today)
            let day = snapshot.days[3].day
            var selection = UsageSelection()
            selection.selectPeriod(.week)
            selection.selectDay(day)
            selection.client = .claude
            selection.metric = .cost
            let source = ShareSource(snapshot: snapshot, selection: selection, now: today)
            let options = ShareOptions(metric: source.selection.metric)
            let receipt = ShareReceipt(source: source, options: options)
            #expect(receipt.heading == "昨日 AI 用量小票")
            #expect(source.subtitle == "2026.12.25  ·  Claude Code")
            #expect(receipt.groups.map(\.agent) == [.claude])
            #expect(receipt.suggestedFilename.contains("2026-12-25"))
            #expect(receipt.heroValue == "$42.00")
            #expect(receipt.trendBars.isEmpty)
            #expect(!source.hasUpdate(snapshot))
            snapshot.days = []
            snapshot.rateCardRevision = "new-prices"
            selection.showToday(for: nil)
            #expect(source.hasUpdate(snapshot))
            #expect(ShareReceipt(source: source, options: options) == receipt)
            #expect(source.report.rateCardRevision != snapshot.rateCardRevision)
            let updated = source.updated(with: snapshot, now: today.addingTimeInterval(120))
            #expect(updated.report.selection == day...day)
            #expect(updated.issuedLabel != source.issuedLabel)
            #expect(updated.selection.client == .claude)
            #expect(ShareReceipt(source: updated, options: options).heroValue == "$0.00")
        }
    }

    @Test("A custom range doesn't widen to a preset when switching metrics or applying privacy")
    func customRange() {
        let today = makeDay(2026, 12, 26)
        let snapshot = makeSampleSnapshot(today: today)
        var selection = UsageSelection()
        let dates = snapshot.days[4].day...snapshot.days[3].day
        selection.selectPeriod(.custom(dates))
        selection.client = .codex
        let source = ShareSource(snapshot: snapshot, selection: selection, now: today)
        #expect(source.report.selection == dates)
        #expect(source.dateLabel == "2026.12.24 – 12.25")
        #expect(source.historyDays == 1)
        var options = ShareOptions(metric: .cost, hideCost: true, hideModels: true)
        options.selectMetric(.cost)
        #expect(options.hideCost && options.effectiveMetric == .tokens)
        let hidden = ShareReceipt(source: source, options: options)
        #expect(hidden.trendBars.count == 2)
        #expect(!hidden.plainTextSummary().contains("$"))
        #expect(!hidden.plainTextSummary().contains("gpt"))
        #expect(!hidden.plainTextSummary().contains("Claude"))
        options.hideCost = false
        #expect(options.effectiveMetric == .cost)
        let visible = ShareReceipt(source: source, options: options)
        #expect(visible.heroValue == "$28.00")
        #expect(visible.suggestedFilename == hidden.suggestedFilename)
        #expect(source.selection.metric == .tokens)
    }

    @Test("Cost trend separates unknown, partial, free and inactive days without a token ratio")
    func trendStates() {
        let today = makeDay(2026, 12, 26)
        var snapshot = Snapshot(scannedAt: today)
        func add(_ ago: Int, _ amount: Double, _ missing: Int) {
            let day = Calendar.current.date(byAdding: .day, value: -ago, to: today)!
            let usage = Usage(
                tokens: Tokens(input: 50, read: 25, write: 20), requests: 2, cost: amount, unpriced: missing)
            snapshot.days.append(DailyUsage(day: day, agent: .pi, model: "example", usage: usage))
        }
        add(4, 0, 2)
        add(3, 0, 0)
        add(2, 0, 2)
        add(1, 1, 1)
        add(0, 2, 0)
        let receipt = makeReceipt(snapshot: snapshot, scope: .week, now: today, options: ShareOptions(metric: .cost))
        #expect(receipt.trendBars.map(\.kind) == [.empty, .empty, .unpriced, .zero, .unpriced, .partial, .value])
        #expect(receipt.trendBars.last?.isPeak == true)
        #expect(receipt.trendLegend?.contains("缺价") == true)
        #expect(receipt.heroValue == "$3.00")
        #expect(receipt.plainTextSummary().contains("缓存写入"))
        #expect(receipt.plainTextSummary().contains("缓存读取"))
        let source = ShareSource(snapshot: snapshot, selection: UsageSelection(), now: today)
        #expect(source.averageRatio(.cost) == nil)
        #expect(source.averageRatio(.tokens) == 1)
        let hidden = makeReceipt(
            snapshot: snapshot, scope: .week, now: today, options: ShareOptions(metric: .cost, hideCost: true))
        #expect(!hidden.plainTextSummary().contains("费用"))
        #expect(!hidden.plainTextSummary().contains("缺价"))
        #expect(hidden.trendLegend == nil)
        #expect(hidden.trendBars.last?.kind == .value)
    }

    @Test("Free active days count toward the cost baseline, incomplete scans cannot turn into a false zero")
    func averageAndIncomplete() {
        let today = makeDay(2026, 12, 26)
        var snapshot = makeSampleSnapshot(today: today)
        snapshot.days = [snapshot.days[3], snapshot.days[4]]
        snapshot.days.append(
            DailyUsage(
                day: today, agent: .pi, model: "paid", usage: Usage(tokens: Tokens(input: 20), requests: 1, cost: 7)))
        let free = DailyUsage(
            day: snapshot.days[1].day, agent: .codex, model: "free",
            usage: Usage(tokens: Tokens(input: 20), requests: 1, pricing: Pricing(free: 1)))
        snapshot.days[1] = free
        let source = ShareSource(snapshot: snapshot, selection: UsageSelection(), now: today)
        #expect(source.averageRatio(.cost) == 7 / (49.0 / 3))
        snapshot.days = []
        snapshot.sources[.codex] = SourceStatus(accessible: false)
        let incomplete = makeReceipt(
            snapshot: snapshot, scope: .today, now: today, options: ShareOptions(metric: .cost))
        #expect(incomplete.heroValue == "—")
        #expect(incomplete.plainTextSummary().contains("未能完整读取"))
    }

    @Test("Monthly receipt labels identify the year and month in the receipt language")
    func monthlyLabels() {
        let today = makeDay(2027, 3, 1)
        let snapshot = makeSampleSnapshot(today: today)
        let scope = Period.custom(makeDay(2026, 12, 1)...today)
        let english = makeReceipt(
            snapshot: snapshot, scope: scope, now: today, options: ShareOptions(metric: .tokens),
            locale: Locale(identifier: "en_GB"))
        let chinese = makeReceipt(snapshot: snapshot, scope: scope, now: today, options: ShareOptions(metric: .tokens))
        #expect(english.trendBars.map(\.label) == ["Dec 2026", "Jan 2027", "Feb 2027", "Mar 2027"])
        #expect(chinese.trendBars.map(\.label) == ["26/12", "27/1", "27/2", "27/3"])
        #expect(english.suggestedFilename == chinese.suggestedFilename)
    }

    @Test("Receipts retain cross-year calendar dates and the original price revision through midnight")
    func crossYearReceipt() {
        let today = makeDay(2027, 1, 1)
        let snapshot = makeSampleSnapshot(today: today)
        var selection = UsageSelection()
        selection.selectPeriod(.week)
        let source = ShareSource(snapshot: snapshot, selection: selection, now: today)
        let receipt = ShareReceipt(source: source, options: ShareOptions(metric: .tokens))
        #expect(source.dateLabel == "2026.12.26 – 2027.01.01")
        #expect(receipt.suggestedFilename == "Neko-Receipt-2026-12-26_2027-01-01")
        #expect(receipt.trendBars.first?.label == "12/26")
        #expect(receipt.trendBars.last?.label == "1/1")
        let next = source.updated(with: snapshot, now: makeDay(2027, 1, 2))
        #expect(next.dateLabel == "2026.12.27 – 2027.01.02")
        #expect(source.report.rateCardRevision == snapshot.rateCardRevision)
        #expect(ShareReceipt(source: source, options: ShareOptions(metric: .tokens)) == receipt)
    }

    @Test("Model privacy never affects totals or removes the current client, and permits a cost-only receipt")
    func modelPrivacy() {
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            let today = makeDay(2026, 12, 26)
            let snapshot = makeSampleSnapshot(today: today)
            var selection = UsageSelection()
            selection.client = .codex
            let source = ShareSource(snapshot: snapshot, selection: selection, now: today)
            let original = ShareReceipt(source: source, options: ShareOptions(metric: .cost))
            let hidden = ShareReceipt(source: source, options: ShareOptions(metric: .cost, hideModels: true))
            #expect(original.heroValue == hidden.heroValue)
            #expect(hidden.heroValue.contains("$"))
            #expect(hidden.groups.map(\.agent) == [.codex])
            #expect(hidden.groups.first?.models.isEmpty == true)
            #expect(!hidden.plainTextSummary().contains("gpt-"))
            #expect(hidden.plainTextSummary().contains("非实际账单"))
        }
    }

    @Test("Small billable use is distinct from free and unknown amounts")
    func lowCost() {
        let day = makeDay(2026, 12, 26)
        func receipt(amount: Double, unknown: Bool = false) -> ShareReceipt {
            let row = DailyUsage(
                day: day, agent: .codex, model: "example",
                usage: Usage(tokens: Tokens(input: 2), requests: 1, cost: amount, unpriced: unknown ? 1 : 0))
            return makeReceipt(
                snapshot: Snapshot(days: [row], scannedAt: day), scope: .week, now: day,
                options: ShareOptions(metric: .cost))
        }
        #expect(receipt(amount: 0.0001).heroValue == "<$0.01")
        #expect(receipt(amount: 0).heroValue == "$0.00")
        #expect(receipt(amount: 0, unknown: true).heroValue == "—")
        #expect(receipt(amount: 0, unknown: true).trendBars.last?.kind == .unpriced)
        #expect(receipt(amount: 0, unknown: true).trendDetail.isEmpty)
    }
}
