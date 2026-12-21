import Foundation
import Testing

struct QuotaTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEKO_TEST_KEYCHAIN"] == "1"))
    func temporaryKeychainRoundTripDoesNotMakeARequest() async throws {
        let client = QuotaClient(bundleID: "io.github.js-banana.neko.tests." + UUID().uuidString)
        let account = APIAccount(provider: .compatible, name: "Test", customURL: "https://example.invalid/usage")
        let fixture = UUID().uuidString
        try await client.save(fixture, for: account)
        do {
            let request = try await client.authorizedRequest(account)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + fixture)
            #expect(try await client.matches(fixture, account: account))
            #expect(try await !client.matches("different", account: account))
            let quiet = try await client.authorizedRequest(account, background: true)
            #expect(quiet.url == request.url)
        } catch {
            try await client.remove(account)
            throw error
        }
        try await client.remove(account)
        await #expect(throws: QuotaError.self) { try await client.authorizedRequest(account) }
    }

    @Test func claudeAndAgyCallbacksPersistOnlyTheQuota() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "index")
        let claude =
            #"{"cwd":"sensitive","session_id":"private","rate_limits":{"five_hour":{"used_percentage":33,"resets_at":1850000000},"seven_day":{"used_percentage":40,"resets_at":1851000000}}}"#
        let agy =
            #"{"email":"private","quota":{"gemini-weekly":{"remaining_fraction":0.2,"reset_time":"2028-11-01T12:00:00Z"},"3p-5h":{"disabled":true,"remaining_fraction":1}}}"#
        try SnapshotReader.capture(Data(claude.utf8), client: "claude", folder: folder)
        try SnapshotReader.capture(Data(agy.utf8), client: "agy", folder: folder)
        try SnapshotReader.capture(Data("{}".utf8), client: "agy", folder: folder)
        let local = SnapshotReader.local(home: root, folder: folder)
        #expect(local.count == 2)
        let loaded = try #require(local.first { $0.id == "claude" })
        #expect(loaded.windows.map(\.remaining) == [67, 60])
        #expect(loaded.activeWindows(at: Date(timeIntervalSince1970: 1850000001)).map(\.name) == ["每周"])
        let agyQuota = try #require(local.first { $0.id == "agy" })
        #expect(agyQuota.windows.count == 1)
        #expect(agyQuota.windows[0].remaining == 20)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: []) {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("sensitive"))
            #expect(!text.contains("private"))
        }
    }

    @Test func separateSubscriptionWindowsNeverReplaceTheOverallWeek() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sample: [String: Any] = [
            "seven_day": ["utilization": 30, "resets_at": 1_800_086_400],
            "seven_day_opus": ["utilization": 100, "resets_at": "2027-01-15T09:00:00Z"],
            "seven_day_sonnet": ["utilization": 0, "resets_at": NSNull()],
            "seven_day_oauth_apps": ["utilization": 25, "resets_at": 1_800_001_000],
        ]
        let quota = try #require(
            SnapshotReader.parse(
                sample, id: "hud", title: "Claude", source: "HUD", fallbackDate: now))
        #expect(quota.windows.map(\.remaining) == [70, 0, 100, 75])
        #expect(Set(quota.windows.map(\.id)).count == 4)
        #expect(quota.activeWindows(at: now.addingTimeInterval(3600)).map(\.name) == ["每周"])
    }

    @Test func capturedQuotaRequiresTheMatchingRegularFile() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "index")
        let value = #"{"rate_limits":{"seven_day":{"used_percentage":20}}}"#
        try SnapshotReader.capture(Data(value.utf8), client: "claude", folder: folder)
        let claude = folder.appending(path: "claude-limits.json")
        let agy = folder.appending(path: "agy-limits.json")
        try FileManager.default.moveItem(at: claude, to: agy)
        try FileManager.default.createSymbolicLink(at: claude, withDestinationURL: agy)
        #expect(SnapshotReader.local(home: home, folder: folder).isEmpty)
    }

    @Test func newestClaudeSnapshotWinsWithoutBackfillingMissingPeriods() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let hud = home.appending(path: ".claude/plugins/claude-hud")
        try FileManager.default.createDirectory(at: hud, withIntermediateDirectories: true)
        let old = #"{"updated_at":"2026-01-01T00:00:00Z","rate_limits":{"seven_day":{"used_percentage":20}}}"#
        let new = #"{"updated_at":"2026-01-02T00:00:00Z","rate_limits":{"five_hour":{"used_percentage":30}}}"#
        let file = hud.appending(path: "heartbeat.json")
        let routes = UsageLocations(home: home, folder: home)
        var changes = UsageChanges()
        routes.record(file.path, flags: 0, in: &changes)
        #expect(changes.snapshots)
        for (heartbeat, captured) in [(old, new), (new, old)] {
            try Data(heartbeat.utf8).write(to: file)
            try SnapshotReader.capture(Data(captured.utf8), client: "claude", folder: home)
            let snapshots = SnapshotReader.local(home: home, folder: home)
            #expect(snapshots.count == 1)
            #expect(snapshots.first?.windows.map(\.remaining) == [70])
        }
        let empty = Quota(id: "claude", title: "Claude Code", source: "test", observed: .distantFuture)
        try JSONEncoder().encode(empty).write(to: home.appending(path: "claude-limits.json"))
        #expect(throws: CocoaError.self) { try SnapshotReader.captured(in: home, agent: .claude) }
        let latest = try #require(SnapshotReader.local(home: home, folder: home).first)
        #expect(latest.windows.map(\.remaining) == [70])
    }

    @Test func claudeHUDReadsTheConfiguredPathAndPreservesObservationTime() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let hud = home.appending(path: ".claude/plugins/claude-hud")
        try FileManager.default.createDirectory(at: hud, withIntermediateDirectories: true)
        try Data(#"{"display":{"externalUsagePath":"~/gateway.json"}}"#.utf8).write(
            to: hud.appending(path: "config.json"))
        let input =
            #"{"updated_at":"2026-01-02T03:04:05Z","five_hour":{"used_percentage":0,"resets_at":"2026-01-02T08:00:00Z"},"seven_day":{"used_percentage":100,"resets_at":null}}"#
        try Data(input.utf8).write(to: home.appending(path: "gateway.json"))
        let quota = try #require(SnapshotReader.local(home: home, folder: home).first)
        #expect(quota.id == "hud")
        #expect(quota.observed == Timestamp.parse("2026-01-02T03:04:05Z"))
        #expect(quota.windows.map(\.remaining) == [100, 0])
        #expect(quota.activeWindows(at: quota.observed.addingTimeInterval(18_000)).isEmpty)
    }

    @Test func officialAgyCommandShapeUsesRemainingFractionsAndCounts() throws {
        let input =
            #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini","buckets":[{"id":"gemini-weekly","remaining_fraction":0.75},{"id":"credits","remaining_amount":4},{"id":"3p-5h","disabled":true,"remaining_fraction":0.42}]}]}}}"#
        let document = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        let result = try Antigravity.parse(document, observed: .now, source: "CLI")
        #expect(result.windows.map(\.remaining) == [75])
        #expect(result.allowances?.first?.remaining == 4)
        #expect(Antigravity.supportedVersion("agy version 1.5.22"))
        #expect(!Antigravity.supportedVersion("v1.5.21"))
        #expect(throws: QuotaError.self) {
            try Antigravity.parse(["status": "ERROR", "command": document["command"]!], observed: .now, source: "CLI")
        }
    }

    @Test func apiResponsesNormalizeAmountsWithoutConfusingUnits() throws {
        let deepSeek = APIAccount(provider: .deepSeek, name: "DeepSeek")
        let deepJSON =
            #"{"balance_infos":[{"currency":"CNY","total_balance":"72.34","topped_up_balance":"70.00","granted_balance":"2.34"}]}"#
        let result = try deepSeek.parse(Data(deepJSON.utf8), observed: .now)
        #expect(result.balances.first?.total == 72.34)
        #expect(result.balances.first?.granted == 2.34)
        let glm = APIAccount(provider: .bigModel, name: "GLM")
        let walletJSON =
            #"{"success":true,"data":{"availableBalance":"11.2","rechargeAmount":20,"giveAmount":2.50,"totalSpendAmount":11.3}}"#
        let balance = try glm.parse(Data(walletJSON.utf8), observed: .now).balances.first
        #expect(balance?.total == 11.2)
        #expect(balance?.spend == 11.3)
        let plan = APIAccount(provider: .glmPlan, name: "GLM")
        let limitsJSON =
            #"{"data":{"limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":20,"nextResetTime":1800123456000},{"type":"CREDIT_LIMIT","unit":6,"usage":40,"remaining":12}]}}"#
        let limits = try plan.parse(Data(limitsJSON.utf8), observed: .now).windows
        #expect(limits.map(\.remaining) == [80, 30])
        #expect(limits.first?.reset == Date(timeIntervalSince1970: 1800123456))
        #expect(throws: QuotaError.self) { try plan.parse(Data("{}".utf8), observed: .now) }
    }

    @Test func apiKeyIsBoundToADestinationAndNeverEncodedInMetadata() throws {
        var account = APIAccount(provider: .compatible, name: "Test", customURL: "https://example.org/usage")
        let request = try account.request(key: "fixture-only")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-only")
        #expect(!String(decoding: try JSONEncoder().encode(account), as: UTF8.self).contains("fixture-only"))
        let original = account.keychainAccount
        account.customURL = "https://other.example.org/usage"
        #expect(account.keychainAccount != original)
        for url in ["http://example.org", "https://example.org?key=bad", "https://user:pass@example.org"] {
            account.customURL = url
            #expect(throws: QuotaError.self) { try account.request(key: "fixture-only") }
        }
    }
}
