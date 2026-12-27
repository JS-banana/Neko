import Foundation
import Testing

@MainActor
struct ConnectionTests {
    private let now = Date(timeIntervalSince1970: 1_797_740_000)

    private func quota(
        _ code: String? = "prolite", used: Double = 32, duration: Int = 10_080,
        observed: Date? = nil, reset: Date? = nil
    ) throws -> Quota {
        let window = CodexLimits.Period(
            window_minutes: duration, used_percent: used,
            resets_at: (reset ?? now.addingTimeInterval(86400)).timeIntervalSince1970)
        return try #require(CodexLimits(plan_type: code, primary: window).quota(at: observed ?? now))
    }

    @Test func knownOfficialEnumsAreExactAndThirdPartyLabelsStayLiteral() throws {
        let plans = [
            "prolite": "Pro 100", "pro": "Pro 200", "promax": "Pro 500", "plus": "Plus",
            "team": "Business", "self_serve_business_prolite": "Business Premium",
            "business": "Enterprise", "edu": "Edu", "edu_pro": "Edu Pro", "edu_plus": "Edu Plus",
            "sci_plus": "Academic Researchers Plus", "enterprise_cbp_automation": "Enterprise (Automation)",
        ]
        for (code, label) in plans {
            let result = try quota(code)
            #expect(result.planName == label)
            #expect(result.plan == code)
            #expect(result.codexWeek(at: now)?.remaining == 68)
        }
        #expect(try quota(nil).planName == nil)
        #expect(try quota("future_pro_lite").planName == nil)
        #expect(try quota("unknown").planName == nil)
        #expect(try quota("pro").sharedWeeklyPlan)
        #expect(try !quota("edu_pro").sharedWeeklyPlan)
        let thirdParty = SnapshotReader.parse(
            ["plan": "Pro", "five_hour": ["used_percentage": 12]],
            id: "hud", title: "Claude", source: "HUD", fallbackDate: now)
        #expect(thirdParty?.planName == "Pro")
        #expect(try quota(used: 117).codexWeek(at: now)?.remaining == 0)
        let camel = Data(#"{"planType":"promax","secondary":{"window_minutes":10080,"used_percent":32}}"#.utf8)
        #expect(try JSONDecoder().decode(CodexLimits.self, from: camel).quota(at: now)?.planName == "Pro 500")
        let mismatched = CodexLimits(limit_id: "other", primary: .init(window_minutes: 10080, used_percent: 30))
        #expect(mismatched.quota(at: now) == nil)
        let glm = APIAccount(provider: .glmPlan, name: "GLM")
        let json =
            #"{"data":{"planName":"GLM Coding Plan Max","limits":[{"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":20}]}}"#
        #expect(try glm.parse(Data(json.utf8), observed: now).planName == "GLM Coding Plan Max")
    }

    @Test func selectionOrderVisibilityAndExpiryAreIndependentOfUtilization() throws {
        var value = try quota(reset: now.addingTimeInterval(60))
        let short = try quota(used: 95, duration: 300).windows[0]
        value.windows.append(short)
        var row = Connection(id: "codex", quota: value, options: .init())
        #expect(row.windows(at: now).map(\.name) == ["5 小时", "每周"])
        #expect(value.nextChange(after: now) == now.addingTimeInterval(60))
        #expect(value.codexWeek(at: now.addingTimeInterval(60)) == nil)
        #expect(row.windows(at: now.addingTimeInterval(60)).map(\.remaining) == [5])
        row.options.order = value.windows.map(\.id)
        #expect(row.windows(at: now, inPopover: true).map(\.name) == ["5 小时", "每周"])
        row.options.hiddenPeriods = [short.id]
        #expect(row.windows(at: now, inPopover: true).map(\.name) == ["每周"])
        #expect(row.windows(at: now).count == 2)
        #expect(!row.visibleInPopover(at: now.addingTimeInterval(60)))
        let stale = try quota(observed: now.addingTimeInterval(-3600))
        #expect(stale.activeWindows(at: now).count == 1)
        #expect(stale.codexWeek(at: now) == nil)
        let noReset = try #require(CodexLimits(primary: .init(window_minutes: 10080, used_percent: 10)).quota(at: now))
        #expect(noReset.activeWindows(at: now.addingTimeInterval(3600)).isEmpty)
        #expect(try quota(duration: 300).codexWeek(at: now) == nil)
    }

    @Test func groupedLimitsKeepShortWindowsAboveWeeklyOnBothSurfaces() throws {
        let buckets = ["3p-weekly", "gemini-weekly", "3p-5h", "gemini-5h"]
        let local = Dictionary(uniqueKeysWithValues: buckets.map { ($0, ["remaining_fraction": 0.5]) })
        let quota = try Antigravity.parse(["quota": local], observed: now, source: "test")
        var row = Connection(id: "agy", quota: quota, options: .init())
        let expected = ["Gemini · 5 小时", "Gemini · 每周", "Claude / GPT · 5 小时", "Claude / GPT · 每周"]
        #expect(row.windows(at: now).map(\.name) == expected)
        #expect(row.windows(at: now, inPopover: true).map(\.name) == expected)
        let weekly = try #require(quota.windows.first { $0.scope == "3p-weekly" })
        row.options.order = [weekly.id]
        #expect(row.windows(at: now).map(\.name) == expected)
        row.options.hiddenPeriods = [weekly.id]
        #expect(row.windows(at: now, inPopover: true).map(\.name) == Array(expected.prefix(3)))
    }

    @Test func menuHidesMissingOrConflictingQuotasButKeepsZeroRemaining() throws {
        var row = Connection(id: "codex", options: AccountOptions(connected: true))
        #expect(!row.visibleInPopover(at: now))
        row.quota = try quota(used: 100)
        #expect(row.visibleInPopover(at: now))
        #expect(row.statusQuota(at: now)?.codexWeek(at: now)?.remaining == 0)
        row.conflict = true
        #expect(!row.visibleInPopover(at: now))
        #expect(row.statusQuota(at: now) == nil)
    }

    @Test func accountSwitchAndFailureRetainOnlyOneObservation() async throws {
        let accounts = Accounts(bundleID: "test", defaults: nil)
        var signedIn = try quota("pro", duration: 300)
        signedIn.codexOrigin = .appServer
        signedIn.accountFingerprint = "first"
        await accounts.read("codex") { signedIn }
        accounts.display["codex"].hiddenPeriods = [signedIn.windows[0].id]
        let local = try quota("promax", observed: now.addingTimeInterval(1))
        let rows = accounts.display.rows(
            local: [local], active: accounts.latest, saved: [], now: now.addingTimeInterval(2))
        #expect(rows.count == 1)
        #expect(rows.first?.conflict == true)
        #expect(rows.first?.quota?.planName == "Pro 200")
        #expect(rows.first?.quota?.codexWeek(at: now) == nil)
        await accounts.read("codex") { throw CodexAccount.Failure.timeout }
        #expect(accounts.latest["codex"] == signedIn)
        #expect(accounts.errors["codex"] == CodexAccount.Failure.timeout.localizedDescription)
        #expect(accounts.loading.isEmpty)
        var other = local
        other.accountFingerprint = "second"
        other.codexOrigin = .appServer
        await accounts.read("codex") { other }
        #expect(accounts.display["codex"].hiddenPeriods.isEmpty)
        #expect(accounts.latest["codex"]?.planName == "Pro 500")
        #expect(accounts.latest["codex"]?.windows.count == 1)
        #expect(accounts.errors.isEmpty)
    }

    @Test func localRemovalSurvivesRescanAndExplicitReconnect() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = try quota()
        let accounts = Accounts(bundleID: suite, defaults: defaults)
        let rows = accounts.display.rows(local: [local], active: [:], saved: [], now: now)
        let row = try #require(rows.first)
        accounts.display["codex"].paused = true
        await accounts.read("codex") {
            Issue.record("Paused account was queried"); return local
        }
        #expect(accounts.latest.isEmpty)
        #expect(await accounts.remove(row))
        let reopened = Accounts(bundleID: suite, defaults: defaults)
        #expect(reopened.display.rows(local: [local], active: [:], saved: [], now: now).isEmpty)
        reopened.display.connect("codex")
        #expect(reopened.display.rows(local: [local], active: [:], saved: [], now: now).count == 1)
        #expect(!reopened.display.excludedIDs.contains("codex"))
    }

