import Foundation
import Testing

extension UsageTests {
    @Test func jsonlCursorsAdvanceOnlyAfterDecodingTheTail() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let cases: [(Agent, String)] = [
            (.codex, #"{"type":"turn_context","timestamp":"2026-12-01T12:00:00Z","payload":{"model":"gpt-5.2"}}"#),
            (.claude, #"{"type":"assistant","message":{"role":"assistant","usage":{"input_tokens":2}}}"#),
            (.pi, #"{"type":"message","message":{"role":"assistant","usage":{"input":2}}}"#),
            (.agy, #"{"step_index":1,"input_tokens":5}"#),
            (.dsh, #"{"type":"session","seedLength":3}"#),
            (.kimi, #"{"type":"llm.request","kind":"compaction"}"#),
            (.workbuddy, #"{"type":"function_call","usage":{"input_tokens":3}}"#),
            (.zcode, #"{"role":"assistant","usage":{"input":3}}"#),
        ]
        for (agent, row) in cases {
            let url = try log("{}\n" + row.dropLast(), in: home, path: "\(agent.rawValue).jsonl")
            let fileBeforeAppend = try #require(SourceFile(url, agent: agent))
            let partial = try LogParser.parse(fileBeforeAppend, from: FileCursor())
            #expect(partial.cursor.offset == 3 && partial.cursor.skipped == 0)
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("}".utf8))
            try handle.close()
            let file = try #require(SourceFile(url, agent: agent))
            let complete = try LogParser.parse(file, from: partial.cursor)
            #expect(complete.cursor.offset == file.size && complete.cursor.skipped == 0)
        }
    }

    @Test func codexSnapshotWithoutTrailingNewlineIsConsumedOnce() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let first = """
            {"type":"token_usage_record","timestamp":"2026-12-01T12:00:01Z","payload":{"response_id":"one","usage":{"input_tokens":10,"output_tokens":2}}}
            {"type":"event_msg","timestamp":"2026-12-01T12:00:02Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":10,"output_tokens":2}}}}
            """
        let file = try log(first, in: home, path: ".codex/sessions/live.jsonl")
        let initial = try await UsageIndex(home: home, folder: folder).refresh()
        #expect(initial.days.totalUsage.tokens.total == 12)

        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let next =
            #"{"type":"token_usage_record","timestamp":"2026-12-01T12:00:03Z","payload":{"response_id":"two","usage":{"input_tokens":7}}}"#
        try handle.write(contentsOf: Data(("\n" + next.dropLast()).utf8))
        let index = UsageIndex(home: home, folder: folder)
        let partial = try await index.refresh()
        #expect(partial.days == initial.days)
        #expect(!partial.incomplete)
        try handle.write(contentsOf: Data("}\n".utf8))
        let warm = try await index.refresh(changes: UsageChanges(files: [file: .codex]))
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(warm.days == cold.days)
        #expect(warm.days.totalUsage.requests == 2)
        #expect(warm.days.totalUsage.tokens.total == 19)
    }

    @Test func codexCacheAliasesSurviveIncrementalReadsAndIndexUpgrade() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let file = try log(
            """
            {"type":"turn_context","timestamp":"2026-12-01T12:00:00Z","payload":{"model":"gpt-5.2"}}
            {"type":"token_usage_record","timestamp":"2026-12-01T12:00:01Z","payload":{"response_id":"a","usage":{"input_tokens":100,"cache_read_input_tokens":80,"output_tokens":10},"thread_token_usage":{"input_tokens":100,"cache_read_input_tokens":80,"output_tokens":10}}}
            """ + "\n", in: home, path: ".codex/sessions/cache.jsonl")
        let first = try await index.refresh().days.totalUsage
        #expect(first.tokens == Tokens(input: 20, output: 10, read: 80))

        let appended = """
            {"type":"event_msg","timestamp":"2026-12-01T12:00:02Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":150,"cached_input_tokens":100,"cache_read_input_tokens":90,"output_tokens":15}}}}
            {"type":"event_msg","timestamp":"2026-12-01T12:00:03Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":50,"cached_input_tokens":30,"cache_read_input_tokens":40,"output_tokens":5},"total_token_usage":{"input_tokens":200,"cached_input_tokens":140,"output_tokens":20}}}}
            """
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((appended + "\n").utf8))
        try handle.close()
        let warm = try await index.refresh().days
        let total = warm.totalUsage
        #expect(total.requests == 3)
        #expect(total.tokens == Tokens(input: 60, output: 20, read: 140))
        #expect(abs(total.cost - 0.0004095) < 1e-12)
        try saveReplay("cumulative", file: file, index: folder)
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(cold.days == warm)

        let db = try SQLite(folder.appending(path: UsageStore.filename))
        try db.execute("UPDATE revisions SET parser=2; UPDATE events SET input=input+read, read=0")
        let upgraded = try await UsageIndex(home: home, folder: folder).refresh()
        #expect(upgraded.days == warm)
        #expect(try !UsageStore(folder: folder).revisionsChanged)
    }

    @Test func codexPricesRequestsBeforeRollupAndToleratesIncompleteSnapshots() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let catalog = try comparisonCatalog()
        func checkExport(_ snapshot: Snapshot, costs: [Double], csvCost: String) async throws {
            let repriced = try await index.reprice(snapshot, using: catalog)
            #expect(repriced.days == snapshot.days)
            let db = try SQLite(folder.appending(path: UsageStore.filename), readOnly: true)
            let rows = try db.prepare("SELECT cost FROM events ORDER BY time")
            for amount in costs {
                try #require(try rows.step())
                #expect(abs(rows.number(0) - amount) < 1e-12)
            }
            #expect(try !rows.step())
            for sample in [snapshot, repriced] {
                let report = Report(
                    days: sample.days, period: .all, agent: nil, focus: nil,
                    now: RateCard.geminiFlashChange, rateCardRevision: sample.rateCardRevision,
                    catalog: sample.rateCardRevision == snapshot.rateCardRevision ? nil : catalog)
                #expect(report.hasMatchingRates && report.total.requests == costs.count)
                #expect(abs(report.total.cost - costs.reduce(0, +)) < 1e-12)
                #expect(report.csv.contains(",301000,\(csvCost),0,"))
                #expect(report.csv.hasSuffix(",\(sample.rateCardRevision)\r\n"))
            }
        }
        let response = """
            {"type":"turn_context","timestamp":"2026-12-01T12:00:00Z","payload":{"model":"gpt-6.3-astra"}}
            {"type":"token_usage_record","timestamp":"2026-12-01T12:00:01Z","payload":{"response_id":"long","usage":{"input_tokens":300000,"cached_input_tokens":290000,"output_tokens":1000,"reasoning_output_tokens":100}}}
            """ + "\n"
        let file = try log(response, in: home, path: ".codex/sessions/test.jsonl")
        let standalone = try await index.refresh()
        try saveReplay("standalone", file: file, index: folder)
        let sparse =
            response + """
                {"type":"event_msg","timestamp":"2026-12-01T12:00:02Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":300000,"output_tokens":1000},"total_token_usage":{"total_tokens":301000}}}}
                """ + "\n"
        try sparse.write(to: file, atomically: true, encoding: .utf8)
        let single = try await index.refresh()
        #expect(single.days == standalone.days)
        let long = single.days.totalUsage
        #expect(long.requests == 1)
        #expect(long.tokens == Tokens(input: 10000, output: 900, read: 290000, reasoning: 100))
        #expect(long.pricing.longRequests == 1)
        #expect(abs(long.cost - 0.452) < 1e-12)
        #expect(abs(long.pricing.surcharge - 0.216) < 1e-12)
        #expect(abs(long.pricing.cacheCost - 0.232) < 1e-12)
        try await checkExport(single, costs: [0.452], csvCost: "0.45200000")
        try saveReplay("sparse", file: file, index: folder)

        let halves = """
            {"type":"event_msg","timestamp":"2026-12-01T12:00:03Z","payload":{"type":"token_count","info":{"model":"gpt-6.3-astra","last_token_usage":{"input_tokens":150000,"cached_input_tokens":145000,"output_tokens":500,"reasoning_output_tokens":50}},"rate_limits":{"primary":{"used_percent":"bad"}}}}
            {"type":"token_usage_record","timestamp":"2026-12-01T12:00:04Z","payload":{"response_id":"short","model":"gpt-6.3-astra","usage":{"input_tokens":150000,"cached_input_tokens":145000,"output_tokens":500,"reasoning_output_tokens":50}}}
            """
        try halves.write(to: file, atomically: true, encoding: .utf8)
        let split = try await index.refresh()
        let short = split.days.totalUsage
        #expect(short.requests == 2)
        #expect(short.tokens == long.tokens)
        #expect(short.pricing.longRequests == 0)
        #expect(abs(short.cost - 0.236) < 1e-12)
        #expect(abs(long.cost - long.pricing.surcharge - short.cost) < 1e-12)
        #expect(!split.incomplete && split.quotas.isEmpty)
        try await checkExport(split, costs: [0.118, 0.118], csvCost: "0.23600000")
        try saveReplay("halves", file: file, index: folder)
    }

    @Test func streamingReplyKeepsTheFinalDayAndMatchesColdRebuild() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        let partial =
            #"{"type":"assistant","timestamp":"2026-10-01T10:00:00Z","message":{"role":"assistant","id":"reply","model":"claude-opus-5-5","usage":{"input_tokens":2,"output_tokens":3}}}"#
        let file = try log(partial + "\n", in: home, path: ".claude/projects/test/session.jsonl")
        #expect(try await index.refresh().days.totalUsage.tokens.total == 5)
        let final = partial.replacingOccurrences(of: "10-01", with: "10-02")
            .replacingOccurrences(of: #""output_tokens":3"#, with: #""output_tokens":7"#)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((final + "\n").utf8))
        try handle.close()
        let warm = try await index.refresh()
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        let date = try #require(Timestamp.parse("2026-10-02T10:00:00Z"))
        #expect(warm.days == cold.days)
        #expect(warm.days.count == 1)
        #expect(warm.days.first?.day == Calendar.current.startOfDay(for: date))
        #expect(warm.days.totalUsage.tokens.total == 9)
        #expect(warm.days.totalUsage.requests == 1)
        try saveReplay("streaming", file: file, index: home.appending(path: "index"))
    }

    @Test func earlierReplayCanReplaceTheLastOfSeveralCopies() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        func row(_ day: String, _ id: String, _ output: Int) -> String {
            """
            {"type":"token_usage_record","timestamp":"2026-10-\(day)T10:00:00Z","payload":{"response_id":"\(id)","usage":{"output_tokens":\(output)}}}
            """ + "\n"
        }
        let old = try log(row("01", "before", 1) + row("03", "shared", 2), in: home, path: ".codex/sessions/a.jsonl")
        let recent = try log(row("08", "shared", 4) + row("10", "after", 1), in: home, path: ".codex/sessions/b.jsonl")
        #expect(try await index.refresh().days.totalUsage.tokens.total == 6)
        for (file, extra) in [(old, row("04", "shared", 7)), (recent, row("06", "middle", 3))] {
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(extra.utf8))
            try handle.close()
        }
        let edits = UsageChanges(files: [old: .codex, recent: .codex])
        let updated = try await index.refresh(changes: edits)
        let rebuilt = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(updated.days == rebuilt.days)
        #expect(updated.days.map { $0.usage.tokens.total } == [1, 3, 7, 1])
    }

