import Foundation
import Observation

@MainActor @Observable
final class Accounts {
    private let defaults: UserDefaults?
    private let client: any APIAccountClient
    private var agyNextCheck = Date.distantPast
    private(set) var saved: [APIAccount] = []
    private(set) var loadFailed = false
    private(set) var latest: [String: Quota] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var loading: Set<String> = []
    var display = Connections() {
        didSet {
            if !loadFailed, display != oldValue, let encoded = try? JSONEncoder().encode(display) {
                defaults?.set(encoded, forKey: Connections.defaultsKey)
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
        if let previous {
            guard previous.id == account.id, saved.contains(previous) else { throw QuotaError.configuration }
            let changed = previous.provider != account.provider || previous.url != account.url
            guard !changed || !key.isEmpty else { throw QuotaError.configuration }
            if defaults != nil { try await client.update(previous, to: account, key: key) }
            if changed || !key.isEmpty {
                latest[account.id] = nil
                if changed {
                    let previousDisplay = display[account.id]
                    display[account.id] = AccountOptions(
                        paused: previousDisplay.paused, visible: previousDisplay.visible)
                }
            }
            if account.name != previous.name { display[account.id].alias = nil }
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
            errors[account.id] = "未能复制密钥，旧版密钥已保留。请解锁钥匙串后重试。"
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
            display.remove(id)
            return true
        } catch {
            errors[id] = "密钥删除失败，账户已保留。请解锁钥匙串后重试。"
            return false
        }
    }

    func query(_ connection: Connection) async {
        guard defaults != nil, !loadFailed else { return }
        if let api = connection.api {
            guard saved.contains(api), api.needsLegacyKey != true else { return }
            await read(api.id) { try await self.client.query(api) }
        } else if connection.local == .codex {
            await read(connection.id) { try await CodexAccount.query() }
        } else if connection.local == .agy {
            guard agyNextCheck <= .now else {
                errors[connection.id] = "刚刚查询过，请至少间隔一分钟。"
                return
            }
            agyNextCheck = Date.now.addingTimeInterval(60)
            await read(connection.id) { try await Antigravity.query() }
        }
    }

    func read(_ id: String, operation: () async throws -> Quota) async {
        guard !display.excludedIDs.contains(id), loading.insert(id).inserted else { return }
        defer { loading.remove(id) }
        errors[id] = nil
        do {
            let value = try await operation()
            guard value.id == id, value.hasData else { throw QuotaError.schema }
            guard !display.excludedIDs.contains(id) else { return }
            if let identity = value.accountFingerprint {
                var settings = display[id]
                if let old = settings.owner, identity != old {
                    settings.hiddenPeriods = []
                    settings.order = []
                    settings.alias = nil
                }
                settings.owner = identity
                settings.identityInvalidatedAt = nil
                display[id] = settings
            }
            latest[id] = value
        } catch {
            if let failure = error as? CodexAccount.Failure, [.changed, .signedOut, .gateway].contains(failure) {
                display[id].identityInvalidatedAt = .now
            }
            // Never surface arbitrary process output, server bodies or credential diagnostics.
            errors[id] =
                (error as? CodexAccount.Failure)?.localizedDescription
                ?? (error as? QuotaError ?? .network).localizedDescription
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
