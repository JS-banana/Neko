import CoreServices
import Darwin
import Foundation
import Testing
import libzstd

extension UsageTests {
    @Test func compressedHistoryAndLiveZCodeMatchRebuild() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let file = try log("", in: home, path: ".codex/archived_sessions/history.jsonl.zst")
        // Each frame contains 100 independent events. Bound fixture memory to one frame.
        let padding = String(repeating: "x", count: 512 * 1024)
        let output = try FileHandle(forWritingTo: file)
        for frame in 0..<128 {
            let rows = (0..<100).map {
                #"{"type":"token_usage_record","timestamp":"2026-01-01T12:00:00Z","payload":{"response_id":"\#(frame)-\#($0)","usage":{"input_tokens":1}}}"#
            }
            let bytes = Data(
                (#"{"type":"response_item","data":"\#(padding)"}"# + "\n" + rows.joined(separator: "\n") + "\n").utf8)
            var compressed = Data(count: ZSTD_compressBound(bytes.count))
            let size = compressed.withUnsafeMutableBytes { dest in
                bytes.withUnsafeBytes { ZSTD_compress(dest.baseAddress, dest.count, $0.baseAddress, $0.count, 1) }
            }
            try #require(ZSTD_isError(size) == 0)
            try output.write(contentsOf: compressed.prefix(size))
        }
        try output.close()
        let initial = try await measure(index, "compressed")
        #expect(initial.days.totalUsage.requests == 12_800 && !initial.incomplete)
        let dbURL = try log("", in: home, path: ".zcode/cli/db/db.sqlite")
        let db = try SQLite(dbURL)
        try db.execute(
            """
            PRAGMA wal_autocheckpoint=0;
            CREATE TABLE model_usage(id TEXT,model_id TEXT,started_at INTEGER,completed_at INTEGER,
                input_tokens INTEGER,output_tokens INTEGER,cache_read_input_tokens INTEGER,
                cache_creation_input_tokens INTEGER,reasoning_tokens INTEGER,computed_total_tokens INTEGER);
            WITH RECURSIVE ids(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM ids WHERE n<500)
            INSERT INTO model_usage SELECT n,'glm-5.4',1780000000000+n,NULL,10,2,0,0,0,12 FROM ids;
            """)
        var edits = UsageChanges()
        UsageLocations(home: home, folder: folder).record(dbURL.path + "-wal", flags: 0, in: &edits)
        #expect(edits.rescan == [.zcode])
        let ready = try await index.refresh(changes: edits)
        #expect(ready.days.totalUsage.requests == 13_300)
        var latest = ready
        for i in 1...5 {
            try db.execute("UPDATE model_usage SET output_tokens=3,computed_total_tokens=13 WHERE id='\(i)'")
            latest = try await measure(index, "wal", changes: edits)
            #expect(latest.days.totalUsage.tokens.total == 18_800 + i)
        }
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(cold.days == latest.days && cold.sources == latest.sources)
        withExtendedLifetime(db) {}
    }

    @Test func geminiSessionsRefreshAlongsideUnchangedHistory() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        let root = ".gemini/tmp/demo/chats/"
        func message(_ output: Int) -> String {
            #"{"type":"gemini","timestamp":"2026-05-01T12:00:00Z","model":"gemini-3.8-flash","id":"m1","tokens":{"input":10,"output":\#(output)}}"#
                + "\n"
        }
        for i in 0..<96 {
            try log(#"{"sessionId":"s\#(i)"}"# + "\n" + message(1), in: home, path: root + "session-\(i).jsonl")
        }
        let bad = try log("{", in: home, path: root + "session-broken.jsonl")
        let started = ProcessInfo.processInfo.systemUptime
        let first = try await index.refresh()
        let scanned = ProcessInfo.processInfo.systemUptime
        #expect(first.days.totalUsage.requests == 96 && first.sources[.gemini]?.failed == 1)
        try message(2).write(to: bad, atomically: true, encoding: .utf8)
        let history = (0..<12_000).map {
            #"{"type":"token_usage_record","timestamp":"2026-06-01T00:00:00Z","payload":{"response_id":"r\#($0)","usage":{"input_tokens":1}}}"#
        }.joined(separator: "\n")
        try log(history, in: home, path: ".codex/sessions/history.jsonl")
        let ready = try await index.refresh()
        #expect(!ready.incomplete && ready.days.totalUsage.requests == 12_097)

        let file = home.appending(path: root + "session-0.jsonl")
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var latest = ready
        let writing = ProcessInfo.processInfo.systemUptime
        for output in 2...11 {
            try handle.write(contentsOf: Data(message(output).utf8))
            latest = try await index.refresh(changes: UsageChanges(files: [file: .gemini]))
            #expect(latest.days.totalUsage.tokens.total == 12_000 + 95 * 11 + 12 + 10 + output)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - writing
        print("gemini-scan \(scanned - started) \(elapsed)")
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(cold.days == latest.days && cold.sources == latest.sources)
    }

    @Test func largeHistoryRefreshMatchesRebuild() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        func record(_ day: Int, _ id: Int) -> String {
            let date = Date(timeIntervalSince1970: 1_767_268_800 + Double(day * 86_400)).ISO8601Format()
            return """
                {"type":"token_usage_record","timestamp":"\(date)","payload":{"response_id":"\(day)-\(id)","model":"gpt-5.2","usage":{"input_tokens":100,"cached_input_tokens":80,"output_tokens":10}}}

                """
        }
        for day in 0..<120 {
            let rows = (0..<100).map { record(day, $0) }.joined()
            try log(rows, in: home, path: ".codex/sessions/\(day).jsonl")
        }

        let first = try await measure(index, "initial")
        #expect(first.days.totalUsage.requests == 12_000)
        #expect(try await measure(index, "unchanged").days == first.days)
        #expect(try await measure(index, "snapshot", changes: UsageChanges(snapshots: true)).days == first.days)
        var latest = first
        for day in [119, 1] {
            let file = home.appending(path: ".codex/sessions/\(day).jsonl")
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(record(day, 100).utf8))
            try handle.close()
            latest = try await measure(index, "append-\(day)", changes: UsageChanges(files: [file: .codex]))
        }
        #expect(latest.days.totalUsage.requests == 12_002)
        let rebuilt = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(latest.days == rebuilt.days)
        #expect(latest.sources == rebuilt.sources)
        let catalog = try comparisonCatalog()
        let repriced = try await measure("reprice") { try await index.reprice(latest, using: catalog) }
        #expect(repriced.scannedAt == latest.scannedAt && repriced.days == latest.days)
    }