    @Test func codexDistinguishesAdvancingTotalsFromSparseReplays() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try log(
            """
            {"type":"token_usage_record","timestamp":"2026-12-01T00:00:01Z","payload":{"response_id":"first","usage":{"input_tokens":20,"cached_input_tokens":18,"output_tokens":4},"thread_token_usage":{"input_tokens":20,"output_tokens":4}}}
            {"type":"event_msg","timestamp":"2026-12-01T00:00:02Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":20,"output_tokens":4},"total_token_usage":{"input_tokens":40,"output_tokens":8,"total_tokens":48}}}}
            {"type":"event_msg","timestamp":"2026-12-01T00:00:03Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":20,"output_tokens":4},"total_token_usage":{"total_tokens":48}}}}
            """, in: home, path: ".codex/sessions/example.jsonl")
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        let total = try await index.refresh().days.totalUsage
        #expect(total.requests == 2)
        #expect(total.tokens == Tokens(input: 22, output: 8, read: 18))
    }

    @Test func interruptedRefreshDoesNotReuseAnOutdatedRollup() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let row =
            #"{"type":"token_usage_record","timestamp":"2026-12-01T00:00:01Z","payload":{"response_id":"first","usage":{"input_tokens":8}}}"#
        try log(row, in: home, path: ".codex/sessions/first.jsonl")
        #expect(try await index.refresh().days.totalUsage.requests == 1)
        for name in ["second", "third"] {
            try log(row.replacingOccurrences(of: "first", with: name), in: home, path: ".codex/sessions/\(name).jsonl")
        }
        let db = try SQLite(folder.appending(path: UsageStore.filename))
        try db.execute(
            """
            CREATE TRIGGER stop_scan BEFORE INSERT ON files WHEN (SELECT COUNT(*) FROM files)=2
            BEGIN SELECT RAISE(ABORT, 'interrupted'); END;
            """)
        await #expect(throws: SQLite.Failure.self) { try await index.refresh() }
        try db.execute("DROP TRIGGER stop_scan")
        let saved = try UsageStore(folder: folder).entries()
        #expect(saved.count == 2)
        // Leave only the files whose transactions committed. The retry will
        // have no changes to parse but must include both committed events.
        let unsaved = try #require(SourceFile.discover(home: home).files.first { saved[$0.key] == nil })
        try FileManager.default.removeItem(at: unsaved.url)
        let retry = try await index.refresh()
        #expect(retry.days.totalUsage.requests == 2)
    }

    @Test func priceOnlyRefreshKeepsUnscannedLogsAndReportRevisionsSeparate() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let row =
            #"{"type":"message","id":"one","timestamp":"2026-12-20T10:00:00Z","message":{"role":"assistant","model":"new-model","usage":{"input":1000000}}}"#
        let file = try log(row, in: home, path: ".pi/agent/sessions/test.jsonl")
        let first = try await index.refresh()
        #expect(first.days.totalUsage.unpriced == 1)
        let extra = row.replacingOccurrences(of: "one", with: "two")
        try Data((row + "\n" + extra).utf8).write(to: file)
        let catalog = PricingCatalog.merge(
            openRouter: ["new-model": RemoteRate(base: RateCard(2, 3, 1))], modelsDev: [:])
        let priced = try await index.reprice(first, using: catalog)
        #expect(priced.days.totalUsage.cost == 2 && priced.days.totalUsage.requests == 1)
        #expect(priced.scannedAt == first.scannedAt && priced.sources == first.sources && priced.quotas == first.quotas)
        #expect(priced.rateCardRevision == RateCard.revision(for: catalog))
        #expect(try !UsageStore(folder: folder, catalog: catalog).revisionsChanged)
        let day = try #require(priced.days.first?.day)
        let report = UsageSelection().report(in: priced.days, now: day, rateCardRevision: priced.rateCardRevision)
        let next = try await index.refresh()
        #expect(next.days.totalUsage.requests == 2 && next.days.totalUsage.unpriced == 2)
        #expect(report.csv.hasSuffix(",\(priced.rateCardRevision)\r\n"))
        #expect(report.csv.contains(",2.00000000,"))
        #expect(next.rateCardRevision != report.rateCardRevision)
    }

    @Test func incompleteSyncPreservesIndexedAmountsReportsAndCacheUntilFullUpdate() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let date = try #require(Timestamp.parse("2026-12-14T12:00:00Z"))
        let logText = """
            {"type":"message","id":"one","timestamp":"2026-12-14T12:00:00Z","message":{"role":"assistant","model":"gpt-5.4","usage":{"input":300000}}}
            {"type":"message","id":"two","timestamp":"2026-12-14T12:00:00Z","message":{"role":"assistant","model":"qwen3-coder-flash","usage":{"input":300000}}}
            """
        let file = try log(logText, in: home, path: ".pi/agent/sessions/test.jsonl")
        let initial = try await index.refresh()
        let a = try PricingSample.catalog(fetchedAt: date)
        var active = a
        var snapshot = try await index.reprice(initial, using: a)
        let url = index.pricingCacheURL
        let bytes = try Data(contentsOf: url)
        let db = try SQLite(folder.appending(path: UsageStore.filename), readOnly: true)
        func check(_ expected: PricingCatalog, _ qwenUSD: Double, _ total: Double) throws -> Report {
            let revision = RateCard.revision(for: expected)
            let version = try db.prepare("SELECT parser,rate_card FROM revisions WHERE rowid=1")
            try #require(try version.step())
            #expect(version.int(0) == LogParser.revision && version.text(1) == revision)
            let rows = try db.prepare("SELECT model,cost,input,cache_cost,surcharge FROM events ORDER BY model")
            for (key, usd, base) in [("gpt-5.4", 1.5, 0.75), ("qwen3-coder-flash", qwenUSD, 0.09)] {
                try #require(try rows.step())
                #expect(rows.text(0) == key && rows.number(1) == usd && rows.int(2) == 300_000)
                #expect(rows.number(3) == 0 && abs(rows.number(4) - (usd - base)) < 1e-12)
            }
            #expect(try !rows.step())
            #expect(active == expected && snapshot.rateCardRevision == revision)
            #expect(PricingCatalog.load(from: url) == expected)
            let report = UsageSelection().report(
                in: snapshot.days, now: date, rateCardRevision: snapshot.rateCardRevision)
            #expect(report.total.requests == 2 && report.total.unpriced == 0 && report.total.cost == total)
            #expect(report.total == snapshot.days.totalUsage && snapshot.scannedAt == initial.scannedAt)
            #expect(
                report.csv.contains(",1.50000000,0,")
                    && report.csv.contains(qwenUSD == 0.48 ? ",0.48000000,0," : ",0.60000000,0,"))
            #expect(report.csv.components(separatedBy: ",\(revision)\r\n").count == 3)
            return report
        }
        let original = try check(a, 0.48, 1.98)
        let append = logText.replacingOccurrences(of: "one", with: "three").replacingOccurrences(
            of: "two", with: "four")
        try Data((logText + "\n" + append).utf8).write(to: file)
        for (long, qwen) in [(false, false), (false, true), (true, false)] {
            do {
                let b = try PricingSample.catalog(long: long, qwen: qwen, replacing: active)
                snapshot = try await index.reprice(snapshot, using: b)
                active = b
                Issue.record("Incomplete candidate was activated")
            } catch is PricingCatalog.Rejection {}
            #expect(try Data(contentsOf: url) == bytes)
            #expect(try check(a, 0.48, 1.98).csv == original.csv)
        }
        let c = try PricingSample.catalog(top: 2, replacing: active, fetchedAt: date.addingTimeInterval(60))
        snapshot = try await index.reprice(snapshot, using: c)
        active = c
        let current = try check(c, 0.60, 2.10)
        #expect(original.csv.contains(",0.48000000,") && original.csv.hasSuffix(",\(RateCard.revision(for: a))\r\n"))
        let same = try PricingSample.catalog(top: 2, replacing: c, fetchedAt: date.addingTimeInterval(120))
        #expect(same.revision == c.revision && same.fetchedAt > c.fetchedAt)
        try same.save(to: url)
        active = same
        #expect(try check(same, 0.60, 2.10).csv == current.csv)
        // Restore the last trusted snapshot, then reapply the verified upgrade.
        snapshot = try await index.reprice(snapshot, using: a)
        active = a
        #expect(try check(a, 0.48, 1.98).csv == original.csv)
        snapshot = try await index.reprice(snapshot, using: c)
        active = c
        #expect(try check(c, 0.60, 2.10).csv == current.csv)
        #expect(try await index.refresh().days.totalUsage.requests == 4)
    }

    @Test func repricingKeepsCatalogAndIndexTogetherOnSaveAndCommitFailures() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        try log(
            #"{"type":"message","id":"one","timestamp":"2026-12-20T10:00:00Z","message":{"role":"assistant","model":"sample","usage":{"input":1000000}}}"#,
            in: home, path: ".pi/agent/sessions/test.jsonl")
        let original = try await index.refresh()
        let old = PricingCatalog.merge(
            openRouter: ["sample": RemoteRate(base: RateCard(1, 2, 1))],
            modelsDev: ["sample": RemoteRate(base: RateCard(1, 2, 1))],
            fetchedAt: Date.now.addingTimeInterval(-600))
        let new = PricingCatalog.merge(
            openRouter: ["sample": RemoteRate(base: RateCard(5, 2, 1))],
            modelsDev: ["sample": RemoteRate(base: RateCard(5, 2, 1))])
        let first = try await index.reprice(original, using: old)
        let cache = index.pricingCacheURL
        let bytes = try Data(contentsOf: cache)
        let db = try SQLite(folder.appending(path: UsageStore.filename))
        func checkOriginal() throws {
            let rows = try db.prepare("SELECT rate_card, (SELECT SUM(cost) FROM events) FROM revisions")
            try #require(try rows.step())
            #expect(rows.text(0) == first.rateCardRevision && rows.number(1) == 1)
            #expect(try Data(contentsOf: cache) == bytes)
            #expect(PricingCatalog.load(from: cache) == old)
        }
        try checkOriginal()

        // The candidate rollup sees the new amount, but cancellation must
        // still be able to roll back both the amount and its revision.
        #expect(throws: CancellationError.self) {
            _ = try UsageStore(folder: folder, catalog: new) { candidate in
                #expect(try candidate.days().totalUsage.cost == 5)
                throw CancellationError()
            }
        }
        try checkOriginal()

        // The open WAL stays writable, but an atomic replacement needs a new file.
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        await #expect(throws: CocoaError.self) { try await index.reprice(first, using: new) }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try checkOriginal()

        // Deferred keys are checked at COMMIT, after the JSON replacement.
        try db.execute(
            """
            CREATE TABLE reject_commit (id TEXT REFERENCES files(id) DEFERRABLE INITIALLY DEFERRED);
            CREATE TRIGGER reject_price AFTER INSERT ON revisions
            BEGIN INSERT INTO reject_commit VALUES ('missing'); END;
            """)
        await #expect(throws: SQLite.Failure.self) { try await index.reprice(first, using: new) }
        try checkOriginal()
        try fm.removeItem(at: cache)
        await #expect(throws: SQLite.Failure.self) { try await index.reprice(first, using: new) }
        #expect(!fm.fileExists(atPath: cache.path))
        try db.execute("DROP TRIGGER reject_price")
        let updated = try await index.reprice(first, using: new)
        #expect(updated.days.totalUsage.cost == 5 && updated.scannedAt == first.scannedAt)
        #expect(PricingCatalog.load(from: cache) == new)
        #expect(try !UsageStore(folder: folder, catalog: new).revisionsChanged)
    }

    @Test func cacheRestoreCanRetryAfterWriteFailureWithoutLosingOriginalBytes() throws {
        let folder = try temporaryHome()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appending(path: "pricing-catalog.json")
        let previous = try PricingSample.catalog(fetchedAt: .now.addingTimeInterval(-60))
        try previous.save(to: file)
        let bytes = try Data(contentsOf: file)
        let restore = UsageIndex.CacheRestore(url: file, previous: bytes)
        let next = try PricingSample.catalog(top: 2)
        try next.save(to: file)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        #expect(throws: CocoaError.self) { try restore.restore() }
        #expect(PricingCatalog.load(from: file) == next)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try restore.restore()
        #expect(try Data(contentsOf: file) == bytes)
        #expect(PricingCatalog.load(from: file) == previous)
    }

    @Test func cacheDurationsAndProviderEvidenceSurviveRepricing() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let path = ".workbuddy/projects/example/session.jsonl"
        let raw =
            #"{"type":"function_call","timestamp":1796126400000,"providerData":{"messageId":"a","model":"GPT-6.3-Astra","rawUsage":{"input_tokens":12000,"input_tokens_details":{"cached_tokens":4000,"cache_write_tokens":7000,"cache_write_tokens_details":{"ttl_30m_tokens":3000,"ttl_12h_tokens":4000}},"output_tokens":100,"total_tokens":12100}}}"#
        try log(raw + "\n", in: home, path: path)
        let first = try await index.refresh()
        #expect(first.days.totalUsage.tokens == Tokens(input: 1000, output: 100, read: 4000, write: 7000))
        #expect(abs(first.days.totalUsage.cost - 0.1236) < 1e-12)
        #expect(abs(first.days.totalUsage.pricing.cacheCost - 0.1116) < 1e-12)
        try log(
            """
            {"type":"assistant","timestamp":"2026-12-01T12:00:01Z","message":{"id":"b","role":"assistant","model":"claude-opus-5-5","usage":{"cache_creation_input_tokens":100,"cache_creation":{"ephemeral_5m_input_tokens":60,"ephemeral_1h_input_tokens":40}}}}
            """, in: home, path: ".claude/projects/test/session.jsonl")
        try log(
            """
            {"type":"session_meta","timestamp":"2026-12-01T12:00:00Z","payload":{"model_provider":"openai","id":"x"}}
            {"type":"token_usage_record","timestamp":"2026-12-01T12:00:02Z","payload":{"response_id":"c","model":"gpt-6.3-astra","usage":{"input_tokens":7000,"cache_write_input_tokens":7000}}}
            """, in: home, path: ".codex/sessions/test.jsonl")
        try log(
            #"{"type":"message","timestamp":"2026-12-01T12:00:03Z","message":{"role":"assistant","model":"original","responseModel":"kimi-k3.1-pro","provider":"alibaba","usage":{"input":1000000}}}"#,
            in: home, path: ".pi/agent/sessions/test.jsonl")
        let all = try await index.refresh()
        #expect(abs(all.days.totalUsage.cost - (0.1236 + 0.00062 + 0.07 + 2)) < 1e-12)
        let catalog = try comparisonCatalog()
        let updated = try await index.reprice(all, using: catalog)
        #expect(updated.days == all.days && updated.scannedAt == all.scannedAt)
        let altered = RemoteRate(
            base: RateCard(9, 40, 0.4, write: 10), tiers: [272_000: RateCard(16, 60, 0.8, write: 20)])
        let incompatible = PricingCatalog.merge(openRouter: [:], modelsDev: ["gpt-6.3-astra": altered])
        let saved = try Data(contentsOf: index.pricingCacheURL)
        await #expect(throws: PricingCatalog.Rejection.rules) {
            try await index.reprice(updated, using: incompatible)
        }
        #expect(try Data(contentsOf: index.pricingCacheURL) == saved)
        let restarted = try await UsageIndex(home: home, folder: folder).refresh()
        #expect(restarted.days == all.days)
        let db = try SQLite(folder.appending(path: UsageStore.filename), readOnly: true)
        let rows = try db.prepare(
            """
            SELECT raw_model,provider,write_5m,hour_writes,write_30m,write_12h,write
            FROM events ORDER BY time
            """)
        var actual: [[String]] = []
        while try rows.step() { actual.append((0..<7).map { rows.text(Int32($0)) }) }
        #expect(
            actual == [
                ["GPT-6.3-Astra", "", "0", "0", "3000", "4000", "7000"],
                ["", "", "60", "40", "0", "0", "100"],
                ["", "openai", "0", "0", "0", "0", "7000"],
                ["original", "alibaba", "0", "0", "0", "0", "0"],
            ])
        let rules = try db.prepare(
            """
            SELECT rule FROM price_rules JOIN events ON price_rules.id=events.rule_id
            WHERE events.agent='workbuddy'
            """)
        try #require(try rules.step())
        let rule = try JSONDecoder().decode(RateCard.Rule.self, from: Data(rules.text(0).utf8))
        #expect(rule.source == .builtin && rule.key == "gpt-6.3-astra" && rule.twelveHourPrice == 20)
        #expect(all.days.totalUsage.pricing.twelveHourWrites == 4000)
        #expect(all.days.totalUsage.pricing.unknownWrites == 7000)
        var cursor = FileCursor()
        for invalid in ["-1", "true", "3999", "5000", "1.25"] {
            let line = raw.replacingOccurrences(of: #""ttl_12h_tokens":4000"#, with: #""ttl_12h_tokens":\#(invalid)"#)
            let event = try #require(AgentLog.parse(Data(line.utf8), agent: .workbuddy, key: "a", cursor: &cursor))
            #expect(event.twelveHourWrites == 0 && event.halfHourWrites == 0 && event.tokens.write == 7000)
        }
        let overflow = raw.replacingOccurrences(of: "12000", with: "5000")
        let bounded = try #require(AgentLog.parse(Data(overflow.utf8), agent: .workbuddy, key: "a", cursor: &cursor))
        #expect(bounded.tokens.prompt == 5000 && bounded.tokens.write == 1000 && bounded.twelveHourWrites == 0)
        let long = try #require(
            Generation(
                id: "x", date: .now, model: "gpt-6.3-astra", tokens: Tokens(input: 270000, write: 3000),
                provider: "https://example.invalid/account", halfHourWrites: 1000, twelveHourWrites: 2000))
        #expect(long.provider == nil && long.rule?.above == 272000)
        #expect(long.cost == 4.42 && long.cacheCost == 0.1 && long.surcharge == 2.21)
        let other = try #require(
            Generation(id: "y", date: .now, model: "claude-opus-5-5", tokens: Tokens(write: 30), twelveHourWrites: 30))
        #expect(other.cost == nil && other.rule?.twelveHourPrice == nil)
    }

    @Test func rebuildingTheNewIndexKeepsLegacyImportsAndRollbackFiles() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let old = try log("", in: home, path: "index/usage-v4.sqlite")
        let previous = try SQLite(old)
        try previous.execute(
            """
            PRAGMA user_version=4;
            CREATE TABLE revisions(parser INTEGER NOT NULL,rate_card TEXT NOT NULL);
            INSERT INTO revisions VALUES(6,'2026-12-24.2');
            CREATE TABLE events(file TEXT,event TEXT,agent TEXT,model TEXT,time INTEGER,input INTEGER,output INTEGER,
                read INTEGER,write INTEGER,reasoning INTEGER,cost REAL,price_source INTEGER,aggregate_record INTEGER,
                surcharge REAL,cache_cost REAL,cache_savings REAL,hour_writes INTEGER NOT NULL,
                PRIMARY KEY(file,event)) WITHOUT ROWID;
            INSERT INTO events VALUES('file','event','cursor','auto',1796126400,0,0,0,50,0,0.25,1,0,NULL,NULL,NULL,0);
            """)
        let quota = try log("{}", in: home, path: "index/claude-limits.json")
        let legacy = CursorUsage.Record(
            date: Date(timeIntervalSince1970: 1796126400), model: "auto", tokens: Tokens(write: 50), usd: 0.25)
        let bytes = try JSONEncoder().encode([legacy])
        let file = try log(String(decoding: bytes, as: UTF8.self), in: home, path: "index/Cursor/old.scopeusage")
        for _ in 0..<2 {
            let result = try await UsageIndex(home: home, folder: folder).refresh()
            #expect(result.days.totalUsage.requests == 1 && result.days.totalUsage.cost == 0.25)
            #expect(result.days.totalUsage.pricing.unknownWrites == 50)
        }
        #expect(try Data(contentsOf: file) == bytes)
        let rollback = try SQLite(old, readOnly: true)
            .prepare("SELECT parser,rate_card,write,cost FROM revisions,events")
        try #require(try rollback.step())
        #expect(rollback.int(0) == 6 && rollback.text(1) == "2026-12-24.2")
        #expect(rollback.int(2) == 50 && rollback.number(3) == 0.25)
        #expect(try !rollback.step())
        #expect(try String(contentsOf: quota, encoding: .utf8) == "{}")
    }

    @Test func promotionAndCacheWritesSurviveAppendRestartRebuildAndReprice() async throws {
        let standard = RemoteRate(base: RateCard(1.5, 7.5, 0.15))
        let catalog = PricingCatalog.merge(
            openRouter: ["gemini-3.6-flash": standard, "gemini-3.7-flash": standard, "gemini-3.8-flash": standard],
            modelsDev: ["kimi-k3.1-pro": RemoteRate(base: RateCard(2, 10, 0.2, write: 2))])
        try await checkHistoricalRepricing(using: catalog)
    }

    func checkHistoricalRepricing(using catalog: PricingCatalog) async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let names = ["gemini-3.6-flash", "gemini-3.7-flash", "gemini-3.8-flash"]
        let timestamps = ["2026-12-31T23:59:59Z", "2027-01-01T00:00:00Z"]
        func messages(_ time: String) -> String {
            names.map { model in
                #"{"type":"message","id":"\#(model)-\#(time)","timestamp":"\#(time)","message":{"role":"assistant","model":"\#(model)","usage":{"input":1000000}}}"#
            }.joined(separator: "\n") + "\n"
        }
        let file = try log(messages(timestamps[0]), in: home, path: ".pi/agent/sessions/test.jsonl")
        let first = try await index.refresh()
        #expect(first.days.totalUsage.cost == 2.25)
        let extra = """
            {"type":"message","id":"client","timestamp":"2027-01-01T00:00:01Z","message":{"role":"assistant","model":"gpt-5.4","usage":{"input":300000,"cost":{"total":0.25}}}}
            {"type":"message","id":"free","timestamp":"2027-01-01T00:00:02Z","message":{"role":"assistant","model":"gpt-5.4","usage":{"input":300000,"cost":{"total":0,"totalFromProvider":true}}}}
            {"type":"message","id":"reported","timestamp":"2027-01-01T00:00:03Z","message":{"role":"assistant","model":"gpt-5.4","usage":{"input":300000,"cost":{"total":0.42,"totalFromProvider":true}}}}
            {"type":"message","id":"unknown","timestamp":"2027-01-01T00:00:04Z","message":{"role":"assistant","model":"unknown","usage":{"input":10}}}
            """
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((messages(timestamps[1]) + extra + "\n").utf8))
        try handle.close()
        try log(
            #"{"type":"assistant","timestamp":"2026-12-31T00:00:01Z","message":{"role":"assistant","model":"kimi-k3.1-pro","usage":{"cache_creation_input_tokens":1000000,"cache_creation":{"ephemeral_1h_input_tokens":250000}}}}"#,
            in: home, path: ".claude/projects/test/test.jsonl")
        try log(
            #"{"type":"token_usage_record","timestamp":"2026-12-31T00:00:00Z","payload":{"response_id":"long","model":"gpt-6.3-astra","usage":{"input_tokens":300000,"cached_input_tokens":290000,"output_tokens":1000,"reasoning_output_tokens":100}}}"#
                + "\n",
            in: home, path: ".codex/sessions/test.jsonl")
        let appended = try await index.refresh()
        let total = appended.days.totalUsage
        #expect(total.requests == 12 && total.unpriced == 1)
        #expect(total.pricing.reported == 1 && total.pricing.free == 1 && total.pricing.clientEstimated == 1)
        #expect(total.tokens == Tokens(input: 6_910_010, output: 900, read: 290_000, write: 1_000_000, reasoning: 100))
        #expect(abs(total.cost - 10.372) < 1e-12)
        #expect(abs(total.pricing.cacheCost - 2.732) < 1e-12)
        #expect(total.pricing.longRequests == 1 && abs(total.pricing.surcharge - 0.216) < 1e-12)

        func events(in directory: URL, revision: String) throws -> [[String]] {
            let db = try SQLite(directory.appending(path: UsageStore.filename), readOnly: true)
            let version = try db.prepare("SELECT rate_card FROM revisions")
            try #require(try version.step())
            #expect(version.text(0) == revision)
            let rows = try db.prepare("SELECT * FROM events ORDER BY file,event")
            var result: [[String]] = []
            while try rows.step() { result.append((0..<17).map { rows.text(Int32($0)) }) }
            return result
        }
        let expected = try events(in: folder, revision: RateCard.builtinRevision)
        #expect(expected.count == 12)
        let cold = home.appending(path: "cold")
        for path in [folder, cold] {
            let snapshot = try await UsageIndex(home: home, folder: path).refresh()
            #expect(snapshot.days == appended.days && snapshot.rateCardRevision == appended.rateCardRevision)
            #expect(try events(in: path, revision: RateCard.builtinRevision) == expected)
        }

        let revision = RateCard.revision(for: catalog)
        let db = try SQLite(folder.appending(path: UsageStore.filename))
        try db.execute(
            "UPDATE revisions SET rate_card='old'; UPDATE events SET cost=99,cache_cost=0 WHERE price_source=0")
        let updated = try await index.reprice(appended, using: catalog)
        #expect(updated.days == appended.days && updated.scannedAt == appended.scannedAt)
        #expect(try events(in: folder, revision: revision) == expected)
        #expect(PricingCatalog.load(from: index.pricingCacheURL) == catalog)
        let now = try #require(Timestamp.parse("2027-01-02T12:00:00Z"))
        let report = Report(
            days: updated.days, period: .all, agent: nil, focus: nil, now: now,
            rateCardRevision: updated.rateCardRevision, catalog: catalog)
        #expect(report.hasMatchingRates && report.catalog == catalog)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = report.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let days = try timestamps.map { formatter.string(from: try #require(Timestamp.parse($0))) }
        for name in names {
            let lines = report.csv.components(separatedBy: "\r\n").filter { $0.contains("\"\(name)\"") }
            #expect(lines.count == Set(days).count)
            for day in Set(days) {
                let row = try #require(lines.first { $0.hasPrefix(day + ",") })
                let usd = days[0] == days[1] ? "2.25000000" : (day == days[0] ? "0.75000000" : "1.50000000")
                #expect(row.contains(",\(usd),0,") && row.hasSuffix(",\(revision)"))
            }
        }
        #expect(report.csv.contains("1000000,2.50000000,0,"))
        #expect(report.csv.contains(",10,,1,"))
        #expect(report.csv.contains(",900000,0.67000000,0,0,0,1,1,1,"))
    }

    @Test func revisionChangesRepriceByEventTimeAndProtectOriginalAmounts() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let old = try log("old cache", in: home, path: "index/usage-v3.sqlite")
        let index = UsageIndex(home: home, folder: folder)
        try log(
            """
            {"type":"message","id":"before","timestamp":"2026-12-31T23:59:59Z","message":{"role":"assistant","model":"gemini-3.8-flash","usage":{"input":1000000}}}
            {"type":"message","id":"after","timestamp":"2027-01-01T00:00:00Z","message":{"role":"assistant","model":"gemini-3.8-flash","usage":{"input":1000000}}}
            {"type":"message","id":"client","timestamp":"2027-01-01T00:00:01Z","message":{"role":"assistant","model":"gpt-6.3-astra","usage":{"input":300000,"cost":{"total":0.25}}}}
            {"type":"message","id":"free","timestamp":"2027-01-01T00:00:02Z","message":{"role":"assistant","model":"gpt-6.3-astra","usage":{"input":300000,"cost":{"total":0,"totalFromProvider":true}}}}
            {"type":"message","id":"unknown","timestamp":"2027-01-01T00:00:03Z","message":{"role":"assistant","model":"unknown","usage":{"input":10}}}
            """, in: home, path: ".pi/agent/sessions/test.jsonl")
        try log(
            #"{"type":"assistant","timestamp":"2026-12-01T00:00:01Z","message":{"role":"assistant","model":"claude-opus-5-5","usage":{"cache_creation_input_tokens":100,"cache_creation":{"ephemeral_1h_input_tokens":40}}}}"#,
            in: home, path: ".claude/projects/test/test.jsonl")
        let csv = try log(
            "Date,Model,Input Tokens,Output Tokens,Cost\n2026-12-01T00:00:00Z,auto,10,20,0.42\n",
            in: home, path: "cursor.csv")
        #expect(try await index.importCursor(csv) == 1)
        let first = try await index.refresh()
        let total = first.days.totalUsage
        #expect(abs(total.cost - (0.75 + 1.5 + 0.25 + 0.00062 + 0.42)) < 1e-12)
        #expect(total.requests == 7 && total.partial && total.unpriced == 1)
        #expect(total.pricing.reported == 1 && total.pricing.free == 1 && total.pricing.clientEstimated == 1)
        #expect(total.pricing.longRequests == 0 && total.pricing.explained == 3)

        let db = try SQLite(folder.appending(path: UsageStore.filename))
        try db.execute(
            """
            UPDATE revisions SET rate_card='outdated';
            UPDATE events SET cost=50, cache_cost=10 WHERE price_source=0;
            CREATE TRIGGER no_reparse BEFORE INSERT ON files BEGIN SELECT RAISE(ABORT, 'unexpected reparse'); END;
            CREATE TRIGGER stop_reprice BEFORE INSERT ON revisions BEGIN SELECT RAISE(ABORT, 'interrupted'); END;
            """)
        let catalog = PricingCatalog.merge(
            openRouter: ["gemini-3.8-flash": RemoteRate(base: RateCard(1.5, 7.5, 0.15))], modelsDev: [:])
        await #expect(throws: SQLite.Failure.self) { try await index.reprice(first, using: catalog) }
        let previous = try db.prepare("SELECT rate_card, (SELECT COUNT(*) FROM events WHERE cost=50) FROM revisions")
        #expect(try previous.step())
        #expect(previous.text(0) == "outdated" && previous.int(1) == 4)
        #expect(try !previous.step())
        try db.execute("DROP TRIGGER stop_reprice")
        #expect(try await index.reprice(first, using: catalog).days == first.days)
        #expect(try await index.refresh().days == first.days)
        #expect(try !UsageStore(folder: folder).revisionsChanged)

        try db.execute("DROP TRIGGER no_reparse; UPDATE revisions SET parser=0; UPDATE files SET cursor='obsolete'")
        await #expect(throws: CocoaError.self) { try await index.reprice(first, using: catalog) }
        #expect(try db.prepare("SELECT 1 FROM events").step())
        #expect(try await index.refresh().days == first.days)
        #expect(try await index.importCursor(csv) == 1)
        #expect(try await index.refresh().days == first.days)
        #expect(try String(contentsOf: old, encoding: .utf8) == "old cache")
    }
}
