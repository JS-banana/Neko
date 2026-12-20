import Foundation
import Testing

struct MigrationTests {
    @Test func freshInstallAndExistingIndexesStayIndependent() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appending(path: LegacyMigration.legacyID)
        let new = root.appending(path: LegacyMigration.releaseID)
        try LegacyMigration.copyFiles(from: old, to: new)
        #expect(!FileManager.default.fileExists(atPath: new.path))
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        for name in ["usage-v1.sqlite", "usage-v3.sqlite", "usage-v3.sqlite-wal", "private.txt"] {
            try Data("untouched".utf8).write(to: old.appending(path: name))
        }
        try LegacyMigration.copyFiles(from: old, to: new)
        #expect(try FileManager.default.contentsOfDirectory(atPath: new.path).isEmpty)
        #expect(try String(contentsOf: old.appending(path: "usage-v1.sqlite"), encoding: .utf8) == "untouched")
        #expect(try String(contentsOf: old.appending(path: "usage-v3.sqlite"), encoding: .utf8) == "untouched")
    }

    @Test func migrationRetriesWithoutDuplicatingImportsOrReplacingNewSnapshots() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appending(path: LegacyMigration.legacyID)
        let new = root.appending(path: LegacyMigration.releaseID)
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        let sample = root.appending(path: "sample.csv")
        let table = "Date,Model,Input Tokens,Output Tokens,Cost\n2026-12-01T03:00:00Z,auto,100,20,0.42\n"
        try Data(table.utf8).write(to: sample)
        let oldIndex = UsageIndex(home: root, folder: old)
        #expect(try await oldIndex.importCursor(sample) == 1)
        let claude = #"{"rate_limits":{"seven_day":{"used_percentage":22}}}"#
        try SnapshotReader.capture(Data(claude.utf8), client: "claude", folder: old)
        try SnapshotReader.capture(
            Data(claude.replacingOccurrences(of: "22", with: "31").utf8), client: "claude", folder: new)
        let agy = old.appending(path: "agy-limits.json")
        try Data("{".utf8).write(to: agy)
        let index = UsageIndex(home: root, folder: new)
        await #expect(throws: (any Error).self) { try await index.importLegacyFiles() }
        let usage = try await index.refresh().days.totalUsage
        #expect(usage.cost == 0.42)
        try SnapshotReader.capture(
            Data(#"{"quota":{"gemini-weekly":{"remaining_fraction":0.2}}}"#.utf8), client: "agy", folder: old)
        let damaged = old.appending(path: "Cursor/damaged.scopeusage")
        try Data("not a record".utf8).write(to: damaged)
        await #expect(throws: LegacyMigration.Incomplete.self) { try await index.importLegacyFiles() }
        #expect(fm.fileExists(atPath: new.appending(path: "agy-limits.json").path))
        try fm.removeItem(at: damaged)
        try await index.importLegacyFiles()
        try await index.importLegacyFiles()
        #expect(try await index.importCursor(sample) == 1)
        let migrated = try await index.refresh()
        #expect(migrated.days.totalUsage == usage)
        #expect(migrated.sources[.cursor]?.files == 1)
        #expect(migrated.quotas.first { $0.id == "claude" }?.windows.first?.remaining == 69)
        let original = try await oldIndex.refresh()
        #expect(original.days == migrated.days)
        #expect(original.quotas.first { $0.id == "claude" }?.windows.first?.remaining == 78)
        #expect(original.quotas.first { $0.id == "agy" } == migrated.quotas.first { $0.id == "agy" })
    }

    @Test func existingPreferencesWinAndInterruptedSettingsMergeIsIdempotent() throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shared = APIAccount(provider: .bigModel, name: "new")
        let old = APIAccount(provider: .deepSeek, name: "old")
        defaults.set(0, forKey: "intervalMinutes")
        defaults.set(try JSONEncoder().encode([shared]), forKey: "accounts.v1")
        let source: [String: Any] = [
            "accounts.v1": try JSONEncoder().encode([shared, old]),
            "menuMode": "最低剩余额度", "intervalMinutes": 15, "SUEnableAutomaticChecks": false,
            "SUAutomaticallyUpdate": true, "updates.lastSuccessfulCheck": Date.now, "unrelated": true,
        ]
        for _ in 0...1 {
            defaults.removeObject(forKey: LegacyMigration.settingsKey)
            try LegacyMigration.migrateSettings(from: source, into: defaults)
        }
        #expect(defaults.integer(forKey: "intervalMinutes") == 0)
        #expect(defaults.string(forKey: "menuMode") == "最低剩余额度")
        #expect(defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool == false)
        #expect(defaults.bool(forKey: "SUAutomaticallyUpdate"))
        #expect(defaults.object(forKey: "updates.lastSuccessfulCheck") == nil)
        #expect(defaults.object(forKey: "unrelated") == nil)
        let accounts = try APIAccount.saved(in: defaults)
        #expect(accounts.first == shared)
        #expect(accounts.map(\.id) == [shared.id, old.id])
        #expect(accounts.last?.needsLegacyKey == true)
        defaults.set(try JSONEncoder().encode([shared]), forKey: "accounts.v1")
        try LegacyMigration.migrateSettings(from: source, into: defaults)
        #expect(try APIAccount.saved(in: defaults) == [shared])
    }

    @Test func malformedMetadataIsNotSilentlyReplaced() throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let invalid = Data("[".utf8)
        defaults.set(invalid, forKey: "accounts.v1")
        #expect(throws: (any Error).self) {
            try LegacyMigration.migrateSettings(from: ["accounts.v1": Data("[]".utf8)], into: defaults)
        }
        #expect(defaults.data(forKey: "accounts.v1") == invalid)
        #expect(!defaults.bool(forKey: LegacyMigration.settingsKey))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEKO_TEST_KEYCHAIN"] == "1"))
    func copyTemporaryKeyRetriesAndPreservesBothStores() async throws {
        let prefix = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let old = QuotaClient(bundleID: prefix)
        let new = QuotaClient(bundleID: prefix + ".target")
        let account = APIAccount(provider: .compatible, name: "Migration", customURL: "https://example.invalid/usage")
        let fixture = UUID().uuidString
        await #expect(throws: QuotaError.self) { try await new.copyKey(for: account, from: prefix) }
        try await old.save(fixture, for: account)
        do {
            try await new.copyKey(for: account, from: prefix)
            try await new.copyKey(for: account, from: prefix)
            let source = try await old.authorizedRequest(account)
            let target = try await new.authorizedRequest(account)
            #expect(
                source.value(forHTTPHeaderField: "Authorization") == target.value(forHTTPHeaderField: "Authorization"))
            try await new.remove(account)
            _ = try await old.authorizedRequest(account)
        } catch {
            try? await new.remove(account)
            try? await old.remove(account)
            throw error
        }
        try await old.remove(account)
    }
}
