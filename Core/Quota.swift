import Foundation

nonisolated struct Quota: Codable, Equatable, Identifiable, Sendable {
    enum CodexOrigin: String, Codable, Sendable {
        case session, appServer
    }

    struct Window: Codable, Equatable, Sendable, Identifiable {
        let name: String
        let remaining: Double
        let reset: Date?

        let minutes: Int?
        let scope: String?
        var id: String { (scope ?? "") + ":" + (minutes.map(String.init) ?? name) }

        init?(name: String, used: Double?, reset: Date?, minutes: Int? = nil, scope: String? = nil) {
            guard let used, used.isFinite, used >= 0, used <= 100 else { return nil }
            self.name = name
            self.remaining = 100 - used
            self.reset = reset
            self.minutes = minutes
            self.scope = scope
        }

        static func codex(
            used: Double?, minutes: Int?, resetAt: Double?,
            scope: String = "codex", prefix: String = ""
        ) -> Self? {
            let reset = Timestamp.epoch(resetAt)
            guard let used, used.isFinite, (minutes ?? 1) > 0, resetAt == nil || reset != nil else { return nil }
            return Self(
                name: prefix + Quota.windowName(minutes: minutes), used: min(100, used),
                reset: reset, minutes: minutes, scope: scope)
        }
    }

    struct Balance: Codable, Equatable, Sendable {
        let currency: String
        let total: Double
        let toppedUp: Double?
        let granted: Double?
        var spend: Double?
        var frozen: Double?
    }

    struct Allowance: Codable, Equatable, Sendable {
        let name: String
        let remaining: Double
        let reset: Date?
    }

    let id: String
    let title: String
    let source: String
    // Preserve source values. A provider's label "Pro" is not the Codex enum "pro".
    var plan: String?
    var codexOrigin: CodexOrigin?
    var accountFingerprint: String?
    var windows: [Window] = []
    var balances: [Balance] = []
    var allowances: [Allowance]?
    var balanceLabel: String?
    let observed: Date

    var planName: String? {
        guard let code = plan?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else { return nil }
        guard codexOrigin != nil else { return String(code.prefix(64)) }
        switch code {
        case "free": return "Free"
        case "go": return "Go"
        case "plus": return "Plus"
        case "prolite": return "Pro 100"
        case "pro": return "Pro 200"
        case "promax": return "Pro 500"
        case "team", "self_serve_business_usage_based": return "Business"
        case "self_serve_business_prolite": return "Business Premium"
        case "enterprise_cbp_automation": return "Enterprise (Automation)"
        case "business", "enterprise", "ent26", "enterprise_cbp_usage_based", "hc_consumption", "law", "finserv":
            return "Enterprise"
        case "edu": return "Edu"
        case "edu_plus": return "Edu Plus"
        case "edu_pro": return "Edu Pro"
        case "sci": return "Academic Researchers"
        case "sci_plus": return "Academic Researchers Plus"
        default: return nil
        }
    }

    var sharedWeeklyPlan: Bool {
        codexOrigin != nil && ["prolite", "pro", "promax"].contains(plan ?? "")
    }

    func activeWindows(at now: Date) -> [Window] {
        windows.filter { ($0.reset ?? observed.addingTimeInterval(3600)) > now }
    }

    func codexWeek(at now: Date) -> Window? {
        guard id == "codex", !isStale(at: now) else { return nil }
        return activeWindows(at: now).first { $0.minutes == 10_080 && $0.scope == "codex" }
    }

    func nextChange(after now: Date) -> Date? {
        let expiration = observed.addingTimeInterval(3600)
        var dates = windows.map { $0.reset ?? expiration }
        dates += (allowances ?? []).map { $0.reset ?? expiration }
        dates.append(expiration)
        return dates.filter { $0 > now }.min()
    }

    func activeAllowances(at now: Date) -> [Allowance] {
        (allowances ?? []).filter { ($0.reset ?? observed.addingTimeInterval(3600)) > now }
    }

    func isStale(at now: Date) -> Bool { now.timeIntervalSince(observed) >= 3600 }
    var hasData: Bool { !windows.isEmpty || !balances.isEmpty || allowances?.isEmpty == false || balanceLabel != nil }

    static func windowName(minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "当前周期" }
        if minutes == 10080 { return "每周" }
        if minutes.isMultiple(of: 1440) { return "\(minutes / 1440) 天" }
        if minutes.isMultiple(of: 60) { return "\(minutes / 60) 小时" }
        return "\(minutes) 分钟"
    }
}

