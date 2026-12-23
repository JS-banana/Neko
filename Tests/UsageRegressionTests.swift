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
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(cold.days == warm)

        let db = try SQLite(folder.appending(path: "usage-v4.sqlite"))
        try db.execute("UPDATE revisions SET parser=2; UPDATE events SET input=input+read, read=0")
        let upgraded = try await UsageIndex(home: home, folder: folder).refresh()
        #expect(upgraded.days == warm)
        #expect(try !UsageStore(folder: folder).revisionsChanged)
    }

    @Test func codexPricesRequestsBeforeRollupAndToleratesIncompleteSnapshots() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        let file = try log(
            """
            {"type":"turn_context","timestamp":"2026-12-01T12:00:00Z","payload":{"model":"gpt-6.3-astra"}}
            {"type":"token_usage_record","timestamp":"2026-12-01T12:00:01Z","payload":{"response_id":"long","usage":{"input_tokens":300000,"cached_input_tokens":290000,"output_tokens":1000,"reasoning_output_tokens":100}}}
            {"type":"event_msg","timestamp":"2026-12-01T12:00:02Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":300000,"output_tokens":1000},"total_token_usage":{"total_tokens":301000}}}}
            """ + "\n", in: home, path: ".codex/sessions/test.jsonl")
        let long = try await index.refresh().days.totalUsage
        #expect(long.requests == 1)
        #expect(long.tokens == Tokens(input: 10000, output: 900, read: 290000, reasoning: 100))
        #expect(long.pricing.longRequests == 1)
        #expect(abs(long.cost - 0.452) < 1e-12)
        #expect(abs(long.pricing.surcharge - 0.216) < 1e-12)
        #expect(abs(long.pricing.cacheCost - 0.232) < 1e-12)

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
        let db = try SQLite(folder.appending(path: "usage-v4.sqlite"))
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

        let db = try SQLite(folder.appending(path: "usage-v4.sqlite"))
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
