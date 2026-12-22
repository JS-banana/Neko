import Foundation
import Security
import LocalAuthentication

private nonisolated final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

nonisolated protocol APIAccountClient: Actor {
    func save(_ key: String, for account: APIAccount) throws
    func update(_ old: APIAccount, to account: APIAccount, key: String) throws
    func remove(_ account: APIAccount) throws
    func copyKey(for account: APIAccount, from oldBundleID: String) throws
    func matches(_ secret: String, account: APIAccount) throws -> Bool
    func query(_ account: APIAccount, background: Bool) async throws -> Quota
}

actor QuotaClient: APIAccountClient {
    private let service: String
    private let session: URLSession
    private var blockedUntil: [String: Date] = [:]

    init(bundleID: String) {
        service = bundleID + ".api"
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 20
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    private func identifier(_ account: APIAccount, service source: String? = nil) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: source ?? service,
            kSecAttrAccount as String: account.keychainAccount,
        ]
    }

    func save(_ key: String, for account: APIAccount) throws {
        _ = try account.request(key: key)
        var item = identifier(account)
        item[kSecAttrLabel as String] = "Neko · \(account.name)"
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw QuotaError.keychain }
    }

    func update(_ old: APIAccount, to account: APIAccount, key: String) throws {
        guard old.id == account.id else { throw QuotaError.configuration }
        let changed = old.provider != account.provider || old.url != account.url
        if key.isEmpty {
            guard !changed else { throw QuotaError.configuration }
            return
        }
        _ = try account.request(key: key)
        // An interrupted endpoint change may have already saved the new
        // item. Upsert only on explicit replacement, never on legacy import.
        let values: [String: Any] = [
            kSecValueData as String: Data(key.utf8), kSecAttrLabel as String: "Neko · \(account.name)",
        ]
        let code = SecItemUpdate(identifier(account) as CFDictionary, values as CFDictionary)
        if code == errSecItemNotFound {
            try save(key, for: account)
        } else if code != errSecSuccess {
            throw QuotaError.keychain
        }
        if old.keychainAccount != account.keychainAccount {
            do {
                try remove(old)
            } catch {
                try? remove(account)
                throw error
            }
        }
        blockedUntil.removeValue(forKey: account.id)
    }

    func remove(_ account: APIAccount) throws {
        let code = SecItemDelete(identifier(account) as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw QuotaError.keychain }
        blockedUntil.removeValue(forKey: account.id)
    }

    // Copy only after the user accepts the migration. An existing destination
    // always wins, including a retry after a crash between the two stores.
    func copyKey(for account: APIAccount, from oldBundleID: String) throws {
        if oldBundleID == LegacyMigration.legacyID {
            guard service == LegacyMigration.releaseID + ".api",
                Bundle.main.bundleIdentifier == LegacyMigration.releaseID
            else { throw QuotaError.configuration }
        }
        if try key(for: account) != nil { return }
        guard let secret = try key(for: account, service: oldBundleID + ".api") else {
            throw QuotaError.keychain
        }
        try save(secret, for: account)
    }

    func matches(_ secret: String, account: APIAccount) throws -> Bool {
        try key(for: account, background: true) == secret
    }

    private func key(for account: APIAccount, service source: String? = nil, background: Bool = false) throws -> String?
    {
        var item = identifier(account, service: source)
        if background {
            let context = LAContext()
            context.interactionNotAllowed = true
            item[kSecUseAuthenticationContext as String] = context
        }
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
            let data = result as? Data, let key = String(data: data, encoding: .utf8)
        else { throw QuotaError.keychain }
        return key
    }

    func authorizedRequest(_ account: APIAccount, background: Bool = false) throws -> URLRequest {
        guard let key = try key(for: account, background: background) else { throw QuotaError.keychain }
        return try account.request(key: key)
    }

    func query(_ account: APIAccount, background: Bool) async throws -> Quota {
        if let date = blockedUntil[account.id], date > Date.now { throw QuotaError.throttled(until: date) }
        try Task.checkCancellation()
        let request = try authorizedRequest(account, background: background)
        try Task.checkCancellation()
        do {
            let (responseBytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw QuotaError.network }
            switch http.statusCode {
            case 200...299: break
            case 401, 403: throw QuotaError.unauthorized
            case 429:
                let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 300
                let until = Date.now.addingTimeInterval(retry.isFinite ? max(60, retry) : 300)
                blockedUntil[account.id] = until
                throw QuotaError.throttled(until: until)
            default: throw QuotaError.network
            }
            var body = Data()
            for try await byte in responseBytes {
                if body.count.isMultiple(of: 8192) { try Task.checkCancellation() }
                guard body.count < 512 * 1024 else { throw QuotaError.schema }
                body.append(byte)
            }
            return try account.parse(body, observed: .now)
        } catch let error as QuotaError {
            throw error
        } catch {
            throw QuotaError.network
        }
    }
}
