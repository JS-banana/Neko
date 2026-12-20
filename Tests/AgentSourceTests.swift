import Foundation
import Testing
import libzstd

extension UsageTests {
    @Test func dshCompressedPlainForkSummaryAndDuplicate() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let events = """
            {"type":"session","seedLength":3}
            {"type":"request/header","seq":1,"data":{"header":{"config":{"model":"deepseek-flash"}}}}
            {"type":"assistant/message","seq":2,"time":1780000000000,"data":{"message":{"id":"copied"},"usage":{"inputTokens":5000}}}
            {"type":"assistant/message","seq":3,"time":1780000000100,"data":{"message":{"id":"m1","source":{"model":"alias","replayState":{"response":{"responseModel":"deepseek-v4.1-flash"}}}},"usage":{"inputTokens":4,"outputTokens":9,"cacheReadTokens":40,"cacheWriteTokens":5,"reasoningTokens":6}}}
            {"type":"compaction/summary","seq":4,"time":1780000000200,"data":{"compactionId":"s1","usage":{"inputTokens":11,"outputTokens":2}}}
            """
        let path = try log("", in: home, path: ".dsh/sessions/x/y/session.v4.jsonl.zstd")
        let bytes = Data((events + "\n").utf8)
        var compressed = Data(count: ZSTD_compressBound(bytes.count))
        let size = compressed.withUnsafeMutableBytes { dest in
            bytes.withUnsafeBytes { ZSTD_compress(dest.baseAddress, dest.count, $0.baseAddress, $0.count, 1) }
        }
        try #require(ZSTD_isError(size) == 0)
        try compressed.prefix(size).write(to: path)
        try log(events + "\n", in: home, path: ".dsh/sessions/y/z/session.jsonl")
        try log(events + "\n", in: home, path: ".dsh/sessions/a/session.vX.jsonl")
        let snapshot = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        #expect(snapshot.sources[.dsh]?.files == 2)
        #expect(snapshot.days.totalUsage.tokens == Tokens(input: 15, output: 5, read: 40, write: 5, reasoning: 6))
        #expect(snapshot.days.totalUsage.requests == 2)
        #expect(snapshot.days.totalUsage.unpriced == 0)
        #expect(snapshot.days.contains { $0.model == "deepseek-v4.1-flash" })
    }

    @Test func kimiWireDoesNotCountSummariesTwice() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try log(
            """
            {"type":"llm.request","kind":"turn","model":"k3-256k","time":1780000000000}
            {"type":"usage.record","model":"kimi-code/__runtime_model__","usageScope":"turn","usage":{"inputOther":1,"output":4,"inputCacheRead":9,"inputCacheCreation":2},"time":1780000000020}
            {"type":"step.end","usage":{"inputOther":1,"output":4},"time":1780000000030}
            {"type":"usage.record","usageScope":"session","usage":{"inputOther":600},"time":1780000000100}
            {"type":"llm.request","kind":"compaction","model":"k3-256k","time":1780000000200}
            {"type":"usage.record","usageScope":"session","usage":{"inputOther":2,"output":7},"time":1780000000300}
            """ + "\n", in: home, path: ".kimi-code/sessions/group/s/agents/main/wire.jsonl")
        let legacy =
            #"{"timestamp":1780000000.4,"message":{"type":"StatusUpdate","payload":{"message_id":"id","token_usage":{"input_other":2,"input_cache_read":12,"output":2}}}}"#
        try log(legacy + "\n" + legacy + "\n", in: home, path: ".kimi/sessions/group/user/wire.jsonl")
        let snapshot = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        #expect(snapshot.days.totalUsage.requests == 3)
        #expect(snapshot.days.totalUsage.tokens.total == 41)
        #expect(snapshot.days.totalUsage.unpriced == 1)
        #expect(snapshot.days.filter { $0.model == "k3-256k" }.totalUsage.tokens.total == 25)
    }

    @Test func workBuddySubtractsOverlappingCacheAndReasoning() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let message =
            #"{"type":"function_call","timestamp":1780000000200,"providerData":{"messageId":"call","model":"minimax-m4","rawUsage":{"prompt_tokens":110,"completion_tokens":30,"total_tokens":140,"prompt_cache_hit_tokens":100,"completion_tokens_details":{"reasoning_tokens":12}}}}"#
        try log(message + "\n" + message + "\n", in: home, path: ".workbuddy/projects/group/session.jsonl")
        let result = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        #expect(result.days.totalUsage.requests == 1)
        #expect(result.days.totalUsage.tokens == Tokens(input: 10, output: 18, read: 100, reasoning: 12))
        #expect(abs(result.days.totalUsage.cost - 0.000106) < 1e-10)
    }

    @Test func openCodeMigrationsForksAndCompactions() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let path = try log("", in: home, path: ".local/share/opencode/opencode.db")
        let db = try SQLite(path)
        let original =
            #"{"role":"assistant","time":{"created":1780000000200},"modelID":"deepseek-v4.1-flash-free","tokens":{"input":5,"output":3,"reasoning":7,"cache":{"read":13,"write":1}},"cost":0}"#
        let migrated =
            #"{"time":{"created":1780000000200,"completed":1780000000300},"model":{"id":"deepseek-v4.1-flash-free"},"tokens":{"input":5,"output":3,"reasoning":7,"cache":{"read":13,"write":1}},"cost":0}"#
        try db.execute(
            """
            CREATE TABLE message(id TEXT PRIMARY KEY,time_created INTEGER,data TEXT);
            CREATE TABLE session_message(id TEXT PRIMARY KEY,time_created INTEGER,type TEXT,data TEXT);
            INSERT INTO message VALUES ('orig',1780000000200,'\(original)');
            INSERT INTO session_message VALUES ('orig',1780000000200,'assistant','\(migrated)');
            INSERT INTO session_message VALUES ('fork_copy',1780000000500,'assistant','\(migrated)');
            INSERT INTO session_message VALUES ('compact',1780000000800,'compaction','{"model":{"id":"gpt-6.3-astra"},"cost":0.05,"tokens":{"input":30,"output":5}}');
            INSERT INTO session_message VALUES ('other',1780000000900,'user','\(migrated)');
            """)
        try log(original, in: home, path: ".local/share/opencode/storage/message/old/orig.json")
        try log(
            original.replacingOccurrences(of: "1780000000200", with: "1780000000600"), in: home,
            path: ".local/share/opencode/storage/message/old/orphan.json")
        let index = UsageIndex(home: home, folder: home.appending(path: "idx"))
        let result = try await index.refresh()
        #expect(result.sources[.opencode]?.files == 2)
        #expect(result.days.totalUsage.tokens.total == 93)
        #expect(result.days.totalUsage.requests == 3)
        #expect(result.days.totalUsage.pricing.free == 2)
        #expect(result.days.totalUsage.cost == 0.05)
        try db.execute("DELETE FROM session_message WHERE id='compact'")
        #expect(try await index.refresh().days.totalUsage.tokens.total == 58)
    }

    @Test func zcodeInclusiveAndExclusiveCountersAndLegacy() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let db = try SQLite(try log("", in: home, path: ".zcode/cli/db/db.sqlite"))
        try db.execute(
            """
            CREATE TABLE model_usage(id TEXT,model_id TEXT,started_at INTEGER,completed_at INTEGER,
               input_tokens INTEGER,output_tokens INTEGER,cache_read_input_tokens INTEGER,
               cache_creation_input_tokens INTEGER,reasoning_tokens INTEGER,computed_total_tokens INTEGER,
               status TEXT,assistant_message_id TEXT,provider_total_tokens INTEGER);
            INSERT INTO model_usage VALUES('a','GLM-5.4',1780000000000,1780000000900,80,15,60,5,10,NULL,'completed','a1',95);
            INSERT INTO model_usage VALUES('b','GLM-5.4',1780000001000,NULL,15,5,60,5,10,95,'completed','b1',NULL);
            INSERT INTO model_usage VALUES('e','GLM-5.4',1780000003000,NULL,0,0,0,0,0,0,'error',NULL,NULL);
            CREATE TABLE message(id TEXT,time_created INTEGER,data TEXT);
            INSERT INTO message VALUES ('a1',1780000000000,'{"role":"assistant","modelId":"GLM-5.4","tokens":{"input":80,"output":15,"total":95}}');
            INSERT INTO message VALUES ('old',1779999999000,'{"role":"assistant","modelID":"GLM-5.3","tokens":{"input":7,"output":3,"total":10,"cache":{"read":5}}}');
            """)
        let snap = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        #expect(!snap.incomplete)
        #expect(snap.days.totalUsage.tokens == Tokens(input: 32, output: 13, read: 125, write: 10, reasoning: 20))
        #expect(snap.days.totalUsage.requests == 3)
        #expect(snap.days.totalUsage.failures == 1)
        #expect(snap.days.totalUsage.unpriced == 0)
        try db.execute("UPDATE model_usage SET computed_total_tokens=0 WHERE id='a'")
        let again = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        #expect(again.days == snap.days)
    }

    @Test func hermesDoesNotPriceSessionTotalsAsOneRequest() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let db = try SQLite(try log("", in: home, path: ".hermes/profiles/one/state.db"))
        try db.execute(
            """
            CREATE TABLE sessions(id TEXT,model TEXT,started_at REAL,ended_at REAL,input_tokens INTEGER,output_tokens INTEGER,estimated_cost_usd REAL);
            INSERT INTO sessions VALUES('one','gpt-6.3-astra',1780000000,1780090000,1000000,200,15);
            INSERT INTO sessions VALUES('two','gpt-6.3-astra',1780100000,NULL,1500000000,200,NULL);
            CREATE TABLE session_model_usage(session_id TEXT, model TEXT, input_tokens INTEGER,output_tokens INTEGER,
                cache_read_tokens INTEGER,reasoning_tokens INTEGER,estimated_cost_usd REAL,actual_cost_usd REAL,last_seen REAL);
            INSERT INTO session_model_usage VALUES('one','gpt-6.3-astra',10,20,45,6,0.7,0.4,1780090000);
            INSERT INTO session_model_usage VALUES('one','gpt-6.2-sol',3,4,20,0,0.2,0,1780000000);
            """)
        let snap = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        let total = snap.days.totalUsage
        #expect(!snap.incomplete)
        #expect(total.aggregates == 3)
        #expect(total.tokens.total == 1_500_000_302)
        #expect(total.tokens.reasoning == 6)
        #expect(total.tokens.output == 218)
        #expect(total.unpriced == 1)
        #expect(abs(total.cost - 0.6) < 1e-8)
        #expect(total.pricing.longRequests == 0)
        #expect(total.pricing.reported == 1)
        #expect(total.pricing.clientEstimated == 1)
    }

    @Test func cursorImportsOnlyCountersAndCollapsesOverlaps() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "idx")
        let csv = """
            Date,Kind,Model,Input (w/ Cache Write),Input (w/o Cache Write),Cache Read,Output Tokens,Total Tokens,Cost
            2026-12-11T03:00:00.000Z,"private, account",auto,15,10,100,10,125,$0.42
            2026-12-11T04:00:00.000Z,Included,auto,5,10,100,10,125,$0.04
            """
        let file = try log(csv, in: home, path: "cursor.csv")
        let index = UsageIndex(home: home, folder: folder)
        #expect(try await index.importCursor(file) == 2)
        #expect(try await index.importCursor(file) == 2)
        let json =
            #"{"usageEventsDisplay":[{"usageEventId":"u","conversationId":"secret","timestamp":"2026-12-11T03:00:00Z","model":"auto","chargedCents":0,"tokenUsage":{"inputTokens":"10","cacheWriteTokens":5,"cacheReadTokens":100,"outputTokens":10,"totalCents":42}}]}"#
        let other = try log(json, in: home, path: "cursor.json")
        #expect(try await index.importCursor(other) == 1)
        let result = try await index.refresh()
        #expect(result.sources[.cursor]?.files == 2)
        #expect(result.days.totalUsage.tokens == Tokens(input: 20, output: 20, read: 200, write: 10))
        #expect(result.days.totalUsage.requests == 2)
        #expect(abs(result.days.totalUsage.cost - 0.46) < 1e-8)
        for url in try FileManager.default.contentsOfDirectory(
            at: folder.appending(path: "Cursor"), includingPropertiesForKeys: [])
        {
            let stored = try String(contentsOf: url, encoding: .utf8)
            #expect(!stored.contains("private"))
            #expect(!stored.contains("secret"))
        }
        let invalid = try log("Date,Model\n2026-01-01,automatic", in: home, path: "invalid.csv")
        await #expect(throws: CocoaError.self) { try await index.importCursor(invalid) }
        #expect(try await index.refresh().days == result.days)
    }

    @Test func damagedImportKeepsEarlierReportsAndLoggedPricesTakePriority() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let index = UsageIndex(home: home, folder: home.appending(path: "idx"))
        let header =
            "Date,Model,Input (w/ Cache Write),Input (w/o Cache Write),Cache Read,Output Tokens,Total Tokens,Cost\n"
        let data = "2026-11-01T10:00:00,gpt-6.3-astra,0,12,10,2,24,"
        let automatic = try log(header + data + "Included\n", in: home, path: ".config/tokens/cursor-cache/usage.csv")
        let inferred = try await index.refresh()
        #expect(inferred.days.totalUsage.requests == 1)
        #expect(inferred.days.totalUsage.pricing.explained == 1)
        let file = try log(header + data + "0.25\n", in: home, path: "statement.csv")
        #expect(try await index.importCursor(file) == 1)
        let updated = try await index.refresh()
        #expect(updated.days.totalUsage.requests == 1)
        #expect(updated.days.totalUsage.cost == 0.25)
        #expect(updated.days.totalUsage.pricing.reported == 1)
        for bad in [
            "2026-11-01T12:00:00Z,gpt-6.3-astra,2,100,100,100,17,0",
            "2101-11-01T12:00:00Z,auto,0,10,2,3,15,0.10",
            "1969-11-01T12:00:00Z,auto,0,10,2,3,15,0.10",
            "2026-11-01T13:00:00Z,auto,0,-7,4,3,0,0", "invalid,auto,2,1,2,0,5,0", "2026-11-01T14:00:00Z,auto,0,10",
        ] {
            try (header + data + "0.25\n" + bad + "\n").write(to: file, atomically: true, encoding: .utf8)
            await #expect(throws: CocoaError.self) { try await index.importCursor(file) }
        }
        try FileManager.default.removeItem(at: automatic)
        #expect(try await index.refresh().days == updated.days)
    }

    @Test func legacyZcodeRealUsageOnlyAndWorkBuddyFailureProtection() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try log(
            """
            {"role":"assistant","timestamp":"2026-11-01T00:00:00Z","model":"glm-5.3","content":"no counters"}
            {"role":"user","timestamp":"2026-11-01T00:00:01Z","usage":{"input":400}}
            {"role":"assistant","timestamp":"2026-11-01T00:00:02Z","model":"glm-5.3","token_usage":{"input_tokens":20,"output_tokens":5,"cache_read_input_tokens":12,"reasoning_tokens":4,"total_tokens":25}}
            """ + "\n", in: home, path: ".zcode/projects/demo/legacy.jsonl")
        try log("{\"type\":\"message\",\"usage\":bad}\n", in: home, path: ".workbuddy-ai/projects/demo/invalid.jsonl")
        let result = try await UsageIndex(home: home, folder: home.appending(path: "idx")).refresh()
        #expect(result.days.totalUsage.tokens == Tokens(input: 8, output: 1, read: 12, reasoning: 4))
        #expect(result.days.totalUsage.requests == 1)
        #expect(result.sources[.workbuddy]?.skippedLines == 1)
        #expect(result.incomplete)
    }
}
