import Foundation

nonisolated enum QuotaStyle: String, CaseIterable, Codable, Sendable {
    case bars, ring, number
    var title: String {
        switch self {
        case .bars: "分段条"
        case .ring: "圆环"
        case .number: "数字"
        }
    }
}

nonisolated enum LocalService: String, CaseIterable, Sendable, Identifiable {
    case codex, claude, hud, agy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .hud: "Claude HUD"
        case .agy: "Antigravity"
        }
    }
    var canQuery: Bool { self == .codex || self == .agy }
    var agent: Agent {
        switch self {
        case .codex: .codex
        case .claude, .hud: .claude
        case .agy: .agy
        }
    }
}

nonisolated struct AccountOptions: Codable, Equatable, Sendable {
    var alias: String?
    var owner: String?
    var identityInvalidatedAt: Date?
    // Missing on 0.3.x: accepting local snapshots never grants network access.
    var queryApproved: Bool?
    var connected = false
    var removed = false
    var paused = false
    var visible = true
    // Older versions could hide a service without pausing its queries.
    var disabled: Bool { paused || !visible || removed }
    var hiddenPeriods: Set<String> = []
    // A cold start has no in-memory query results. Remember whether a partial
    // selection still needs a query without persisting the observed quota.
    var hasSelectedPeriod: Bool?
    var order: [String] = []
    var style = QuotaStyle.bars
    var menuPeriods: [String]? = nil

    mutating func showPeriod(_ id: String, visible: Bool, windows: [Quota.Window]) {
        if visible { hiddenPeriods.remove(id) } else { hiddenPeriods.insert(id) }
        hasSelectedPeriod = windows.contains { !hiddenPeriods.contains($0.id) }
    }

    func selectedMenuPeriods(in windows: [Quota.Window]) -> [String] {
        let orderedWindows = ordered(windows)
        let activeIDs = Set(orderedWindows.map(\.id))
        if let menuPeriods {
            let matched = orderedWindows.map(\.id).filter { menuPeriods.contains($0) && activeIDs.contains($0) }
            if !matched.isEmpty { return Array(matched.prefix(2)) }
        }
        let visible = orderedWindows.filter { !hiddenPeriods.contains($0.id) }
        let source = visible.isEmpty ? orderedWindows : visible
        return Array(source.prefix(2).map(\.id))
    }

    mutating func setMenuPeriod(_ id: String, selected: Bool, windows: [Quota.Window]) {
        let orderedIDs = ordered(windows).map(\.id)
        guard orderedIDs.contains(id) else { return }
        var current = Set(selectedMenuPeriods(in: windows))
        if selected {
            guard !current.contains(id), current.count < 2 else { return }
            current.insert(id)
        } else {
            guard current.contains(id), current.count > 1 else { return }
            current.remove(id)
        }
        menuPeriods = orderedIDs.filter { current.contains($0) }
    }

    func ordered(_ windows: [Quota.Window]) -> [Quota.Window] {
        // Always sort by deterministic default order (short windows above weekly
        // within each model family). `order` stays only for legacy decoding.
        func rank(_ window: Quota.Window) -> (Int, String, Int, String) {
            let group = window.name.range(of: " · ").map { String(window.name[..<$0.lowerBound]) } ?? ""
            let priority = group.isEmpty || group == "Gemini" ? 0 : 1
            let short = window.minutes == 300 || window.name == "5 小时" || window.name.hasSuffix(" · 5 小时")
            let weekly = window.minutes == 10_080 || window.name.hasSuffix("每周")
            return (priority, group, short ? 0 : weekly ? 1 : 2, window.id)
        }
        return windows.sorted { rank($0) < rank($1) }
    }
}