    // Run this case in isolation for process-wide CPU and peak RSS measurements.
    private func measure(_ index: UsageIndex, _ label: String, changes: UsageChanges? = nil) async throws -> Snapshot {
        try await measure(label) { try await index.refresh(changes: changes) { _, _, _ in } }
    }

    private func measure(_ label: String, operation: () async throws -> Snapshot) async throws -> Snapshot {
        var before = rusage(), after = rusage()
        try #require(getrusage(RUSAGE_SELF, &before) == 0)
        let start = ProcessInfo.processInfo.systemUptime
        let result = try await operation()
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        try #require(getrusage(RUSAGE_SELF, &after) == 0)
        func cpu(_ value: rusage) -> Double {
            Double(value.ru_utime.tv_sec + value.ru_stime.tv_sec)
                + Double(value.ru_utime.tv_usec + value.ru_stime.tv_usec) / 1e6
        }
        print("usage-scan \(label) \(elapsed) \(cpu(after) - cpu(before)) \(after.ru_maxrss)")
        return result
    }

    private func checkpointedAgyImage(in home: URL) throws -> Data {
        let writer = home.appending(path: "writer.db")
        do {
            let db = try SQLite(writer)
            try db.execute(
                """
                CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY,data BLOB);
                CREATE TABLE trajectory_metadata_blob(data BLOB);
                INSERT INTO trajectory_metadata_blob VALUES (X'12060880A4A7DA06');
                INSERT INTO gen_metadata VALUES (1,X'0A11220F08FD0A1002180A2003281948065004');
                PRAGMA wal_checkpoint(TRUNCATE);
                """)
        }
        return try Data(contentsOf: writer)
    }

