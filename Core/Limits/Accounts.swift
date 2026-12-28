import Foundation
import Observation

@MainActor @Observable
final class Accounts {
    @ObservationIgnored private var requests: [String: Task<Bool, Never>] = [:]
    private(set) var suspended = false

    func setSuspended(_ value: Bool) {
        suspended = value
        if value { for task in requests.values { task.cancel() } }
    }

    private let defaults: UserDefaults?
    private let client: any APIAccountClient
    private var agyNextCheck = Date.distantPast
    private var completed: [String: Date] = [:]
    private var retries: [String: (count: Int, date: Date)] = [:]
    private(set) var saved: [APIAccount] = []
    private(set) var loadFailed = false
    private(set) var latest: [String: Quota] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var loading: Set<String> = []
    var display = Connections() {
        didSet {
            if !loadFailed, display != oldValue, let encoded = try? JSONEncoder().encode(display) {
                defaults?.set(encoded, forKey: Connections.defaultsKey)
                for (id, task) in requests
                where display[id].disabled
                    || (oldValue[id].queryApproved == true && display[id].queryApproved != true)
                {
                    task.cancel()
                }
            }
        }
    }

    convenience init(bundleID: String, defaults: UserDefaults?) {
        self.init(client: QuotaClient(bundleID: bundleID), defaults: defaults)
    }

    init(client: any APIAccountClient, defaults: UserDefaults?) {
        self.defaults = defaults
        self.client = client
        guard let defaults else { return }
        do {
            display = try Connections.saved(in: defaults)
            saved = try APIAccount.saved(in: defaults)
        } catch {
            loadFailed = true
        }
    }

    var excludedIDs: Set<String> {
        loadFailed ? Set(LocalService.allCases.map(\.id)) : display.excludedIDs
    }

    func save(_ account: APIAccount, key: String, replacing previous: APIAccount? = nil) async throws {
        guard !loadFailed, UUID(uuidString: account.id) != nil, account.url != nil, loading.insert(account.id).inserted
        else {
            throw QuotaError.configuration
        }
        defer { loading.remove(account.id) }
        if defaults != nil && !key.isEmpty {
            for other in saved where other.id != account.id && other.url == account.url && other.needsLegacyKey != true
            {
                if try await client.matches(key, account: other) { throw QuotaError.duplicate }
            }
        }
        if let previous {
            guard previous.id == account.id, saved.contains(previous) else { throw QuotaError.configuration }
            let changed = previous.provider != account.provider || previous.url != account.url
            guard !changed || !key.isEmpty else { throw QuotaError.configuration }
            if defaults != nil { try await client.update(previous, to: account, key: key) }
            if changed || !key.isEmpty {
                latest[account.id] = nil
                retries[account.id] = nil
                completed[account.id] = nil
                display[account.id].queryApproved = nil
                if changed {
                    let previousDisplay = display[account.id]
                    display[account.id] = AccountOptions(
                        paused: previousDisplay.paused, visible: previousDisplay.visible)
                }
            }
            let bothDefault =
                account.provider == previous.provider
                && previous.provider.isDefaultName(previous.name)
                && account.provider.isDefaultName(account.name)
            if account.name != previous.name && !bothDefault { display[account.id].alias = nil }
            if let index = saved.firstIndex(of: previous) { saved[index] = account }
        } else {
            guard !saved.contains(where: { $0.id == account.id }) else { throw QuotaError.configuration }
            if defaults != nil { try await client.save(key, for: account) }
            saved.append(account)
        }
        try persist()
        errors[account.id] = nil
    }

    private func persist() throws {
        defaults?.set(try JSONEncoder().encode(saved), forKey: "accounts.v1")
    }

    func migrateKey(_ account: APIAccount) async {
        guard !loadFailed, account.needsLegacyKey == true,
            saved.contains(account), loading.insert(account.id).inserted
        else { return }
        defer { loading.remove(account.id) }
        do {
            try await client.copyKey(for: account, from: LegacyMigration.legacyID)
            if let index = saved.firstIndex(of: account) { saved[index].needsLegacyKey = nil }
            try persist()
            errors[account.id] = nil
        } catch {
            errors[account.id] = L10n.text("未能复制密钥，旧版密钥已保留。请解锁钥匙串后重试。")
        }
    }

    func remove(_ connection: Connection) async -> Bool {
        let id = connection.id
        guard !loadFailed, loading.insert(id).inserted else { return false }
        defer { loading.remove(id) }
        do {
            if let account = connection.api {
                guard saved.contains(account) else { return false }
                if defaults != nil { try await client.remove(account) }
                saved.removeAll { $0.id == id }
                try persist()
            }
            latest[id] = nil
            errors[id] = nil
            retries[id] = nil
            completed[id] = nil
            display.remove(id)
            return true
        } catch {
            errors[id] = L10n.text("密钥删除失败，账户已保留。请解锁钥匙串后重试。")
            return false
        }
    }

