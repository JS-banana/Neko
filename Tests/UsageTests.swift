import Foundation
import Testing
import libzstd

struct UsageTests {
    func temporaryHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func log(_ text: String, in home: URL, path: String) throws -> URL {
        let file = home.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: false, encoding: .utf8)
        return file
    }

    @Test func combinedLogsAreIncrementalAndDeduplicated() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let index = UsageIndex(home: home, folder: home.appending(path: "cache"))
        let row =
            #"{"type":"assistant","timestamp":"2026-12-18T11:55:32.100Z","message":{"role":"assistant","model":"claude-opus-5-5","id":"m1","usage":{"input_tokens":2,"output_tokens":8,"cache_read_input_tokens":12,"cache_creation_input_tokens":5,"cache_creation":{"ephemeral_1h_input_tokens":3},"output_tokens_details":{"thinking_tokens":3}}}}"#
        try log(row + "\n" + row + "\n", in: home, path: ".claude/projects/a/session.jsonl")
        let copy = try log(row, in: home, path: ".claude/projects/b/replay.jsonl")
        let pi =
            #"{"type":"message","timestamp":"2026-12-18T11:45:00Z","id":"one","message":{"role":"assistant","model":"private-model","usage":{"input":5,"output":4,"cacheRead":10,"cacheWrite":2,"reasoning":1,"totalTokens":21,"cost":{"total":0.005}}}}"#
        try log(pi, in: home, path: ".pi/agent/sessions/a/one.jsonl")
        try log(
            #"{"step_index":2,"type":"PLANNER_RESPONSE","model":"claude-sonnet-5-5-high","created_at":"2026-12-18T00:04:27Z","input_tokens":4,"output_tokens":2,"cache_read_tokens":7}"#,
            in: home, path: ".gemini/antigravity-cli/brain/1/.system_generated/logs/transcript.jsonl")

        let codex = """
            {"timestamp":"2026-12-18T10:00:00Z","type":"turn_context","payload":{"model":"gpt-6.3-astra"}}
            {"timestamp":"2026-12-18T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":20,"cached_input_tokens":15,"output_tokens":6,"reasoning_output_tokens":2,"total_tokens":26}}}}
            """
        let file = try log(codex + "\n", in: home, path: ".codex/sessions/1.jsonl")
        let first = try await index.refresh()
        let total = first.days.totalUsage
        #expect(total.requests == 4)
        #expect(total.tokens == Tokens(input: 16, output: 14, read: 44, write: 7, reasoning: 6))
        #expect(total.unpriced == 0)
        #expect(abs(first.days.filter { $0.agent == .claude }.totalUsage.cost - 0.0002044) < 1e-8)
        #expect(try await index.refresh().days == first.days)

        try FileManager.default.removeItem(at: copy)
        let appended = """
            {"timestamp":"2026-12-18T10:00:02Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":20,"cached_input_tokens":15,"output_tokens":6,"reasoning_output_tokens":2,"total_tokens":26}}}}
            {"timestamp":"2026-12-18T10:01:03Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":50,"cached_input_tokens":20,"output_tokens":8,"reasoning_output_tokens":2,"total_tokens":58}},"rate_limits":{"primary":{"window_minutes":10080,"used_percent":22,"resets_at":1800000000}}}}
            """
        let output = try FileHandle(forWritingTo: file)
        try output.seekToEnd()
        try output.write(contentsOf: Data(appended.utf8))
        try output.close()
        let second = try await index.refresh()
        #expect(second.days.totalUsage.tokens.total == total.tokens.total + 32)
        #expect(second.days.totalUsage.requests == 5)
        #expect(second.quotas.first?.windows.first?.remaining == 78)
        #expect(second.quotas.first?.windows.first?.name == "每周")
        #expect(second.days.filter { $0.agent == .codex }.allSatisfy { $0.model == "gpt-6.3-astra" })
        try Data().write(to: file)
        #expect(try await index.refresh().days.totalUsage.requests == 3)
    }

    @Test func archiveUsesStreamingDecompressionAndLastUsage() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let roll = """
            {"timestamp":"2026-12-18T10:00:00Z","type":"session_meta","payload":{"id":"test"}}
            {"timestamp":"2026-12-18T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":10,"cached_input_tokens":7,"output_tokens":5,"reasoning_output_tokens":2},"total_token_usage":{"input_tokens":10000,"total_tokens":10005}}}}
            """
        let bytes = Data((String(repeating: "x", count: 512_000) + "\n" + roll).utf8)
        let path = try log("", in: home, path: ".codex/archived_sessions/history.jsonl.zst")
        var output = Data(count: ZSTD_compressBound(bytes.count))
        let size = output.withUnsafeMutableBytes { dest in
            bytes.withUnsafeBytes { ZSTD_compress(dest.baseAddress, dest.count, $0.baseAddress, $0.count, 1) }
        }
        try #require(ZSTD_isError(size) == 0)
        try output.prefix(size).write(to: path)
        let index = UsageIndex(home: home, folder: home.appending(path: "cache"))
        let total = try await index.refresh().days.totalUsage
        #expect(total.tokens == Tokens(input: 3, output: 3, read: 7, reasoning: 2))
        #expect(total.unpriced == 1)
        #expect(!total.hasPrice)
    }

    @Test func agyCountersExcludeModelNumberAndDoNotDuplicateTranscripts() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let path = try log("", in: home, path: ".gemini/antigravity-cli/conversations/abc.db")
        let db = try SQLite(path)
        try db.execute(
            """
            CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB);
            CREATE TABLE trajectory_metadata_blob(data BLOB);
            INSERT INTO trajectory_metadata_blob VALUES (X'12060880A4A7DA06');
            INSERT INTO gen_metadata VALUES (1, X'0A11220F08FD0A1002180A2003281948065004');
            """)
        try log(
            #"{"step_index":2,"model":"other","created_at":"2026-12-18T00:04:27Z","input_tokens":500}"#,
            in: home, path: ".gemini/antigravity-cli/brain/abc/.system_generated/logs/transcript.jsonl")
        let index = UsageIndex(home: home, folder: home.appending(path: "cache"))
        let usage = try await index.refresh().days.totalUsage
        #expect(usage.requests == 1)
        #expect(usage.tokens == Tokens(input: 2, output: 4, read: 25, write: 3, reasoning: 6))
    }

    @Test func codexResponseSurvivesCompactionSplitReadsAndMidnight() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let old = try log("leave this cache alone", in: home, path: "index/usage-v1.sqlite")
        let first = """
            {"timestamp":"2026-12-18T23:55:00+08:00","type":"session_meta","payload":{"id":"owner"}}
            {"timestamp":"2026-12-18T23:55:01+08:00","type":"turn_context","payload":{"model":"gpt-6.3-astra"}}
            {"timestamp":"2026-12-18T23:59:55+08:00","type":"token_usage_record","payload":{"response_id":"first","thread_id":"owner","usage":{"input_tokens":10,"cached_input_tokens":5,"output_tokens":3,"reasoning_output_tokens":1,"total_tokens":13}}}
            """
        let file = try log(first + "\n", in: home, path: ".codex/sessions/example.jsonl")
        let index = UsageIndex(home: home, folder: folder)
        let one = try await index.refresh()
        #expect(one.days.totalUsage.tokens.total == 13)
        #expect(try String(contentsOf: old, encoding: .utf8) == "leave this cache alone")
        let next = """
            {"timestamp":"2026-12-19T00:00:03+08:00","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10,"output_tokens":3,"total_tokens":13},"last_token_usage":{"input_tokens":10,"cached_input_tokens":5,"output_tokens":3,"reasoning_output_tokens":1,"total_tokens":13}},"rate_limits":{"primary":{"window_minutes":300,"used_percent":20}}}}
            {"timestamp":"2026-12-19T00:00:05+08:00","type":"token_usage_record","payload":{"response_id":"compressed","thread_id":"owner","model":"gpt-6.2-sol","usage":{"input_tokens":100,"cached_input_tokens":90,"output_tokens":7,"total_tokens":107},"thread_token_usage":{"input_tokens":10,"output_tokens":3,"total_tokens":13}}}
            {"timestamp":"2026-12-19T00:00:06+08:00","type":"compacted","payload":{}}
            {"timestamp":"2026-12-19T00:00:07+08:00","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10,"output_tokens":3,"total_tokens":13},"last_token_usage":{"input_tokens":0,"output_tokens":0,"total_tokens":4}}}}
            {"timestamp":"2026-12-19T00:01:00+08:00","type":"token_usage_record","payload":{"response_id":"tail","thread_id":"owner","usage":{"input_tokens":50,"output_tokens":2,"total_tokens":52}}}
            """
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((next + "\n").utf8))
        try handle.close()
        let resumed = try await UsageIndex(home: home, folder: folder).refresh()
        let fresh = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(resumed.days == fresh.days)
        #expect(resumed.days.totalUsage.tokens.total == 172)
        #expect(resumed.days.totalUsage.requests == 3)
        #expect(resumed.days.filter { $0.model == "gpt-6.2-sol" }.totalUsage.tokens.total == 107)
        #expect(resumed.quotas.first?.windows.first?.remaining == 80)
        #expect(resumed.days.contains { $0.day == one.days.first?.day && $0.model == "gpt-6.3-astra" })
    }

    @Test func codexReplaysAndPiBranchesAreCountedOnce() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let review = """
            {"timestamp":"2026-12-19T00:10:00Z","type":"session_meta","payload":{"id":"review","thread_source":"guardian_review"}}
            {"timestamp":"2026-12-19T00:10:01Z","type":"turn_context","payload":{"model":"codex-auto-review"}}
            {"timestamp":"2026-12-19T00:10:02Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"total_tokens":100},"last_token_usage":{"input_tokens":15,"total_tokens":15}}}}
            {"timestamp":"2026-12-19T00:10:03Z","type":"event_msg","payload":{"type":"task_started"}}
            {"timestamp":"2026-12-19T00:10:04Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":120,"total_tokens":120},"last_token_usage":{"input_tokens":20,"total_tokens":20}}}}
            """
        try log(review + "\n", in: home, path: ".codex/sessions/review.jsonl")
        let reply =
            #"{"timestamp":"2026-12-19T00:10:05Z","type":"token_usage_record","payload":{"response_id":"unique","thread_id":"s","model":"gpt-6.3-astra","usage":{"input_tokens":30,"output_tokens":9}}}"#
        try log(reply + "\n", in: home, path: ".codex/archived_sessions/copy.jsonl")
        try log(reply + "\n", in: home, path: ".codex/sessions/primary.jsonl")
        let pi =
            #"{"type":"message","id":"entry1","timestamp":"2026-12-19T00:10:00Z","message":{"role":"assistant","model":"gemini-3.8-flash-high","usage":{"input":100,"output":5,"totalTokens":105}}}"#
        try log(pi + "\n", in: home, path: ".pi/agent/sessions/p.jsonl")
        let branch = try log(
            pi + "\n" + pi.replacingOccurrences(of: "entry1", with: "entry2") + "\n", in: home,
            path: ".pi/agent/sessions/branch.jsonl")
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        let summary = try await index.refresh()
        #expect(summary.days.filter { $0.agent == .codex }.totalUsage.tokens.total == 59)
        #expect(summary.days.filter { $0.agent == .pi }.totalUsage.tokens.total == 210)
        try FileManager.default.removeItem(at: branch)
        #expect(try await index.refresh().days.totalUsage.tokens.total == 164)
    }

    @Test func agyCheckpointsAreDistinctAndUseOnlyKnownModels() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try log("", in: home, path: ".gemini/antigravity-cli/conversations/test.db")
        let db = try SQLite(file)
        // Model 7 maps to gpt-5.5. Response A appears in both tables. B is
        // a separate checkpoint, C has no model mapping.
        try db.execute(
            """
            CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB);
            CREATE TABLE trajectory_metadata_blob(data BLOB);
            INSERT INTO trajectory_metadata_blob VALUES (X'12060880A4A7DA06');
            CREATE TABLE steps(step_type INTEGER,metadata BLOB);
            INSERT INTO gen_metadata VALUES (0,X'0A1522090807100318045A01419A01076770742D352E35');
            INSERT INTO steps VALUES(23,X'0A060880A4A7DA064A090807100318045A0141');
            INSERT INTO steps VALUES(23,X'0A060880A4A7DA064A0D080710051806480250045A0142');
            INSERT INTO steps VALUES(23,X'0A060880A4A7DA064A090809100718085A0143');
            """)
        let snapshot = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        let total = snapshot.days.totalUsage
        #expect(total.requests == 3)
        #expect(total.tokens == Tokens(input: 15, output: 16, reasoning: 2))
        #expect(total.unpriced == 1)
        #expect(snapshot.days.filter { $0.model == "gpt-5.5" }.totalUsage.tokens.total == 18)
        try saveReplay("steps", file: file, index: home.appending(path: "idx"))
    }

    @Test func crossDayReplayMatchesColdRebuild() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let first =
            #"{"timestamp":"2026-10-01T11:00:00Z","type":"token_usage_record","payload":{"response_id":"shared","model":"gpt-6.3-astra","usage":{"input_tokens":40,"output_tokens":3}}}"#
        try log(first + "\n", in: home, path: ".codex/sessions/one.jsonl")
        let index = UsageIndex(home: home, folder: home.appending(path: "cache"))
        #expect(try await index.refresh().days.totalUsage.requests == 1)
        let replay = first.replacingOccurrences(of: "10-01", with: "10-04")
        try log(replay + "\n", in: home, path: ".codex/archived_sessions/replay.jsonl")
        let added = try await index.refresh()
        #expect(added.days.totalUsage.requests == 1)
        let date = try #require(Timestamp.parse("2026-10-01T11:00:00Z"))
        #expect(added.days.first?.day == Calendar.current.startOfDay(for: date))
        let independent = first.replacingOccurrences(of: "shared", with: "second").replacingOccurrences(
            of: "10-01", with: "10-03")
        try log(independent + "\n", in: home, path: ".codex/sessions/two.jsonl")
        let streamed = try await index.refresh()
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "fresh")).refresh()
        #expect(streamed.days == cold.days)
        #expect(streamed.days.totalUsage.tokens.total == 86)
    }

    @Test func codexForkIgnoresCopiedResponsesButKeepsIdenticalNewCalls() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try log(
            """
            {"type":"session_meta","timestamp":"2026-12-01T00:00:01Z","payload":{"id":"child","forked_from_id":"parent"}}
            {"type":"session_meta","timestamp":"2026-12-01T00:00:02Z","payload":{"id":"parent"}}
            {"type":"token_usage_record","timestamp":"2026-12-01T00:00:03Z","payload":{"thread_id":"parent","response_id":"foreign","usage":{"input_tokens":30,"total_tokens":30}}}
            {"type":"event_msg","timestamp":"2026-12-01T00:00:04Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":30,"total_tokens":30},"total_token_usage":{"input_tokens":30,"total_tokens":30}}}}
            {"type":"turn_context","timestamp":"2026-12-01T00:00:05Z","payload":{"model":"gpt-6.2-sol"}}
            {"type":"token_usage_record","timestamp":"2026-12-01T00:00:06Z","payload":{"thread_id":"child","response_id":"r1","usage":{"input_tokens":15,"total_tokens":15},"thread_token_usage":{"input_tokens":45,"total_tokens":45}}}
            {"type":"event_msg","timestamp":"2026-12-01T00:00:07Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":15,"total_tokens":15},"total_token_usage":{"input_tokens":60,"total_tokens":60}}}}
            """ + "\n", in: home, path: ".codex/sessions/child.jsonl")
        let snapshot = try await UsageIndex(home: home, folder: home.appending(path: "index")).refresh()
        #expect(snapshot.days.totalUsage.tokens.total == 30)
        #expect(snapshot.days.totalUsage.requests == 2)
    }

    @Test func failedPiRowsNeverCreateBillableRequestsAndExplicitFreeWins() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try log(
            """
            {"type":"message","timestamp":"2026-12-01T00:00:01Z","id":"err","message":{"role":"assistant","stopReason":"error","model":"gpt-6.3-astra","usage":{"input":0,"output":0,"cost":{"total":0}}}}
            {"type":"message","timestamp":"2026-12-01T00:00:02Z","id":"free","message":{"role":"assistant","responseId":"reused","model":"gpt-6.3-astra","usage":{"input":100,"output":10,"cost":{"total":0,"totalFromProvider":true}}}}
            {"type":"message","timestamp":"2026-12-01T00:00:03Z","id":"priced","message":{"role":"assistant","responseId":"reused","model":"gpt-6.3-astra","usage":{"input":100,"output":10,"cost":{"total":0.5,"totalFromProvider":false}}}}
            {"type":"message","timestamp":"2026-12-01T00:00:04Z","id":"no-charge","message":{"role":"assistant","model":"example/kimi-k3-free","responseModel":"kimi-k3","usage":{"input":20,"output":4,"cost":{"total":0}}}}
            """ + "\n", in: home, path: ".pi/agent/sessions/one.jsonl")
        let snap = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        let total = snap.days.totalUsage
        #expect(total.failures == 1)
        #expect(total.requests == 3)
        #expect(total.tokens.total == 244)
        #expect(total.cost == 0.5)
        #expect(total.pricing.free == 2)
        #expect(snap.days.contains { $0.model == "example/kimi-k3-free" && $0.usage.cost == 0 })
        #expect(total.pricing.clientEstimated == 1)
        #expect(total.pricing.explained == 0)
        #expect(total.unpriced == 0)
    }
}