nonisolated enum Timestamp {
    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")).parse(text)
    }

    static func epoch(_ value: Double?) -> Date? {
        guard let value, value.isFinite, value > 0 else { return nil }
        let seconds = value > 10_000_000_000 ? value / 1000 : value
        guard seconds < 4_102_444_800 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

nonisolated struct CodexLimits: Decodable, Sendable {
    struct Period: Decodable {
        var window_minutes: Int?
        var used_percent: Double?
        var resets_at: Double?

        var window: Quota.Window? {
            Quota.Window.codex(used: used_percent, minutes: window_minutes, resetAt: resets_at)
        }
    }
    var limit_id: String?
    var plan_type: String?
    var planType: String?
    var primary: Period?
    var secondary: Period?

    func quota(at date: Date) -> Quota? {
        guard limit_id == nil || limit_id == "codex" else { return nil }
        var seen = Set<String>()
        let periods = [primary?.window, secondary?.window].compactMap { $0 }.filter { seen.insert($0.id).inserted }
        guard !periods.isEmpty else { return nil }
        return Quota(
            id: "codex", title: "Codex", source: "本机会话",
            plan: (plan_type ?? planType).map { String($0.prefix(64)) }, codexOrigin: .session, windows: periods,
            observed: date
        )
    }
}

// The status line and compatible gateways expose the same windows. Only read
// their projections, never account credentials or the interactive CLI.
nonisolated enum SnapshotReader {
    static func local(home: URL, folder: URL, excluding disabled: Set<String> = []) -> [Quota] {
        var snapshots = claude(home: home, excluding: disabled)
        for id in ["agy", "claude"] where !disabled.contains(id) {
            let file = folder.appending(path: id + "-limits.json")
            guard
                let details = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                details.isRegularFile == true, details.isSymbolicLink != true,
                (details.fileSize ?? Int.max) <= 128 * 1024,
                let data = try? Data(contentsOf: file),
                let quota = try? JSONDecoder().decode(Quota.self, from: data), quota.id == id
            else { continue }
            if let index = snapshots.firstIndex(where: { $0.id == id }) {
                if snapshots[index].observed < quota.observed { snapshots[index] = quota }
            } else {
                snapshots.append(quota)
            }
        }
        return snapshots
    }

    static func capture(_ body: Data, client: String, folder: URL) throws {
        guard let document = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return }
        let quota: Quota
        switch client {
        case "claude":
            guard document["rate_limits"] is [String: Any],
                let value = parse(
                    document, id: client, title: "Claude Code", source: "Claude Code 状态栏", fallbackDate: .now)
            else { return }
            quota = value
        case "agy":
            guard document["quota"] is [String: Any],
                let value = try? Antigravity.parse(document, observed: .now, source: "agy 状态栏")
            else { return }
            quota = value
        default: return
        }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appending(path: client + "-limits.json")
        try JSONEncoder().encode(quota).write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private static func claude(home: URL, excluding disabled: Set<String>) -> [Quota] {
        if disabled.isSuperset(of: ["claude", "hud"]) { return [] }
        let root = home.appending(path: ".claude/plugins/claude-hud")
        var result: [Quota] = []
        func inspect(_ url: URL, id: String, source: String) {
            guard !disabled.contains(id), let doc = read(url) else { return }
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let snapshot = parse(doc, id: id, title: "Claude Code", source: source, fallbackDate: modified) {
                if let index = result.firstIndex(where: { $0.id == id }) {
                    if result[index].observed < snapshot.observed { result[index] = snapshot }
                } else {
                    result.append(snapshot)
                }
            }
        }
        inspect(root.appending(path: "heartbeat.json"), id: "claude", source: "Claude Code 状态栏")
        inspect(home.appending(path: ".claude/tokenscope-usage.json"), id: "claude", source: "Claude Code 状态栏")
        for (url, external) in hudFiles(home: home) {
            inspect(url, id: external ? "hud" : "claude", source: external ? "Claude HUD · 外部用量" : "Claude HUD · 订阅")
        }
        return result
    }

    static func hudFiles(home: URL) -> [(URL, Bool)] {
        let root = home.appending(path: ".claude/plugins/claude-hud")
        var files: [(URL, Bool)] = []
        if let display = read(root.appending(path: "config.json"))?["display"] as? [String: Any] {
            for key in ["externalUsagePath", "externalUsageWritePath"] {
                guard var path = display[key] as? String else { continue }
                for prefix in ["~/", "$HOME/", "${HOME}/"] where path.hasPrefix(prefix) {
                    path = home.appending(path: String(path.dropFirst(prefix.count))).path
                }
                let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
                let file = url.lastPathComponent.lowercased()
                let blocked = [
                    "auth.json", ".credentials.json", "credentials.json", "oauth_creds.json",
                    "access_tokens.json", "token.json", "tokens.json", "secrets.json",
                ]
                guard url.pathExtension == "json", !blocked.contains(file),
                    url.path.hasPrefix(home.resolvingSymlinksInPath().standardizedFileURL.path + "/")
                else { continue }
                files.append((url, key == "externalUsagePath"))
            }
        }
        return files
    }

    private static func read(_ url: URL) -> [String: Any]? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
            values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? Int.max) <= 256 * 1024,
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func parse(
        _ doc: [String: Any], id: String, title: String, source: String, fallbackDate: Date?
    ) -> Quota? {
        func number(_ raw: Any?) -> Double? {
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
            return value.doubleValue
        }
        let payload = doc["stdin"] as? [String: Any] ?? doc
        let limits = payload["rate_limits"] as? [String: Any] ?? payload
        let observed =
            Timestamp.parse(doc["updated_at"] as? String)
            ?? Timestamp.epoch(number(doc["at"])) ?? fallbackDate
        guard let observed else { return nil }
        var snapshot = Quota(id: id, title: title, source: source, observed: observed)
        let plan =
            limits.string("planName") ?? limits.string("plan_name") ?? limits.string("plan")
            ?? payload.string("planName") ?? payload.string("plan_name") ?? payload.string("plan")
        snapshot.plan = plan.map { String($0.prefix(64)) }
        func add(_ raw: [String: Any], title: String) {
            let used = number(raw["used_percentage"]) ?? number(raw["utilization"])
            let reset = Timestamp.epoch(number(raw["resets_at"])) ?? Timestamp.parse(raw["resets_at"] as? String)
            if raw["resets_at"] != nil && !(raw["resets_at"] is NSNull) && reset == nil { return }
            if let window = Quota.Window(name: title, used: used, reset: reset),
                !snapshot.windows.contains(where: { $0.id == window.id })
            {
                snapshot.windows.append(window)
            }
        }
        // A model or OAuth app limit is a separate pool, never a substitute for the overall week.
        for (key, title) in [
            ("five_hour", "5 小时"), ("seven_day", "每周"), ("spend_limit", "消费上限"),
            ("seven_day_opus", "Opus 每周"), ("seven_day_sonnet", "Sonnet 每周"),
            ("seven_day_oauth_apps", "OAuth 应用每周"),
        ] {
            if let raw = limits[key] as? [String: Any] { add(raw, title: title) }
        }
        if let items = limits["model_scoped"] as? [[String: Any]] {
            for item in items.prefix(12) {
                guard let name = item["display_name"] as? String else { continue }
                add(item, title: String(name.prefix(48)))
            }
        }
        if let balance = limits["balance_label"] as? String, !balance.isEmpty {
            snapshot.balanceLabel = String(balance.prefix(64))
        }
        return snapshot.hasData ? snapshot : nil
    }
}
