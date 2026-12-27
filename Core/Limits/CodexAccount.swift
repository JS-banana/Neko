import Darwin
import Foundation
import Security

nonisolated enum CodexAccount {
    enum Failure: LocalizedError, Sendable, Equatable {
        case missing, unsupported, gateway, signedOut, changed, unavailable, timeout, noQuota

        var errorDescription: String? {
            switch self {
            case .missing: L10n.text("未找到签名有效的官方 Codex，请安装或更新 Codex。")
            case .unsupported: L10n.text("当前 Codex 不支持安全查询，请更新后重试。")
            case .gateway: L10n.text("无法确认是官方 ChatGPT 服务。请在 Codex 中核对服务商和网关。")
            case .signedOut: L10n.text("请先在 Codex 中使用 ChatGPT 账号登录。")
            case .changed: L10n.text("查询期间账号、工作区或套餐发生变化，请核对后重试。")
            case .unavailable: L10n.text("Codex 查询失败，请检查网络和登录状态后重试。")
            case .timeout: L10n.text("Codex 查询超时，请稍后重试。")
            case .noQuota: L10n.text("Codex 未返回有效的额度周期，请稍后重试。")
            }
        }
    }

    // Never run a shell, npm wrapper or an arbitrary executable found on PATH.
    static func isOfficialCLI(_ url: URL) -> Bool {
        let rule = #"anchor apple generic and identifier "codex" and certificate leaf[subject.OU] = "2DC432GLL2""#
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
            SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code
        else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    static func executable(home: URL) throws -> URL {
        let manager = FileManager.default
        var paths = [
            home.appending(path: ".local/bin/codex"), URL(filePath: "/opt/homebrew/bin/codex"),
            URL(filePath: "/usr/local/bin/codex"),
        ]
        let nvm = home.appending(path: ".nvm/versions/node")
        let versions = (try? manager.contentsOfDirectory(at: nvm, includingPropertiesForKeys: nil)) ?? []
        for version in versions.sorted(by: {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending
        }) {
            paths.append(version.appending(path: "bin/codex"))
        }
        for folder in [URL(filePath: "/Applications"), home.appending(path: "Applications")] {
            for name in ["ChatGPT.app", "Codex.app"] {
                let resources = folder.appending(path: name + "/Contents/Resources")
                paths.append(resources.appending(path: "codex-cli/CodexCLI.app/Contents/MacOS/codex"))
                paths.append(resources.appending(path: "codex"))
            }
        }
        for path in paths {
            var url = path.resolvingSymlinksInPath()
            if url.lastPathComponent == "codex.js" {
                let root = url.deletingLastPathComponent().deletingLastPathComponent()
                #if arch(arm64)
                    let platform = "codex-darwin-arm64/vendor/aarch64-apple-darwin"
                #else
                    let platform = "codex-darwin-x64/vendor/x86_64-apple-darwin"
                #endif
                url = root.appending(path: "node_modules/@openai/\(platform)/bin/codex").resolvingSymlinksInPath()
            }
            if manager.isExecutableFile(atPath: url.path), isOfficialCLI(url) { return url }
        }
        throw Failure.missing
    }

    // Requires approval in the account UI. Starting the CLI can itself discover workspace routing.
    @concurrent static func query() async throws -> Quota {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let process = Process()
        process.executableURL = try executable(home: home)
        process.arguments = [
            "app-server", "--listen", "stdio://", "-c", #"chatgpt_base_url="https://chatgpt.com/backend-api/""#,
        ]
        process.currentDirectoryURL = URL(filePath: "/")
        process.environment = [
            "HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "BROWSER": "/usr/bin/false",
            "TERM": "dumb", "NO_COLOR": "1",
        ]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        do {
            try process.run()
            defer {
                try? input.fileHandleForWriting.close()
                try? output.fileHandleForReading.close()
                if process.isRunning {
                    process.terminate()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                }
            }
            return try exchange(
                reading: output.fileHandleForReading, writing: input.fileHandleForWriting, deadline: .now + .seconds(20)
            )
        } catch let error as Failure {
            throw error
        } catch {
            // Do not surface paths, RPC payloads, diagnostic text or account details.
            throw Failure.unavailable
        }
    }

    private struct Reply<Body: Decodable>: Decodable {
        struct RPCError: Decodable { let code: Int }
        struct Notice: Decodable { let reason: String? }
        let id: Int?
        let method: String?
        let params: Notice?
        let error: RPCError?
        let result: Body?
    }

    private struct Initialized: Decodable {}
    private struct Providers: Decodable {
        struct Provider: Decodable {
            struct Settings: Decodable { let type: String }
            let id: String
            let settings: Settings
            let baseUrl: String?
        }
        let data: [Provider]
        let defaultProviderId: String
    }
    private struct Gateway: Decodable {
        let providerId: String
        let required: Bool
    }
    private struct Policy: Decodable {
        struct Requirements: Decodable { let chatgptBaseUrl: String? }
        let requirements: Requirements?
    }
    private struct Identity: Decodable, Equatable {
        struct Account: Decodable, Equatable {
            let type: String
            let planType: String?
            let email: String?
            let workspaceName: String?
        }
        struct Routing: Decodable, Equatable {
            let backendOrigin: String
            let chatgptAccountId: String
        }
        let account: Account?
        let userId: String?
        let workspaceRouting: Routing?
    }
    private struct Limits: Decodable {
        struct Bucket: Decodable {
            struct Window: Decodable {
                let usedPercent: Double
                let windowDurationMins: Int?
                let resetsAt: Double?
            }
            let limitId: String?
            let limitName: String?
            let planType: String?
            let primary: Window?
            let secondary: Window?
        }
        let rateLimitsByLimitId: [String: Bucket]?
        let rateLimits: Bucket?
        let accountId: String?
    }

    private static func official(_ url: String?, allowAPI: Bool = false) -> Bool {
        guard let url else { return true }
        guard let parts = URLComponents(string: url), parts.scheme?.lowercased() == "https",
            let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil,
            parts.query == nil, parts.fragment == nil, parts.port == nil || parts.port == 443
        else { return false }
        return host == "chatgpt.com" || host.hasSuffix(".chatgpt.com") || host == "chat.openai.com"
            || (allowAPI && host == "api.openai.com")
    }

    // One private JSONL stream. Bound total bytes and wall time, including unsolicited notifications.
    static func exchange(reading: FileHandle, writing: FileHandle, deadline: ContinuousClock.Instant) throws -> Quota {
        guard fcntl(writing.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw Failure.unavailable }
        var pending = Data(), received = 0, requestID = 0
        var chunk = [UInt8](repeating: 0, count: 8192)
        var checkingOwner = false
        let decoder = JSONDecoder()
        func request<T: Decodable>(_ method: String, _ params: LogObject? = nil) throws -> T {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Failure.timeout }
            requestID += 1
            var message: LogObject = ["method": method, "id": requestID]
            message["params"] = params
            try writing.write(contentsOf: JSONSerialization.data(withJSONObject: message) + [10])
            while true {
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw Failure.timeout }
                if let newline = pending.firstIndex(of: 10) {
                    let reply = try decoder.decode(Reply<T>.self, from: pending[..<newline])
                    pending.removeSubrange(...newline)
                    if let name = reply.method, reply.id == nil {
                        if checkingOwner, name == "account/updated", reply.params?.reason != "workspaceRoutingReady" {
                            throw Failure.changed
                        }
                        continue
                    }
                    guard reply.id == requestID, reply.method == nil else { throw Failure.unavailable }
                    if reply.error?.code == -32601 { throw Failure.unsupported }
                    guard reply.error == nil, let result = reply.result else { throw Failure.unavailable }
                    return result
                }
                var fd = pollfd(fd: reading.fileDescriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&fd, 1, 250)
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready > 0 else { throw Failure.unavailable }
                // Read only the bytes available now. A partial frame must not bypass the deadline.
                let count = Darwin.read(fd.fd, &chunk, chunk.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Failure.unavailable }
                received += count
                guard received <= 1_048_576 else { throw Failure.unavailable }
                pending.append(contentsOf: chunk.prefix(count))
            }
        }

        let _: Initialized = try request(
            "initialize",
            [
                "clientInfo": [
                    "name": "neko", "title": "Neko",
                    "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                ],
                "capabilities": ["experimentalApi": true, "requestAttestation": false, "explicitGatewayOauth": true],
            ])
        try writing.write(contentsOf: Data("{\"method\":\"initialized\"}\n".utf8))
        let providers: Providers = try request("modelProvider/list", [:])
        guard providers.defaultProviderId == "openai",
            let provider = providers.data.first(where: { $0.id == "openai" }),
            provider.settings.type == "openai", official(provider.baseUrl, allowAPI: true)
        else { throw Failure.gateway }
        let gateway: Gateway = try request("account/gatewayOAuth/read", [:])
        guard gateway.providerId == "openai", !gateway.required else { throw Failure.gateway }
        let policy: Policy = try request("configRequirements/read")
        guard official(policy.requirements?.chatgptBaseUrl) else { throw Failure.gateway }
        let before: Identity = try request("account/read", ["refreshToken": false])
        guard let account = before.account, account.type == "chatgpt" else { throw Failure.signedOut }
        guard official(before.workspaceRouting?.backendOrigin) else { throw Failure.gateway }
        checkingOwner = true
        let limits: Limits = try request("account/rateLimits/read", ["excludeResetCreditDetails": true])
        let observed = Date()
        let after: Identity = try request("account/read", ["refreshToken": false])
        guard before == after else { throw Failure.changed }
        // A ChatGPT user and the selected workspace have distinct IDs.
        if let workspace = before.workspaceRouting?.chatgptAccountId, let id = limits.accountId, workspace != id {
            throw Failure.changed
        }
        let owner = before.userId ?? account.email ?? ""
        let workspace = before.workspaceRouting?.chatgptAccountId ?? limits.accountId ?? account.workspaceName ?? ""
        guard !owner.isEmpty || !workspace.isEmpty else { throw Failure.unsupported }
        var buckets = limits.rateLimitsByLimitId ?? [:]
        if buckets.isEmpty, let single = limits.rateLimits {
            buckets[single.limitId ?? "codex"] = single
        }
        let plan = buckets["codex"]?.planType ?? account.planType
        var quota = Quota(
            id: "codex", title: "Codex", source: "Codex · 主动查询", plan: plan.map { String($0.prefix(64)) },
            codexOrigin: .appServer, accountFingerprint: fingerprint(owner + "\u{0}" + workspace), observed: observed)
        let scopes = ["codex"] + buckets.keys.filter { $0 != "codex" }.sorted().prefix(24)
        for scope in scopes {
            guard let bucket = buckets[scope], !scope.isEmpty, scope.count <= 96,
                bucket.limitId == nil || bucket.limitId == scope
            else { continue }
            for window in [bucket.primary, bucket.secondary].compactMap({ $0 }) {
                let prefix = scope == "codex" ? "" : String((bucket.limitName ?? scope).prefix(36)) + " · "
                if let value = Quota.Window.codex(
                    used: window.usedPercent, minutes: window.windowDurationMins, resetAt: window.resetsAt,
                    scope: scope, prefix: prefix),
                    !quota.windows.contains(where: { $0.id == value.id })
                {
                    quota.windows.append(value)
                }
            }
        }
        guard !quota.activeWindows(at: observed).isEmpty else { throw Failure.noQuota }
        return quota
    }
}
