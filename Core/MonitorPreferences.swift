import Foundation

nonisolated enum MenuMode: String, Codable, CaseIterable, Identifiable {
    case week = "Codex 每周剩余"
    case tokens = "今日 Token"
    case cost = "今日估算费用"
    case limits = "最低剩余额度"
    case off = "不显示用量"
    var id: Self { self }

    var width: CGFloat {
        switch self {
        case .week: 50
        case .tokens: 78
        case .cost: 96
        case .limits: 96
        case .off: 0
        }
    }
}

nonisolated struct MonitorPreferences: Codable, Equatable, Sendable {
    static let key = "monitor.v1"
    var enabled = true
    var menuMode = MenuMode.week
    var iconOnly = false
    var compact = false
    var showInDock = false
    var bar: [SystemMetric] = [.network]
    var panel: [SystemMetric] = [.cpu, .memory, .network]

    static func load(_ defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey: key), var saved = try? JSONDecoder().decode(Self.self, from: data) {
            saved.bar = saved.bar.uniquedMetrics
            saved.panel = saved.panel.uniquedMetrics
            return saved
        }
        var result = Self()
        if let old = defaults.string(forKey: "menuMode") {
            result.menuMode = MenuMode(rawValue: old) ?? .week
            result.iconOnly = old == "仅图标"
            if result.menuMode != .week || result.iconOnly { result.bar = [] }
        }
        return result
    }

    mutating func restoreBar() {
        enabled = true
        menuMode = .week
        iconOnly = false
        compact = false
        bar = [.network]
    }

    func demand(detail: Bool, popover: Bool, visibleBar: [SystemMetric], asleep: Bool) -> SampleDemand? {
        guard enabled, !asleep else { return nil }
        if detail { return SampleDemand(metrics: Set(SystemMetric.allCases), seconds: 1) }
        var metrics: Set<SystemMetric> = iconOnly ? [] : Set(visibleBar)
        if popover { metrics.formUnion(panel) }
        guard !metrics.isEmpty else { return nil }
        let seconds = popover && !panel.isEmpty ? 1 : (metrics.contains(.network) ? 2 : 3)
        return SampleDemand(metrics: metrics, seconds: seconds)
    }
}

extension Array where Element == SystemMetric {
    fileprivate nonisolated var uniquedMetrics: Self {
        var seen: Set<SystemMetric> = []
        return filter { seen.insert($0).inserted }
    }
}

nonisolated struct SampleDemand: Equatable, Sendable {
    let metrics: Set<SystemMetric>
    let seconds: Int
}

// All widths are independent of the readings. Drop the last optional
// metric first, then the primary label. The 20 pt cat always remains.
nonisolated struct StatusLayout: Equatable, Sendable {
    var mode: MenuMode
    var metrics: [SystemMetric]
    var shortUnits: Bool
    static let cat: CGFloat = 20
    static let padding: CGFloat = 8
    static let gap: CGFloat = 5

    init(_ settings: MonitorPreferences, available: CGFloat = .infinity) {
        mode = settings.iconOnly ? .off : settings.menuMode
        metrics = settings.enabled && !settings.iconOnly ? settings.bar : []
        shortUnits = settings.compact
        if width + Self.padding > available { shortUnits = true }
        while !metrics.isEmpty && width + Self.padding > available { metrics.removeLast() }
        if width + Self.padding > available { mode = .off }
    }

    var width: CGFloat {
        let label = mode == .off ? 0 : Self.gap + mode.width
        return Self.cat + label + metrics.reduce(0) { $0 + Self.gap + width(for: $1) }
    }

    func width(for metric: SystemMetric) -> CGFloat {
        switch metric {
        case .cpu: 36
        case .memory: 58
        case .network: shortUnits ? 51 : 62
        }
    }
}