    @Test func checkpointedAgyDatabaseWithoutSidecarsIsReadWithoutChangingIt() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let url = try log("", in: home, path: ".gemini/antigravity-cli/conversations/offline.db")
        let original = try checkpointedAgyImage(in: home)
        try original.write(to: url)
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let first = try await index.refresh()
        #expect(!first.incomplete)
        #expect(first.days.totalUsage.tokens.total == 40)
        #expect(try Data(contentsOf: url) == original)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == ["offline.db"])

        let live = try SQLite(url)
        try live.execute(
            "PRAGMA wal_autocheckpoint=0; INSERT INTO gen_metadata SELECT 2,data FROM gen_metadata WHERE idx=1")
        let active = try #require(SourceFile(url, agent: .agy))
        #expect(throws: SQLite.Failure.self) { try SQLite(checkpointedWAL: active) }
        let changed = try await index.refresh(changes: UsageChanges(rescan: [.agy]))
        #expect(changed.days.totalUsage.tokens.total == 80)
        #expect(!changed.incomplete)
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh()
        #expect(cold.days == changed.days)
        withExtendedLifetime(live) {}
    }

    @Test func agyResumesAfterSidecarRemovalAndRejectsReplacedFiles() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let url = try log("", in: home, path: ".gemini/antigravity-cli/conversations/rotating.db")
        let data = try checkpointedAgyImage(in: home)
        try data.write(to: url)
        let initial = try #require(SourceFile(url, agent: .agy))
        let fm = FileManager.default
        let routes = UsageLocations(home: home, folder: home.appending(path: "index"))
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = URL(filePath: url.path + suffix)
            try fm.createSymbolicLink(at: sidecar, withDestinationURL: home.appending(path: "missing"))
            #expect(throws: SQLite.Failure.self) { try SQLite(checkpointedWAL: initial) }
            try fm.removeItem(at: sidecar)
            var changes = UsageChanges()
            routes.record(sidecar.path, flags: UInt32(kFSEventStreamEventFlagItemModified), in: &changes)
            if suffix != "-wal" { #expect(changes.isEmpty) }
            routes.record(sidecar.path, flags: UInt32(kFSEventStreamEventFlagItemRemoved), in: &changes)
            #expect(changes.rescan == [.agy] && !changes.full)
        }
        try data.write(to: url, options: .atomic)
        #expect(throws: SQLite.Failure.self) { try SQLite(checkpointedWAL: initial) }
        let shm = URL(filePath: url.path + "-shm")
        try Data().write(to: shm)
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        let pending = try await index.refresh()
        #expect(pending.sources[.agy]?.failed == 1 && pending.days.isEmpty)
        try fm.removeItem(at: shm)
        var removal = UsageChanges()
        routes.record(shm.path, flags: UInt32(kFSEventStreamEventFlagItemRemoved), in: &removal)
        let snapshot = try await index.refresh(changes: removal)
        #expect(!snapshot.incomplete && snapshot.days.totalUsage.tokens.total == 40)
        #expect(try Data(contentsOf: url) == data)
    }

    @Test func brokenDatabasePreservesUsageAndDoesNotBroadenUnrelatedScans() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let dbURL = try log("", in: home, path: ".gemini/antigravity-cli/conversations/test.db")
        let original = try checkpointedAgyImage(in: home)
        try original.write(to: dbURL)
        let first = try await index.refresh()
        #expect(first.days.totalUsage.requests == 1)
        try Data("broken".utf8).write(to: dbURL, options: .atomic)
        let problem = try await index.refresh(changes: UsageChanges(rescan: [.agy]))
        #expect(problem.days == first.days && problem.sources[.agy]?.failed == 1)
        let row =
            #"{"type":"token_usage_record","timestamp":"2026-12-18T12:02:10Z","payload":{"response_id":"new","model":"gpt-5.4","usage":{"input_tokens":4,"output_tokens":2}}}"#
        try log(row, in: home, path: ".codex/sessions/new.jsonl")
        let unrelated = try await index.refresh(changes: UsageChanges(snapshots: true))
        #expect(unrelated.days == first.days && unrelated.sources[.agy]?.failed == 1)
        let codex = try await index.refresh(changes: UsageChanges(rescan: [.codex]))
        #expect(codex.days.totalUsage.requests == 2 && codex.sources[.agy]?.failed == 1)
        try original.write(to: dbURL, options: .atomic)
        let recovered = try await index.refresh(changes: UsageChanges(rescan: [.agy]))
        #expect(!recovered.incomplete)
        #expect(recovered.days == codex.days)
        try Data("broken again".utf8).write(to: dbURL, options: .atomic)
        #expect(try await index.refresh(changes: UsageChanges(rescan: [.agy])).incomplete)
        try FileManager.default.removeItem(at: dbURL)
        let removed = try await index.refresh(changes: UsageChanges(rescan: [.agy]))
        #expect(!removed.incomplete && removed.days.totalUsage.requests == 1)
        #expect(try await UsageIndex(home: home, folder: home.appending(path: "cold")).refresh().days == removed.days)
    }

    @Test func partialLogUpdatesAndRotationKeepUnrelatedClientsAndMatchAColdBuild() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let row =
            #"{"type":"token_usage_record","timestamp":"2026-12-18T11:55:32Z","payload":{"response_id":"one","model":"gpt-6.3-astra","usage":{"input_tokens":15,"output_tokens":5}}}"#
            + "\n"
        let file = try log(row, in: home, path: ".codex/sessions/test.jsonl")
        let second = try log(
            row.replacingOccurrences(of: "one", with: "two"), in: home, path: ".codex/archived_sessions/other.jsonl")
        let claude =
            #"{"type":"assistant","timestamp":"2026-12-17T11:55:32Z","message":{"role":"assistant","model":"claude-opus-5-5","id":"m1","usage":{"input_tokens":2,"output_tokens":8}}}"#
        let other = try log(claude, in: home, path: ".claude/projects/p/session.jsonl")
        let initial = try await index.refresh()
        #expect(initial.days.totalUsage.requests == 3)
        let routes = UsageLocations(home: home, folder: folder)
        var edits = UsageChanges()
        routes.record(file.path, flags: UInt32(kFSEventStreamEventFlagItemModified), in: &edits)
        #expect(edits.files[file] == .codex && edits.rescan.isEmpty && !edits.full)
        let append = try FileHandle(forWritingTo: file)
        try append.seekToEnd()
        try append.write(contentsOf: Data(row.replacingOccurrences(of: "one", with: "three").utf8))
        try append.close()
        try FileManager.default.removeItem(at: other)
        let incremental = try await index.refresh(changes: edits)
        #expect(incremental.days.totalUsage.requests == 4)
        #expect(incremental.sources[.claude]?.files == 1)
        #expect(incremental.sources[.codex]?.files == 2)
        let removed = try await index.refresh(changes: UsageChanges(rescan: [.claude]))
        #expect(removed.days.totalUsage.requests == 3)
        try FileManager.default.moveItem(
            at: second, to: second.deletingLastPathComponent().appending(path: "renamed.jsonl"))
        routes.record(second.path, flags: UInt32(kFSEventStreamEventFlagItemRenamed), in: &edits)
        #expect(edits.rescan == [.codex])
        let rotated = try await index.refresh(changes: edits)
        let cold = try await UsageIndex(home: home, folder: home.appending(path: "rebuilt")).refresh()
        #expect(rotated.days == cold.days)
        #expect(rotated.sources == cold.sources)
        #expect(rotated.quotas == cold.quotas)
        try Data().write(to: file)
        #expect(try await index.refresh(changes: UsageChanges(files: [file: .codex])).days.totalUsage.requests == 1)
    }

    @Test func repeatedNotificationsKeepUsageAndReloadLocalQuotas() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        let row =
            #"{"type":"event_msg","timestamp":"2026-12-18T12:02:10Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":4}},"rate_limits":{"primary":{"window_minutes":300,"used_percent":25}}}}"#
        for i in 0..<256 {
            try log(row + "\n", in: home, path: ".codex/sessions/\(i).jsonl")
        }
        let first = try await index.refresh()
        #expect(first.days.totalUsage.requests == 256)
        #expect(first.quotas.first?.windows.first?.remaining == 75)
        let file = try #require(await index.recentLogs.first?.url)
        let duplicate = UsageChanges(files: [file: .codex])
        let snapshot = UsageChanges(snapshots: true)
        try SnapshotReader.capture(
            Data(#"{"rate_limits":{"five_hour":{"used_percentage":40}}}"#.utf8), client: "claude", folder: folder)
        for i in 0..<100 {
            let current = try await index.refresh(changes: i.isMultiple(of: 2) ? snapshot : duplicate)
            #expect(current.days == first.days)
            #expect(current.sources == first.sources)
            #expect(current.quotas.map(\.id) == ["codex", "claude"])
        }
        let paused = try await index.refresh(excludingQuotas: ["codex", "claude"], changes: duplicate)
        #expect(paused.quotas.isEmpty && paused.days == first.days)
        try FileManager.default.removeItem(at: file)
        let removed = try await index.refresh(changes: duplicate)
        #expect(removed.days.totalUsage.requests == 255)
    }

    @Test func newFileSnapshotWALAndDropRecoveryAreScoped() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let index = UsageIndex(home: home, folder: folder)
        _ = try await index.refresh()
        let routes = UsageLocations(home: home, folder: folder)
        var edits = UsageChanges()
        routes.record(folder.appending(path: UsageStore.filename + "-wal").path, flags: 0, in: &edits)
        routes.record(home.appending(path: ".local/share/opencode/opencode.db-shm").path, flags: 0, in: &edits)
        #expect(edits.isEmpty)
        let file = try log(
            #"{"type":"token_usage_record","timestamp":"2026-12-18T12:02:10Z","payload":{"response_id":"new","model":"gpt-5.4","usage":{"input_tokens":4,"output_tokens":2}}}"#
                + "\n", in: home, path: ".codex/sessions/new.jsonl")
        routes.record(file.path, flags: UInt32(kFSEventStreamEventFlagItemCreated), in: &edits)
        let fresh = try await index.refresh(changes: edits)
        #expect(fresh.days.totalUsage.tokens.total == 6)
        try SnapshotReader.capture(
            Data(#"{"rate_limits":{"five_hour":{"used_percentage":40}}}"#.utf8), client: "claude", folder: folder)
        var quota = UsageChanges()
        routes.record(folder.appending(path: "claude-limits.json").path, flags: 0, in: &quota)
        #expect(quota.snapshots)
        let observed = try await index.refresh(changes: quota)
        #expect(observed.days == fresh.days && observed.quotas.first?.windows.first?.remaining == 60)
        routes.record(home.appending(path: ".local/share/opencode/opencode.db-wal").path, flags: 0, in: &quota)
        edits.merge(quota)
        #expect(edits.rescan == [.opencode] && edits.snapshots && edits.files.count == 1)
        routes.record(home.path, flags: UInt32(kFSEventStreamEventFlagMustScanSubDirs), in: &edits)
        #expect(edits.full)
        try FileManager.default.removeItem(at: file)
        #expect(try await index.refresh(changes: edits).days.isEmpty)
    }

    @Test func cursorCacheDiscoveryAndFileEventsAgree() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let routes = UsageLocations(home: home, folder: home.appending(path: "index"))
        for name in ["usage.csv", "usage.json", "usage.month.csv", "usage-old.csv", "usage.txt"] {
            let file = try log("", in: home, path: ".config/tokens/cursor-cache/" + name)
            var changes = UsageChanges()
            routes.record(file.path, flags: 0, in: &changes)
            #expect(changes.rescan.contains(.cursor) == ["usage.csv", "usage.json", "usage.month.csv"].contains(name))
        }
        let files = SourceFile.discover(home: home, only: [.cursor]).files
        #expect(Set(files.map { $0.url.lastPathComponent }) == ["usage.json", "usage.month.csv"])
    }

    @Test func cursorCacheFallsBackAndRecoversWithoutDoubleCounting() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        var index = UsageIndex(home: home, folder: folder)
        let csv = try log(
            "Date,Model,Input Tokens,Output Tokens\n2026-11-01T10:00:00Z,auto,10,2\n",
            in: home, path: ".config/tokens/cursor-cache/usage.month.csv")
        let json = csv.deletingPathExtension().appendingPathExtension("json")
        let preferred = Data(
            #"{"usageEventsDisplay":[{"timestamp":"2026-11-01T10:00:00Z","model":"auto","tokenUsage":{"inputTokens":90}}]}"#
                .utf8
        )
        let routes = UsageLocations(home: home, folder: folder)
        func check(_ file: URL, tokens: Int) async throws {
            var edits = UsageChanges()
            routes.record(file.path, flags: 0, in: &edits)
            let updated = try await index.refresh(changes: edits)
            #expect(updated.days.totalUsage.tokens.total == tokens)
            #expect(updated.days.totalUsage.requests == 1)
            #expect(updated.sources[.cursor]?.files == 1)
            let cold = UsageIndex(home: home, folder: home.appending(path: UUID().uuidString))
            #expect(try await cold.refresh().days == updated.days)
        }
        try await check(csv, tokens: 12)
        try Data("{".utf8).write(to: json)
        try await check(json, tokens: 12)
        index = UsageIndex(home: home, folder: folder)
        let revised = Data("Date,Model,Input Tokens,Output Tokens\n2026-11-01T10:00:00Z,auto,25,2\n".utf8)
        try revised.write(to: csv, options: .atomic)
        try await check(csv, tokens: 27)
        try preferred.write(to: json, options: .atomic)
        try await check(json, tokens: 90)
        try Data("{}".utf8).write(to: json, options: .atomic)
        try await check(json, tokens: 27)
        try FileManager.default.removeItem(at: csv)
        let missing = try await index.refresh(changes: UsageChanges(rescan: [.cursor]))
        #expect(missing.days.isEmpty && missing.incomplete)
        try revised.write(to: csv, options: .atomic)
        try FileManager.default.removeItem(at: json)
        try await check(json, tokens: 27)
    }

    @Test func cursorCacheIgnoresDirectoriesAndSymlinksWithJSONNames() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let csv = try log("", in: home, path: ".config/tokens/cursor-cache/usage.csv")
        let json = csv.deletingPathExtension().appendingPathExtension("json")
        let fm = FileManager.default
        try fm.createDirectory(at: json, withIntermediateDirectories: false)
        #expect(SourceFile.discover(home: home, only: [.cursor]).files.map(\.url.lastPathComponent) == ["usage.csv"])
        try fm.removeItem(at: json)
        try fm.createSymbolicLink(at: json, withDestinationURL: csv)
        #expect(SourceFile.discover(home: home, only: [.cursor]).files.map(\.url.lastPathComponent) == ["usage.csv"])
    }

    @Test func ongoingWritesAreReportedBeforeTheFileIsClosed() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        for i in 0..<6 {
            try log("", in: home, path: ".codex/sessions/\(i).jsonl")
        }
        let index = UsageIndex(home: home, folder: folder)
        _ = try await index.refresh()
        let active = await index.recentLogs
        #expect(active.count == 4)
        let first = try #require(active.first)
        let received = Events()
        let routes = UsageLocations(home: home, folder: folder)
        let stream = try #require(
            UsageWatcher(locations: routes) { changes in
                Task { await received.record(changes) }
            })
        stream.follow(active)
        defer { withExtendedLifetime(stream) {} }
        let sink = try FileHandle(forWritingTo: first.url)
        defer { try? sink.close() }
        try sink.write(contentsOf: Data("{}\n".utf8))
        let end = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < end {
            if await received.has(first.url) { break }
            try await Task.sleep(for: .milliseconds(80))
        }
        #expect(await received.has(first.url))
        stream.follow([])
    }

    @Test func eventStreamDeliversAnActualAppend() async throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try log("", in: home, path: ".codex/sessions/active.jsonl")
        let routes = UsageLocations(home: home, folder: home.appending(path: "index"))
        let received = Events()
        let stream = try #require(
            UsageWatcher(locations: routes) { edits in
                Task { await received.record(edits) }
            })
        defer { withExtendedLifetime(stream) {} }
        let sink = try FileHandle(forWritingTo: file)
        try sink.write(contentsOf: Data("{}\n".utf8))
        try sink.close()
        let end = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < end {
            if await received.has(file) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(await received.has(file))
    }
}

private actor Events {
    private var collected = UsageChanges()
    func record(_ edits: UsageChanges) { collected.merge(edits) }
    func has(_ file: URL) -> Bool { collected.files[file] == .codex }
}