nonisolated struct Connection: Identifiable, Sendable {
    let id: String
    var api: APIAccount?
    var quota: Quota?
    var options: AccountOptions
    var conflict = false
    var local: LocalService? { LocalService(rawValue: id) }
    var service: String {
        if let local { return local.title }
        if api?.provider == .bigModel || api?.provider == .glmPlan { return "GLM" }
        return api?.provider.title ?? quota?.title ?? "API"
    }
    var alias: String? {
        let label = options.alias ?? api?.name
        return label == service || label == api?.provider.title ? nil : label
    }
    var agent: Agent? { local?.agent ?? (api?.provider == .deepSeek ? .dsh : nil) }
    var title: String { alias ?? service }
    var paused: Bool { options.disabled }
    var canQuery: Bool { local?.canQuery == true || (api != nil && api?.needsLegacyKey != true) }
    var canRefresh: Bool { canQuery && !paused && options.queryApproved == true }
    var needsVerification: Bool {
        conflict || (options.owner != nil && options.owner != quota?.accountFingerprint)
    }

    // Use configured periods, not current freshness: a missing or expired
    // observation is precisely when a requested reading needs a refresh.
    private var wantsWindows: Bool {
        if let quota { return quota.windows.contains { !options.hiddenPeriods.contains($0.id) } }
        return options.hasSelectedPeriod
            ?? (options.hiddenPeriods.isEmpty || options.order.contains { !options.hiddenPeriods.contains($0) })
    }

    var wantsPopoverQuota: Bool {
        guard !paused else { return false }
        guard let quota else { return wantsWindows }
        return wantsWindows
            || !quota.balances.isEmpty || quota.balanceLabel != nil || quota.allowances?.isEmpty == false
    }

    var menuIcon: StatusIcon {
        switch local {
        case .codex: return .codex
        case .claude, .hud: return .claude
        case .agy: return .agy
        case nil:
            switch api?.provider {
            case .deepSeek: return .deepSeek
            case .bigModel, .glmPlan: return .zhipu
            default: return .api
            }
        }
    }

    func menuWindows(at now: Date) -> [Quota.Window] {
        let active = windows(at: now)
        guard !active.isEmpty else { return [] }
        let ids = Set(options.selectedMenuPeriods(in: active))
        return Array(active.filter { ids.contains($0.id) }.prefix(2))
    }

    static func shortMenuLabel(_ name: String) -> String {
        func compactPeriod(_ text: String) -> String {
            switch text {
            case "5 小时": return "5h"
            case "每周": return "周"
            case "每月": return "月"
            case "消费上限": return "上限"
            default:
                if text.hasSuffix(" 小时") { return text.replacingOccurrences(of: " 小时", with: "h") }
                if text.hasSuffix(" 天") { return text.replacingOccurrences(of: " 天", with: "d") }
                if text.hasSuffix(" 分钟") { return text.replacingOccurrences(of: " 分钟", with: "m") }
                return text
            }
        }
        if let separator = name.range(of: " · ") {
            var group = String(name[..<separator.lowerBound])
            let period = String(name[separator.upperBound...])
            if group == "Claude / GPT" { group = "Claude" }
            return "\(group) \(compactPeriod(period))"
        }
        switch name {
        case "Opus 每周": return "Opus 周"
        case "Sonnet 每周": return "Sonnet 周"
        case "OAuth 应用每周": return "OAuth 周"
        default: return compactPeriod(name)
        }
    }

    func feedsMenu(accountID: String?) -> Bool {
        guard !paused, let accountID else { return false }
        return id == accountID
    }

    func statusQuota(at now: Date) -> Quota? {
        guard !paused, !conflict, let quota, !quota.isStale(at: now) else { return nil }
        return quota
    }

    func windows(at now: Date, inPopover: Bool = false) -> [Quota.Window] {
        guard let quota, !paused else { return [] }
        let windows = options.ordered(quota.activeWindows(at: now))
        return inPopover ? windows.filter { !options.hiddenPeriods.contains($0.id) } : windows
    }

    func visibleInPopover(at now: Date) -> Bool {
        guard !paused, !conflict, api?.needsLegacyKey != true, let quota else { return false }
        return !windows(at: now, inPopover: true).isEmpty || !quota.activeAllowances(at: now).isEmpty
            || !quota.balances.isEmpty || quota.balanceLabel != nil
    }
}

// Resolve whole snapshots. A more recent anonymous log cannot confirm a change
// of identity or refill a missing window on a signed-in account.
nonisolated struct Connections: Codable, Equatable, Sendable {
    static let defaultsKey = "connections.v1"
    var options: [String: AccountOptions] = [:]
    // Older readers require this field. It no longer affects ordering or size.
    private var pinned = ""
    var quotaStyle: QuotaStyle?

    static func saved(in defaults: UserDefaults) throws -> Self {
        guard let value = defaults.object(forKey: defaultsKey) else { return Self() }
        guard let data = value as? Data else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    subscript(_ id: String) -> AccountOptions {
        get { options[id] ?? AccountOptions() }
        set { options[id] = newValue }
    }

    var excludedIDs: Set<String> {
        Set(options.compactMap { key, value in value.disabled ? key : nil })
    }

    mutating func remove(_ id: String) {
        options[id] = LocalService(rawValue: id) == nil ? nil : AccountOptions(removed: true)
        if pinned == id { pinned = "" }
    }

    mutating func setEnabled(_ enabled: Bool, for id: String) {
        self[id].connected = true
        self[id].paused = !enabled
        self[id].visible = enabled
    }

    mutating func connect(_ id: String) {
        self[id].removed = false
        setEnabled(true, for: id)
    }

    func rows(local: [Quota], active: [String: Quota], saved: [APIAccount], now: Date) -> [Connection] {
        var result: [Connection] = []
        for service in LocalService.allCases {
            let id = service.id
            let settings = self[id]
            guard !settings.removed else { continue }
            let snapshot = local.first { $0.id == id }
            let queried = active[id]
            guard settings.connected || settings.disabled || snapshot != nil || queried != nil else { continue }
            var latest = queried ?? snapshot
            var conflict = false
            if let snapshot, let queried, snapshot.observed > queried.observed {
                if service == .codex {
                    conflict = true
                    if queried.isStale(at: now) { latest = snapshot }
                } else {
                    latest = snapshot
                }
            }
            if let invalidated = settings.identityInvalidatedAt {
                if let snapshot, snapshot.observed > invalidated {
                    latest = snapshot
                } else {
                    conflict = true
                }
            }
            var row = Connection(id: id, quota: latest, options: settings, conflict: conflict)
            if row.needsVerification {
                if latest == nil && !settings.hiddenPeriods.isEmpty && settings.hasSelectedPeriod == nil {
                    row.options.hasSelectedPeriod = settings.order.contains { !settings.hiddenPeriods.contains($0) }
                }
                row.options.alias = nil
                row.options.hiddenPeriods = []
                row.options.order = []
                row.options.menuPeriods = nil
            }
            result.append(row)
        }
        result += saved.map { Connection(id: $0.id, api: $0, quota: active[$0.id], options: self[$0.id]) }
        for i in result.indices {
            if let quotaStyle { result[i].options.style = quotaStyle }
            if result[i].paused { result[i].quota = nil }
        }
        return result
    }
}

// Only readings of the same period, identity and freshness may interpolate.
nonisolated struct ReadingIdentity: Hashable {
    let service: String
    let account: String?
    let plan: String?
    let source: String
    let period: String
    let reset: Date?
    let stale: Bool

    init(quota: Quota, window: Quota.Window, now: Date) {
        service = quota.id
        account = quota.accountFingerprint
        plan = quota.plan
        source = quota.source
        period = window.id
        reset = window.reset
        stale = quota.isStale(at: now)
    }
}
