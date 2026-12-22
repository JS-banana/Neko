import CoreGraphics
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

    func demand(detail: Bool, popover: Bool, asleep: Bool) -> SampleDemand? {
        guard enabled, !asleep else { return nil }
        if detail { return SampleDemand(metrics: Set(SystemMetric.allCases), seconds: 1) }
        var metrics: Set<SystemMetric> = iconOnly ? [] : Set(bar)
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

nonisolated enum NetworkGap: String, Sendable {
    case offline = "未连接网络"
    case recovering = "正在恢复网速读数"
}

// After the first speed reading, changing networks must not move nearby controls.
nonisolated enum MenuReading: Identifiable, Sendable {
    case cpu(Double)
    case memory(UInt64, MemoryPressure?)
    case network(Double, Double)
    case networkGap(NetworkGap)

    var id: SystemMetric {
        switch self {
        case .cpu: .cpu
        case .memory: .memory
        case .network, .networkGap: .network
        }
    }

    init?(_ metric: SystemMetric, sample: SystemSample?, hasShownNetwork: Bool = false) {
        guard let sample else { return nil }
        switch metric {
        case .cpu:
            guard let cpu = sample.cpu else { return nil }
            self = .cpu(cpu)
        case .memory:
            guard let used = sample.memory else { return nil }
            self = .memory(used, sample.pressure)
        case .network:
            if !sample.offline, let up = sample.upload, let down = sample.download {
                self = .network(up, down)
            } else if hasShownNetwork {
                self = .networkGap(sample.offline ? .offline : .recovering)
            } else {
                return nil
            }
        }
    }
}

nonisolated struct StatusLayout: Equatable, Sendable {
    var mode: MenuMode
    var metrics: [SystemMetric]
    var shortUnits: Bool
    static let cat: CGFloat = 20
    static let padding: CGFloat = 8
    static let gap: CGFloat = 5

    // Only the camera housing imposes a known boundary. A stale window on
    // another display (including one above this screen) is not a width limit.
    static func availableWidth(frame: CGRect, topRight: CGRect?) -> CGFloat {
        guard let topRight, frame.width > 0, frame.height > 0,
            frame.maxY > topRight.minY, frame.minY < topRight.maxY,
            frame.maxX > topRight.minX, frame.maxX <= topRight.maxX + 1
        else { return .infinity }
        return frame.maxX - topRight.minX - 6
    }

    init(_ settings: MonitorPreferences, available: CGFloat = .infinity, hasHeadline: Bool = true) {
        mode = settings.iconOnly || !hasHeadline ? .off : settings.menuMode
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