    @Test func readingsAnimateOnlyAcrossComparableSnapshots() throws {
        func identity(_ item: Quota, at time: Date? = nil) -> ReadingIdentity {
            ReadingIdentity(quota: item, window: item.windows[0], now: time ?? now)
        }
        let before = try quota()
        #expect(try identity(before) == identity(quota(used: 59)))
        #expect(try identity(before) != identity(quota(reset: now.addingTimeInterval(7200))))
        #expect(try identity(before) != identity(quota("promax")))
        #expect(identity(before) != identity(before, at: now.addingTimeInterval(3600)))
        var switched = before
        switched.accountFingerprint = "new"
        #expect(identity(before) != identity(switched))
        #expect(Timestamp.parse("2026-12-20T08:00:00.000+08:00") == Timestamp.parse("2026-12-20T00:00:00Z"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEKO_TEST_KEYCHAIN"] == "1"))
    func replacesKeysOnlyForTheExplicitEndpoint() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = APIAccount(provider: .compatible, name: "first", customURL: "https://example.invalid/usage")
        let accounts = Accounts(bundleID: suite, defaults: defaults)
        let client = QuotaClient(bundleID: suite)
        var changed = account
        changed.customURL = "https://billing.invalid/usage"
        var renamed = account
        renamed.name = "renamed"
        let secret = UUID().uuidString, replacement = UUID().uuidString
        do {
            try await accounts.save(account, key: secret)
            try await accounts.save(renamed, key: "", replacing: account)
            #expect(try APIAccount.saved(in: defaults) == [renamed])
            try await accounts.save(renamed, key: replacement, replacing: renamed)
            let request = try await client.authorizedRequest(renamed)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + replacement)
            await #expect(throws: QuotaError.self) { try await accounts.save(changed, key: "", replacing: renamed) }
            // Simulate interruption after the new endpoint key was written.
            try await client.save(UUID().uuidString, for: changed)
            try await accounts.save(changed, key: secret, replacing: renamed)
            await #expect(throws: QuotaError.self) { try await client.authorizedRequest(renamed) }
            let target = try await client.authorizedRequest(changed)
            #expect(target.url?.host == "billing.invalid")
            #expect(target.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret)
            let connection = Connection(id: changed.id, api: changed, options: .init())
            #expect(await accounts.remove(connection))
            #expect(try APIAccount.saved(in: defaults).isEmpty)
            await #expect(throws: QuotaError.self) { try await client.authorizedRequest(changed) }
        } catch {
            try? await client.remove(account)
            try? await client.remove(changed)
            throw error
        }
    }
}