    // An opening is a one-shot deadline, never a second polling interval.
    func deadline(_ row: Connection, minutes: Int, menuAccountID: String?, panelOpened: Date?, limitsOpened: Date?)
        -> Date?
    {
        guard let due = nextQuery(row, minutes: minutes) else { return nil }
        let opened = [limitsOpened, row.wantsPopoverQuota ? panelOpened : nil].compactMap { $0 }.max()
        if let opened, let onOpen = nextQuery(row, minutes: 1), onOpen <= opened {
            return onOpen
        }
        return row.feedsMenu(accountID: menuAccountID) ? due : nil
    }

    // The server's observation time and reset date share one deadline with the global cadence.
    func nextQuery(_ row: Connection, minutes: Int) -> Date? {
        let id = row.id
        guard minutes > 0, !suspended, !loadFailed, row.canRefresh, !display[id].disabled, !loading.contains(id),
            requests[id] == nil
        else { return nil }
        if let retry = retries[id] { return retry.date }
        let floor = row.local == .agy ? agyNextCheck : Date.distantPast
        guard let quota = row.quota else { return floor }
        let reference = max(completed[id] ?? .distantPast, quota.observed)
        var due = reference.addingTimeInterval(Double(minutes) * 60)
        if let reset = quota.resetDates.filter({ $0 > reference }).min() {
            due = min(due, reset.addingTimeInterval(5))
        }
        return max(floor, due)
    }

    enum Query {
        case once, refresh, scheduled
    }

    // A manual refresh shares any in-flight request and succeeds only when
    // every requested reading was actually accepted.
    func refresh(_ connections: [Connection]) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            for row in connections {
                group.addTask { await self.query(row, mode: .refresh) }
            }
            var success = true
            for await accepted in group where !accepted { success = false }
            return success
        }
    }

    @discardableResult
    func query(_ connection: Connection, mode: Query) async -> Bool {
        let id = connection.id
        guard defaults != nil, !suspended, !Task.isCancelled, !loadFailed, !display[id].disabled,
            connection.canQuery, mode == .once || (connection.canRefresh && display[id].queryApproved == true)
        else { return false }
        if let api = connection.api, !saved.contains(api) { return false }
        // Check and register on the same main-actor turn. A waiter never owns
        // cancellation of the request it joined.
        if let pending = requests[id] {
            let accepted = await pending.value
            return accepted && !Task.isCancelled && !suspended && !display[id].disabled
        }
        guard !loading.contains(id) else { return false }
        let task = Task { @MainActor in
            guard !Task.isCancelled else { return false }
            if connection.local == .agy {
                guard self.agyNextCheck <= .now else {
                    self.errors[id] = L10n.text("刚刚查询过，请至少间隔一分钟。")
                    return false
                }
                self.agyNextCheck = Date.now.addingTimeInterval(60)
            }
            return await self.read(id) {
                if let api = connection.api {
                    return try await self.client.query(api, background: mode == .scheduled)
                }
                if connection.local == .codex { return try await CodexAccount.query() }
                return try await Antigravity.query()
            }
        }
        requests[id] = task
        defer { requests[id] = nil }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    @discardableResult
    func read(_ id: String, operation: () async throws -> Quota) async -> Bool {
        guard !suspended, !Task.isCancelled, !display[id].disabled, loading.insert(id).inserted else { return false }
        defer { loading.remove(id) }
        do {
            let value = try await operation()
            guard value.id == id, value.hasData else { throw QuotaError.schema }
            guard !Task.isCancelled, !suspended, !display[id].disabled else { return false }
            if let identity = value.accountFingerprint {
                var settings = display[id]
                if let old = settings.owner, identity != old {
                    settings.hiddenPeriods = []
                    settings.hasSelectedPeriod = nil
                    settings.order = []
                    settings.menuPeriods = nil
                    settings.alias = nil
                }
                settings.owner = identity
                settings.identityInvalidatedAt = nil
                display[id] = settings
            }
            errors[id] = nil
            latest[id] = value
            completed[id] = .now
            retries[id] = nil
            return true
        } catch {
            guard !Task.isCancelled, !suspended, !display[id].disabled else { return false }
            let count = min(6, (retries[id]?.count ?? 0) + 1)
            let delay = min(1800, 60 * (1 << (count - 1)))
            var retry = Date.now.addingTimeInterval(TimeInterval(delay))
            if case QuotaError.throttled(let until) = error { retry = max(retry, until) }
            if case QuotaError.unauthorized = error { retry = .distantFuture }
            if case QuotaError.keychain = error { retry = .distantFuture }
            retries[id] = (count, retry)
            if let failure = error as? CodexAccount.Failure, [.changed, .signedOut, .gateway].contains(failure) {
                display[id].identityInvalidatedAt = .now
            }
            // Never surface arbitrary process output, server bodies or credential diagnostics.
            errors[id] =
                (error as? CodexAccount.Failure)?.localizedDescription
                ?? (error as? QuotaError ?? .network).localizedDescription
            return false
        }
    }

    #if DEBUG
        func preview(_ account: APIAccount, value: Quota) {
            guard defaults == nil else { return }
            saved = [account]
            latest[account.id] = value
        }
    #endif
}