extension UsageTests {
    @Test func suspendedQuotasDoNotBlockUsageOrLoseTheLastSnapshotOnResume() async throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let index = UsageIndex(home: home, folder: home.appending(path: "index"))
        try log(
            """
            {"type":"event_msg","timestamp":"2026-12-01T12:20:00Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":12,"output_tokens":8}},"rate_limits":{"plan_type":"pro","primary":{"window_minutes":10080,"used_percent":42}}}}
            """ + "\n", in: home, path: ".codex/sessions/status.jsonl")
        try log(
            #"{"updated_at":"2026-12-01T12:00:00Z","five_hour":{"used_percentage":4}}"#,
            in: home, path: ".claude/tokenscope-usage.json")
        let suspended = try await index.refresh(excludingQuotas: ["codex", "claude"])
        #expect(suspended.quotas.isEmpty)
        #expect(suspended.days.totalUsage.tokens.total == 20)
        let resumed = try await index.refresh()
        #expect(resumed.days == suspended.days)
        #expect(resumed.quotas.map(\.id) == ["codex", "claude"])
        #expect(resumed.quotas.first?.observed == Timestamp.parse("2026-12-01T12:20:00Z"))
        #expect(try await index.refresh().quotas == resumed.quotas)
    }
}

extension ConnectionTests {
    @Test func confirmedLogoutAndIdentityConflictSuppressResidentReadingsAcrossRestart() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Accounts(bundleID: suite, defaults: defaults)
        var first = try quota()
        first.codexOrigin = .appServer
        first.accountFingerprint = "first"
        await store.read("codex") { first }
        store.display["codex"].alias = "First account"
        store.display["codex"].hiddenPeriods = ["codex:10080"]
        let later = try quota(observed: now.addingTimeInterval(1))
        let conflict = store.display.rows(local: [later], active: store.latest, saved: [], now: now).first
        #expect(conflict?.statusQuota(at: now) == nil)
        #expect(conflict?.alias == nil)
        #expect(conflict?.needsVerification == true)
        #expect(conflict?.options.hiddenPeriods.isEmpty == true)
        #expect(store.display["codex"].hiddenPeriods == ["codex:10080"])
        let reloaded = Accounts(bundleID: suite, defaults: defaults)
        let unsigned = reloaded.display.rows(local: [later], active: [:], saved: [], now: now).first
        #expect(unsigned?.needsVerification == true && unsigned?.conflict == false)
        await reloaded.read("codex") { first }
        let matched = reloaded.display.rows(local: [], active: reloaded.latest, saved: [], now: now).first
        #expect(matched?.needsVerification == false && matched?.alias == "First account")
        #expect(matched?.options.hiddenPeriods == ["codex:10080"])
        await store.read("codex") { throw CodexAccount.Failure.signedOut }
        #expect(store.latest["codex"] == first)
        let old = store.display.rows(local: [], active: store.latest, saved: [], now: now).first
        #expect(old?.conflict == true)
        #expect(old?.statusQuota(at: now) == nil)
        let second = Accounts(bundleID: suite, defaults: defaults)
        let local = second.display.rows(local: [later], active: [:], saved: [], now: now).first
        #expect(local?.alias == nil)
        #expect(local?.statusQuota(at: now) == nil)
        var changed = first
        changed.accountFingerprint = "second"
        await second.read("codex") { changed }
        #expect(second.display["codex"].alias == nil && second.display["codex"].hiddenPeriods.isEmpty)
        let current = second.display.rows(local: [], active: second.latest, saved: [], now: now).first
        #expect(current?.needsVerification == false)
        #expect(current?.statusQuota(at: now)?.codexWeek(at: now)?.remaining == 68)
    }

    @Test func incompatibleUnitsAndInvalidResetsAreNotInvented() throws {
        let api = APIAccount(provider: .compatible, name: "Test", customURL: "https://example.invalid/balance")
        let usd = try api.parse(Data(#"{"currency":"USD","balance":12.34}"#.utf8), observed: now)
        #expect(usd.balances.first?.currency == "USD")
        #expect(throws: QuotaError.self) { try api.parse(Data(#"{"balance":15}"#.utf8), observed: now) }
        #expect(throws: QuotaError.self) {
            try api.parse(Data(#"{"currency":"123","balance":15}"#.utf8), observed: now)
        }
        #expect(throws: QuotaError.self) {
            try api.parse(Data(#"{"currency":"USD","balance":true}"#.utf8), observed: now)
        }
        for invalid: Any in [true, "20"] {
            let snapshot = SnapshotReader.parse(
                ["five_hour": ["used_percentage": invalid]], id: "hud", title: "Claude", source: "HUD",
                fallbackDate: now)
            #expect(snapshot == nil)
        }
        let malformed = CodexLimits(primary: .init(window_minutes: 10080, used_percent: 12, resets_at: -1))
        #expect(malformed.quota(at: now) == nil)
        for document in [
            #"{"quota":{"weekly":{"remaining_fraction":true}}}"#,
            #"{"quota":{"weekly":{"remaining_fraction":0.75,"reset_in_seconds":1e100}}}"#,
        ] {
            let data = try #require(JSONSerialization.jsonObject(with: Data(document.utf8)) as? LogObject)
            #expect(throws: QuotaError.self) { try Antigravity.parse(data, observed: now, source: "test") }
        }
    }

    @Test func hudRejectsCredentialsAndAliasesToThemEvenWithValidUsageFields() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        let hud = home.appending(path: ".claude/plugins/claude-hud")
        try fm.createDirectory(at: hud, withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appending(path: ".codex"), withIntermediateDirectories: true)
        let target = home.appending(path: ".codex/auth.json")
        try Data(#"{"five_hour":{"used_percentage":4}}"#.utf8).write(to: target)
        try fm.createSymbolicLink(at: home.appending(path: "other.json"), withDestinationURL: target)
        try Data(
            #"{"display":{"externalUsagePath":"~/.codex/auth.json","externalUsageWritePath":"~/other.json"}}"#.utf8
        )
        .write(to: hud.appending(path: "config.json"))
        #expect(SnapshotReader.local(home: home, folder: home).isEmpty)
    }
}

// Simulate denied and retried keychain operations without prompting for real credentials.
private actor LockedAccounts: APIAccountClient {
    var locked = true
    private(set) var backgroundQueries: [Bool] = []
    private var delay = false
    private(set) var cancellations = 0
    func delayResponses(_ value: Bool) { delay = value }
    var queries: Int { backgroundQueries.count }

    func lock(_ value: Bool) { locked = value }

    func save(_ key: String, for account: APIAccount) throws {
        if locked { throw QuotaError.keychain }
    }

    func update(_ old: APIAccount, to account: APIAccount, key: String) throws {
        if locked { throw QuotaError.keychain }
    }

    func remove(_ account: APIAccount) throws {
        if locked { throw QuotaError.keychain }
    }

    func copyKey(for account: APIAccount, from oldBundleID: String) throws {
        #expect(oldBundleID == LegacyMigration.legacyID)
        if locked { throw QuotaError.keychain }
    }

    func matches(_ secret: String, account: APIAccount) -> Bool { secret == "same-test-key" }
    func query(_ account: APIAccount, background: Bool) async throws -> Quota {
        backgroundQueries.append(background)
        if locked { throw QuotaError.keychain }
        if delay {
            do { try await Task.sleep(for: .seconds(3)) } catch { cancellations += 1 }
            // Simulate a response already in transit when cancellation arrived.
        }
        return try account.parse(Data(#"{"currency":"USD","balance":12.34}"#.utf8), observed: .now)
    }
}

extension ConnectionTests {
    @Test func deniedCredentialChangesLeaveTheSavedAccountAndBalanceRetryable() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LockedAccounts()
        let entry = APIAccount(
            provider: .compatible, name: "Imported", customURL: "https://example.invalid/balance", needsLegacyKey: true)
        defaults.set(try JSONEncoder().encode([entry]), forKey: "accounts.v1")
        let store = Accounts(client: client, defaults: defaults)
        func row() throws -> Connection {
            try #require(store.display.rows(local: [], active: store.latest, saved: store.saved, now: .now).first)
        }

        await store.migrateKey(entry)
        #expect(store.errors[entry.id] != nil && store.loading.isEmpty)
        #expect(try APIAccount.saved(in: defaults) == [entry])
        await store.query(try row(), mode: .once)
        #expect(await client.queries == 0)

        await client.lock(false)
        await store.migrateKey(entry)
        let active = try #require(store.saved.first)
        #expect(active.needsLegacyKey == nil && store.errors.isEmpty)
        await store.query(try row(), mode: .once)
        #expect(await client.queries == 1)
        let reading = try #require(store.latest[entry.id])
        #expect(reading.balances.first?.total == 12.34)

        await client.lock(true)
        var renamed = active
        renamed.name = "Changed"
        await #expect(throws: QuotaError.self) { try await store.save(renamed, key: "fixture", replacing: active) }
        let added = APIAccount(provider: .bigModel, name: "Another")
        await #expect(throws: QuotaError.self) { try await store.save(added, key: "fixture") }
        let connection = try row()
        #expect(await !store.remove(connection))
        #expect(store.errors[entry.id] != nil)
        #expect(store.latest[entry.id] == reading)
        #expect(store.saved == [active] && store.loading.isEmpty)
        #expect(try APIAccount.saved(in: defaults) == [active])
        await client.lock(false)
        #expect(await store.remove(connection))
        #expect(store.saved.isEmpty && store.latest.isEmpty && store.errors.isEmpty)
        #expect(try APIAccount.saved(in: defaults).isEmpty)
    }

    @Test func damagedConnectionPreferencesCannotResumePausedCollection() throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(try Connections.saved(in: defaults) == Connections())
        for damaged in ["not data" as Any, Data("[".utf8)] {
            defaults.set(damaged, forKey: Connections.defaultsKey)
            #expect(throws: (any Error).self) { try Connections.saved(in: defaults) }
            let store = Accounts(bundleID: suite, defaults: defaults)
            #expect(store.loadFailed && store.excludedIDs == ["codex", "agy", "claude", "hud"])
        }
    }

    @Test func accountIdentifiersCannotCollideWithLocalServices() throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bad = APIAccount(id: "codex", provider: .deepSeek, name: "Invalid")
        let bytes = try JSONEncoder().encode([bad])
        defaults.set(bytes, forKey: "accounts.v1")
        let store = Accounts(bundleID: suite, defaults: defaults)
        #expect(store.loadFailed && store.saved.isEmpty)
        #expect(defaults.data(forKey: "accounts.v1") == bytes)
    }
}

extension ConnectionTests {
    @Test func oneTimeQueryDoesNotAuthorizeRefreshAcrossRestart() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LockedAccounts()
        await client.lock(false)
        let store = Accounts(client: client, defaults: defaults)
        let wallet = APIAccount(provider: .deepSeek, name: "Example")
        try await store.save(wallet, key: "fixture")
        let row = Connection(id: wallet.id, api: wallet, options: .init())
        await store.query(row, mode: .once)
        #expect(store.latest[wallet.id] != nil && store.display[wallet.id].queryApproved != true)
        let reopened = Accounts(client: client, defaults: defaults)
        let rows = reopened.display.rows(local: [], active: reopened.latest, saved: reopened.saved, now: .now)
        let restored = try #require(rows.first)
        #expect(restored.quota == nil && !restored.canRefresh)
        #expect(reopened.nextQuery(restored, minutes: 3) == nil)
        await reopened.query(restored, mode: .refresh)
        await reopened.query(restored, mode: .scheduled)
        #expect(await client.queries == 1)
    }

    @Test func onlyScheduledQueriesRunInBackgroundAndRevocationInvalidatesOldRows() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LockedAccounts()
        await client.lock(false)
        let store = Accounts(client: client, defaults: defaults)
        let wallet = APIAccount(provider: .deepSeek, name: "Example")
        try await store.save(wallet, key: "fixture")
        let row = Connection(id: wallet.id, api: wallet, options: .init())
        await store.query(row, mode: .once)
        store.display[wallet.id].queryApproved = true
        let approved = Connection(id: wallet.id, api: wallet, options: store.display[wallet.id])
        await store.query(approved, mode: .refresh)
        await store.query(approved, mode: .scheduled)
        #expect(await client.backgroundQueries == [false, false, true])
        store.display.setEnabled(false, for: wallet.id)
        for mode in [Accounts.Query.once, .refresh, .scheduled] {
            await store.query(approved, mode: mode)
        }
        #expect(await client.queries == 3)
        store.display.setEnabled(true, for: wallet.id)
        store.display[wallet.id].queryApproved = false
        await store.query(approved, mode: .refresh)
        await store.query(approved, mode: .scheduled)
        #expect(await client.queries == 3)
    }

    @Test func pauseDiscardsQuotaResponsesAlreadyInFlight() async throws {
        let store = Accounts(bundleID: "test", defaults: nil)
        let reading = try quota()
        await store.read("codex") {
            store.display.setEnabled(false, for: "codex")
            return reading
        }
        #expect(store.latest.isEmpty && store.errors.isEmpty && store.loading.isEmpty)
        #expect(store.excludedIDs == ["codex"])
        store.display.setEnabled(true, for: "codex")
        #expect(store.display["codex"].queryApproved == nil)
    }

    @Test func hiddenLegacyServiceStaysOffUntilExplicitlyEnabled() throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = """
            {"pinned":"codex","options":{"codex":{"connected":false,"removed":false,"paused":false,
            "visible":false,"queryApproved":true,"hiddenPeriods":["short"],"order":[],"style":"ring"}}}
            """
        defaults.set(Data(old.utf8), forKey: Connections.defaultsKey)
        let store = Accounts(bundleID: suite, defaults: defaults)
        let local = try quota()
        let row = try #require(store.display.rows(local: [], active: [:], saved: [], now: now).first)
        #expect(row.paused && !row.canRefresh && store.excludedIDs == ["codex"])
        #expect(store.nextQuery(row, minutes: 3) == nil)
        store.display.setEnabled(true, for: "codex")
        let resumed = try #require(store.display.rows(local: [local], active: [:], saved: [], now: now).first)
        #expect(resumed.canRefresh && resumed.options.style == .ring && resumed.options.hiddenPeriods == ["short"])
        store.display.quotaStyle = .number
        let saved = try Connections.saved(in: defaults)
        #expect(saved.rows(local: [local], active: [:], saved: [], now: now).first?.options.style == .number)
        store.display.setEnabled(false, for: "codex")
        #expect(try Connections.saved(in: defaults).excludedIDs == ["codex"])
        #expect(store.nextQuery(resumed, minutes: 3) == nil)
        let disabled = try #require(store.display.rows(local: [local], active: [:], saved: [], now: now).first)
        #expect(disabled.statusQuota(at: now) == nil && !disabled.visibleInPopover(at: now))
    }

    @Test func existingConnectionsNeedConsentBeforeScheduledQueries() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LockedAccounts()
        await client.lock(false)
        let store = Accounts(client: client, defaults: defaults)
        let wallet = APIAccount(provider: .compatible, name: "Example", customURL: "https://example.invalid/balance")
        try await store.save(wallet, key: "same-test-key")
        store.display.connect("agy")
        store.display.connect("codex")
        func rows() -> [Connection] {
            store.display.rows(local: [], active: store.latest, saved: store.saved, now: .now)
        }
        #expect(rows().count == 3)
        for old in rows() {
            #expect(store.nextQuery(old, minutes: 15) == nil)
            #expect(!old.canRefresh)
        }
        let duplicate = APIAccount(provider: .compatible, name: "Another", customURL: wallet.customURL)
        await #expect(throws: QuotaError.self) { try await store.save(duplicate, key: "same-test-key") }
        #expect(store.saved == [wallet])
        let entry = try #require(rows().first { $0.id == wallet.id })
        await store.query(entry, mode: .scheduled)
        #expect(await client.queries == 0)
        store.display[wallet.id].queryApproved = true
        let approved = try #require(rows().first { $0.id == wallet.id })
        #expect(store.nextQuery(approved, minutes: 0) == nil)
        #expect(store.nextQuery(approved, minutes: 15) == .distantPast)
        await store.query(approved, mode: .scheduled)
        #expect(await client.queries == 1)
        let refreshed = try #require(rows().first { $0.id == wallet.id })
        #expect(try #require(store.nextQuery(refreshed, minutes: 15)).timeIntervalSinceNow > 895)
        let restored = Accounts(client: client, defaults: defaults)
        #expect(restored.display[wallet.id].queryApproved == true)
        store.display[wallet.id].paused = true
        await store.query(refreshed, mode: .scheduled)
        store.display[wallet.id].paused = false
        try await store.save(wallet, key: "new-test-key", replacing: wallet)
        #expect(store.display[wallet.id].queryApproved == nil)
        await store.query(refreshed, mode: .scheduled)
        #expect(await client.queries == 1)
        #expect(await store.remove(refreshed))
        #expect(store.display[wallet.id].queryApproved == nil)
    }

    @Test func periodSelectionSurvivesAColdStartWithoutQuotaData() throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let windows = try [quota().windows[0], quota(duration: 300).windows[0]]
        let store = Accounts(bundleID: suite, defaults: defaults)
        store.display["codex"] = AccountOptions(owner: "owner", queryApproved: true, connected: true)
        func reopened() throws -> Connection {
            let preferences = try Connections.saved(in: defaults)
            return try #require(preferences.rows(local: [], active: [:], saved: [], now: now).first)
        }
        store.display["codex"].showPeriod(windows[0].id, visible: false, windows: windows)
        #expect(try reopened().wantsPopoverQuota)
        store.display["codex"].showPeriod(windows[1].id, visible: false, windows: windows)
        let hidden = try reopened()
        #expect(!hidden.wantsPopoverQuota && !hidden.feedsMenu(accountID: "other"))
        #expect(hidden.feedsMenu(accountID: "codex"))
        #expect(hidden.options.hiddenPeriods.isEmpty && hidden.needsVerification)
        store.display["codex"].showPeriod(windows[0].id, visible: true, windows: windows)
        #expect(try reopened().wantsPopoverQuota)
    }

    @Test func explicitMenuChoiceWaitsForItsOwnReading() throws {
        let reset = now.addingTimeInterval(60)
        let short = try quota(duration: 300, reset: reset).windows[0]
        let weekly = try quota()
        var row = Connection(id: "codex", quota: weekly, options: .init(menuPeriods: [short.id]))
        #expect(row.menuWindows(at: now).isEmpty)
        row.quota?.windows.append(short)
        #expect(row.menuWindows(at: now) == [short])
        #expect(row.menuWindows(at: reset).isEmpty)
        #expect(row.options.menuPeriods == [short.id])
        row.options.menuPeriods = nil
        #expect(row.menuWindows(at: reset) == weekly.windows)
    }

    @Test func claudeOverallWeekPrecedesSpecializedPools() throws {
        let names = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet", "seven_day_oauth_apps"]
        let limits = Dictionary(uniqueKeysWithValues: names.map { ($0, ["used_percentage": 12]) })
        let snapshot = try #require(
            SnapshotReader.parse(
                limits, id: "claude", title: "Claude", source: "test", fallbackDate: now))
        let row = Connection(id: "claude", quota: snapshot, options: .init())
        #expect(row.windows(at: now).count == 5)
        #expect(row.menuWindows(at: now).map(\.name) == ["5 小时", "每周"])
    }

    @Test func menuPeriodsEnforceBoundsAndShortLabelsAndResetOnIdentityChange() async throws {
        let buckets = ["3p-weekly", "gemini-weekly", "3p-5h", "gemini-5h"]
        let local = Dictionary(uniqueKeysWithValues: buckets.map { ($0, ["remaining_fraction": 0.5]) })
        var quota = try Antigravity.parse(["quota": local], observed: now, source: "test")
        quota.accountFingerprint = "acct-1"
        var row = Connection(id: "agy", quota: quota, options: .init(connected: true))
        let all = row.windows(at: now)
        #expect(all.count == 4)
        #expect(row.menuWindows(at: now).map(\.name) == ["Gemini · 5 小时", "Gemini · 每周"])
        row.options.hiddenPeriods = Set(all.prefix(2).map(\.id))
        #expect(row.menuWindows(at: now).map(\.name) == ["Claude / GPT · 5 小时", "Claude / GPT · 每周"])

        let g5 = all[0].id, gW = all[1].id, c5 = all[2].id, cW = all[3].id
        row.options.setMenuPeriod(g5, selected: true, windows: all)
        #expect(row.menuWindows(at: now).map(\.id) == [c5, cW])
        row.options.setMenuPeriod(cW, selected: false, windows: all)
        #expect(row.menuWindows(at: now).map(\.id) == [c5])
        row.options.setMenuPeriod(c5, selected: false, windows: all)
        #expect(row.menuWindows(at: now).map(\.id) == [c5])
        row.options.setMenuPeriod(g5, selected: true, windows: all)
        #expect(row.menuWindows(at: now).map(\.id) == [g5, c5])
        row.options.setMenuPeriod(gW, selected: true, windows: all)
        #expect(row.menuWindows(at: now).map(\.id) == [g5, c5])

        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            #expect(Connection.shortMenuLabel("Gemini · 5 小时") == "Gemini 5h")
            #expect(Connection.shortMenuLabel("Gemini · 每周") == "Gemini 周")
            #expect(Connection.shortMenuLabel("Claude / GPT · 5 小时") == "Claude 5h")
            #expect(Connection.shortMenuLabel("Claude / GPT · 每周") == "Claude 周")
            #expect(Connection.shortMenuLabel("MCP · 每月") == "MCP 月")
            #expect(Connection.shortMenuLabel("消费上限") == "上限")
            #expect(Connection.shortMenuLabel("当前周期") == "周期")
            #expect(Connection.shortMenuLabel("MCP · 当前周期") == "MCP 周期")
            #expect(Connection.shortMenuLabel("5 小时") == "5h")
            #expect(Connection.shortMenuLabel("每周") == "周")
            #expect(Connection.shortMenuLabel("每月") == "月")
            #expect(Connection.shortMenuLabel("3 小时") == "3h")
            #expect(Connection.shortMenuLabel("7 天") == "7d")
        }
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            #expect(Connection.shortMenuLabel("Gemini · 5 小时") == "Gemini 5h")
            #expect(Connection.shortMenuLabel("Gemini · 每周") == "Gemini Wk")
            #expect(Connection.shortMenuLabel("Claude / GPT · 5 小时") == "Claude 5h")
            #expect(Connection.shortMenuLabel("Claude / GPT · 每周") == "Claude Wk")
            #expect(Connection.shortMenuLabel("MCP · 每月") == "MCP Mo")
            #expect(Connection.shortMenuLabel("消费上限") == "Cap")
            #expect(Connection.shortMenuLabel("当前周期") == "Now")
            #expect(Connection.shortMenuLabel("MCP · 当前周期") == "MCP Now")
            #expect(Connection.shortMenuLabel("5 小时") == "5h")
            #expect(Connection.shortMenuLabel("每周") == "Wk")
            #expect(Connection.shortMenuLabel("每月") == "Mo")
            #expect(Connection.shortMenuLabel("Opus 每周") == "Opus Wk")
            #expect(Connection.shortMenuLabel("Sonnet 每周") == "Sonnet Wk")
            #expect(Connection.shortMenuLabel("OAuth 应用每周") == "OAuth Wk")
            #expect(Connection.shortMenuLabel("3 小时") == "3h")
            #expect(Connection.shortMenuLabel("7 天") == "7d")
        }

        let accounts = Accounts(bundleID: "test", defaults: nil)
        await accounts.read("agy") { quota }
        accounts.display["agy"].menuPeriods = [g5, c5]
        var next = quota
        next.accountFingerprint = "acct-2"
        await accounts.read("agy") { next }
        #expect(accounts.display["agy"].menuPeriods == nil)
    }

    @Test func automaticQuotaQueriesFollowOnlyTheConfiguredSurfaces() throws {
        let store = Accounts(bundleID: "test", defaults: nil)
        let enabled = AccountOptions(queryApproved: true, connected: true)
        let observation = try quota()
        var codex = Connection(id: "codex", quota: observation, options: enabled)
        var agy = Connection(id: "agy", options: enabled)
        let wallet = APIAccount(provider: .deepSeek, name: "Demo")
        let api = Connection(id: wallet.id, api: wallet, options: enabled)
        func deadline(
            _ row: Connection, menuAccountID: String? = nil, panel: Date? = nil, limits: Date? = nil, minutes: Int = 3
        ) -> Date? {
            store.deadline(
                row, minutes: minutes, menuAccountID: menuAccountID, panelOpened: panel, limitsOpened: limits)
        }
        #expect(deadline(codex) == nil)
        #expect(deadline(agy) == nil)
        #expect(deadline(api) == nil)
        #expect(deadline(codex, menuAccountID: "codex") == now.addingTimeInterval(180))
        #expect(deadline(agy, menuAccountID: "codex") == nil)
        #expect(deadline(api, menuAccountID: "codex") == nil)
        #expect(deadline(agy, menuAccountID: "agy") == .distantPast)
        #expect(deadline(codex, menuAccountID: "agy") == nil)
        #expect(deadline(api, menuAccountID: wallet.id) == .distantPast)
        #expect(deadline(codex, menuAccountID: wallet.id) == nil)
        #expect(deadline(api, panel: now) == .distantPast)
        #expect(deadline(codex, panel: now.addingTimeInterval(59)) == nil)
        let later = now.addingTimeInterval(60)
        #expect(deadline(codex, panel: later) == later)
        #expect(deadline(codex, limits: later) == later)
        #expect(deadline(codex, menuAccountID: "codex", panel: later, limits: later, minutes: 0) == nil)
        codex.options.hiddenPeriods = Set(observation.windows.map(\.id))
        #expect(deadline(codex, panel: later) == nil)
        #expect(deadline(codex, menuAccountID: "codex") == now.addingTimeInterval(180))
        #expect(deadline(codex, limits: later) == later)
        codex.options.paused = true
        #expect(deadline(codex, menuAccountID: "codex", panel: later, limits: later) == nil)
        agy.options.queryApproved = nil
        #expect(deadline(agy, menuAccountID: "agy", panel: later, limits: later) == nil)
    }

    @Test func openingUsesCacheAndDoesNotRepeatOrBypassBackoff() async throws {
        let store = Accounts(bundleID: "test", defaults: nil)
        let opening = Date.now
        let old = try quota(observed: opening.addingTimeInterval(-600), reset: opening.addingTimeInterval(-10))
        let row = Connection(id: "codex", quota: old, options: AccountOptions(queryApproved: true))
        func due(_ opened: Date) -> Date? {
            store.deadline(row, minutes: 3, menuAccountID: nil, panelOpened: opened, limitsOpened: nil)
        }
        #expect(!row.visibleInPopover(at: opening))
        #expect(due(opening) != nil)
        await store.read("codex") { old }
        #expect(due(opening) == nil)
        #expect(due(opening.addingTimeInterval(55)) == nil)
        #expect(due(opening.addingTimeInterval(61)) != nil)
        let retry = opening.addingTimeInterval(900)
        await store.read("codex") { throw QuotaError.throttled(until: retry) }
        #expect(due(opening.addingTimeInterval(120)) == nil)
        #expect(due(retry) == retry)
        #expect(due(opening) == nil)
    }

    @Test func manualRefreshJoinsAScheduledQueryQueuedOnTheSameTurn() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LockedAccounts()
        await client.lock(false)
        let store = Accounts(client: client, defaults: defaults)
        let wallet = APIAccount(provider: .deepSeek, name: "Demo")
        try await store.save(wallet, key: "fixture")
        store.display[wallet.id].queryApproved = true
        let row = Connection(id: wallet.id, api: wallet, options: store.display[wallet.id])
        await client.delayResponses(true)
        // Do not yield before refresh. Neither caller has registered a request yet.
        let scheduled = Task { await store.query(row, mode: .scheduled) }
        let manual = await store.refresh([row])
        #expect(manual)
        #expect(await scheduled.value)
        #expect(await client.queries == 1)
        #expect(store.latest[row.id] != nil)
    }

    @Test func suspensionCancelsInFlightAndBlocksAllQueryModes() async throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LockedAccounts()
        await client.lock(false)
        await client.delayResponses(true)
        let store = Accounts(client: client, defaults: defaults)
        let wallet = APIAccount(provider: .deepSeek, name: "Demo")
        try await store.save(wallet, key: "fixture")
        store.display[wallet.id].queryApproved = true
        let row = Connection(id: wallet.id, api: wallet, options: store.display[wallet.id])
        let query = Task { await store.query(row, mode: .scheduled) }
        let timeout = ContinuousClock.now + .seconds(1)
        while await client.queries == 0 && ContinuousClock.now < timeout {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await client.queries == 1)
        let manual = Task { await store.refresh([row]) }
        await Task.yield()
        store.setSuspended(true)
        #expect(await !query.value)
        #expect(await !manual.value)
        #expect(await client.cancellations == 1)
        #expect(store.latest.isEmpty && store.errors.isEmpty && store.loading.isEmpty)
        #expect(store.nextQuery(row, minutes: 3) == nil)
        for mode in [Accounts.Query.once, .refresh, .scheduled] { await store.query(row, mode: mode) }
        #expect(await client.queries == 1)
        store.setSuspended(false)
        #expect(store.deadline(row, minutes: 3, menuAccountID: nil, panelOpened: nil, limitsOpened: nil) == nil)
        #expect(store.nextQuery(row, minutes: 3) == .distantPast)
        await client.delayResponses(false)
        #expect(await store.refresh([row]))
        #expect(await client.queries == 2)
        #expect(store.latest[wallet.id] != nil)
        await client.lock(true)
        #expect(await !store.refresh([row]))
        #expect(store.errors[wallet.id] != nil && store.latest[wallet.id] != nil)
    }

    @Test func refreshRespectsResetManualModeBackoffAndAccessFailures() async throws {
        let store = Accounts(bundleID: "preview", defaults: nil)
        var options = AccountOptions(queryApproved: true, connected: true)
        let reset = now.addingTimeInterval(100)
        let reading = try quota(reset: reset)
        var row = Connection(id: "codex", quota: reading, options: options)
        #expect(store.nextQuery(row, minutes: 1) == now.addingTimeInterval(60))
        #expect(store.nextQuery(row, minutes: 3) == reset.addingTimeInterval(5))
        row.quota = try quota()
        for minutes in [1, 3, 5, 10, 15, 30, 60] {
            #expect(store.nextQuery(row, minutes: minutes) == now.addingTimeInterval(Double(minutes * 60)))
        }
        #expect(store.nextQuery(row, minutes: 0) == nil)
        options.paused = true
        #expect(store.nextQuery(Connection(id: "agy", options: options), minutes: 15) == nil)
        options.paused = false
        #expect(store.nextQuery(Connection(id: "claude", options: options), minutes: 15) == nil)
        await store.read(row.id) {
            #expect(store.nextQuery(row, minutes: 15) == nil)
            return reading
        }
        await store.read(row.id) { throw QuotaError.network }
        let retry = try #require(store.nextQuery(row, minutes: 15))
        #expect(retry.timeIntervalSinceNow > 55)
        await store.read(row.id) { throw QuotaError.network }
        #expect(try #require(store.nextQuery(row, minutes: 15)) > retry.addingTimeInterval(55))
        let until = Date.now.addingTimeInterval(1200)
        await store.read(row.id) { throw QuotaError.throttled(until: until) }
        #expect(store.nextQuery(row, minutes: 15) == until)
        #expect(store.latest[row.id] == reading)
        await store.read(row.id) { throw QuotaError.unauthorized }
        #expect(store.nextQuery(row, minutes: 15) == .distantFuture)
        await store.read(row.id) { return reading }
        #expect(store.nextQuery(row, minutes: 15) != .distantFuture)
        #expect(store.errors.isEmpty)
    }

    @Test func providerHintsAreGroupedAcrossClientsAndDoNotAuthorizeEndpoints() throws {
        var discovery = ServiceDiscovery()
        let agents: [(Agent, String)] = [
            (.pi, "deepseek/deepseek-v4-pro"), (.opencode, "deepseek-flash"), (.pi, "deepseek-flash"),
            (.opencode, "zai/glm-5.4"),
        ]
        discovery.include(agents.map { DailyUsage(day: now, agent: $0.0, model: $0.1, usage: Usage()) })
        #expect(discovery.agents == [.deepSeek: [.pi, .opencode], .bigModel: [.opencode]])
        #expect(Provider.compatible.environmentNames.isEmpty)
        #expect(Provider.deepSeek.environmentNames == ["DEEPSEEK_API_KEY"])
        #expect(Set(Provider.deepSeek.environmentNames).isDisjoint(with: Provider.glmPlan.environmentNames))
        #expect(!LocalService.claude.canQuery && !LocalService.hud.canQuery)
    }
}
