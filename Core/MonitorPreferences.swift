import CoreGraphics
import Foundation

nonisolated enum StatusIcon: String, Equatable, Sendable {
    case codex, claude, agy, deepSeek, zhipu, api
}

nonisolated struct StatusRow: Equatable, Sendable {
    let label: String
    let value: String
}

nonisolated enum MenuSpacing: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact = "紧凑"
    case standard = "标准"
    case relaxed = "宽松"
    var id: Self { self }

    var title: String {
        switch self {
        case .compact: L10n.text("紧凑")
        case .standard: L10n.text("标准")
        case .relaxed: L10n.text("宽松")
        }
    }

    var sectionGap: CGFloat {
        switch self {
        case .compact: 6
        case .standard: 9
        case .relaxed: 13
        }
    }

    var iconGap: CGFloat {
        switch self {
        case .compact: 3
        case .standard: 4
        case .relaxed: 5
        }
    }

    var pairGap: CGFloat {
        switch self {
        case .compact: 4
        case .standard: 6
        case .relaxed: 8
        }
    }
}

nonisolated enum StatusHeadline: Equatable, Sendable {
    case none
    case text(String, width: CGFloat)
    case single(icon: StatusIcon?, row: StatusRow, textWidth: CGFloat)
    case stacked(icon: StatusIcon?, top: StatusRow, bottom: StatusRow, labelWidth: CGFloat, valueWidth: CGFloat)

    var isEmpty: Bool {
        if case .none = self { return true }
        return false
    }

    func width(for spacing: MenuSpacing) -> CGFloat {
        switch self {
        case .none:
            return 0
        case .text(_, let width):
            return width
        case .single(let icon, _, let textWidth):
            return (icon == nil ? 0 : StatusLayout.providerIcon + spacing.iconGap) + textWidth
        case .stacked(let icon, _, _, let labelWidth, let valueWidth):
            let iconWidth = icon == nil ? 0 : StatusLayout.providerIcon + spacing.iconGap
            let gap = labelWidth > 0 ? spacing.pairGap : 0
            return iconWidth + labelWidth + gap + valueWidth
        }
    }

    var description: String {
        func speak(_ row: StatusRow) -> String {
            row.label.isEmpty ? row.value : "\(row.label) \(row.value)"
        }
        switch self {
        case .none: return ""
        case .text(let value, _): return value
        case .single(_, let row, _): return speak(row)
        case .stacked(_, let top, let bottom, _, _): return L10n.joinClauses([speak(top), speak(bottom)])
        }
    }
}

nonisolated enum MenuMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case account = "服务额度"
    case tokens = "今日 Token"
    case cost = "今日估算费用"
    case off = "不显示用量"
    var id: Self { self }

    var fallbackWidth: CGFloat {
        switch self {
        case .account: 56
        case .tokens: 78
        case .cost: 88
        case .off: 0
        }
    }
}

nonisolated struct MonitorPreferences: Codable, Equatable, Sendable {
    static let key = "monitor.v1"
    var enabled = true
    var menuMode = MenuMode.account
    var menuAccountID: String? = "codex"
    var showMenuIcon = false
    var menuSpacing = MenuSpacing.standard
    var iconOnly = false
    var compact = false
    var showInDock = false
    var bar: [SystemMetric] = [.network]
    var panel: [SystemMetric] = [.cpu, .memory, .network]

    var activeMenuAccountID: String? {
        menuMode == .account ? menuAccountID : nil
    }

    mutating func setMenuAccount(_ id: String?) {
        if let id {
            menuMode = .account
            menuAccountID = id
        } else {
            menuMode = .off
            menuAccountID = nil
        }
    }

    mutating func setMenuMode(_ mode: MenuMode, accountID: String? = nil) {
        menuMode = mode
        menuAccountID = mode == .account ? (accountID ?? menuAccountID) : nil
    }

    static func load(_ defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey: key), var saved = try? JSONDecoder().decode(Self.self, from: data) {
            saved.bar = saved.bar.uniquedMetrics
            saved.panel = saved.panel.uniquedMetrics
            return saved
        }
        var result = Self()
        if let old = defaults.string(forKey: "menuMode") {
            switch old {
            case "Codex 每周剩余":
                result.menuMode = .account
                result.menuAccountID = "codex"
            case "今日 Token":
                result.menuMode = .tokens
                result.menuAccountID = nil
                result.bar = []
            case "今日估算费用":
                result.menuMode = .cost
                result.menuAccountID = nil
                result.bar = []
            case "最低剩余额度":
                result.menuMode = .off
                result.menuAccountID = nil
                result.bar = []
            case "不显示用量":
                result.menuMode = .off
                result.menuAccountID = nil
                result.bar = []
            case "仅图标":
                result.menuMode = .account
                result.menuAccountID = "codex"
                result.iconOnly = true
                result.bar = []
            default:
                result.menuMode = .account
                result.menuAccountID = "codex"
            }
        }
        return result
    }

    mutating func restoreBar(defaultAccountID: String? = "codex") {
        enabled = true
        setMenuAccount(defaultAccountID)
        showMenuIcon = false
        menuSpacing = .standard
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

nonisolated extension MonitorPreferences {
    private enum CodingKeys: String, CodingKey {
        case enabled, menuMode, menuAccountID, showMenuIcon, menuSpacing, iconOnly, compact, showInDock, bar, panel
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let rawMode = try container.decodeIfPresent(String.self, forKey: .menuMode)
        let savedAccountID = try container.decodeIfPresent(String.self, forKey: .menuAccountID)
        switch rawMode {
        case nil, "Codex 每周剩余":
            menuMode = .account
            menuAccountID = "codex"
        case "服务额度":
            menuMode = savedAccountID == nil ? .off : .account
            menuAccountID = savedAccountID
        case "今日 Token":
            menuMode = .tokens
            menuAccountID = nil
        case "今日估算费用":
            menuMode = .cost
            menuAccountID = nil
        case "最低剩余额度", "不显示用量":
            menuMode = .off
            menuAccountID = nil
        default:
            menuMode = .account
            menuAccountID = savedAccountID ?? "codex"
        }
        showMenuIcon = try container.decodeIfPresent(Bool.self, forKey: .showMenuIcon) ?? false
        menuSpacing = try container.decodeIfPresent(MenuSpacing.self, forKey: .menuSpacing) ?? .standard
        iconOnly = try container.decodeIfPresent(Bool.self, forKey: .iconOnly) ?? false
        compact = try container.decodeIfPresent(Bool.self, forKey: .compact) ?? false
        showInDock = try container.decodeIfPresent(Bool.self, forKey: .showInDock) ?? false
        bar = try container.decodeIfPresent([SystemMetric].self, forKey: .bar) ?? [.network]
        panel = try container.decodeIfPresent([SystemMetric].self, forKey: .panel) ?? [.cpu, .memory, .network]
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

    var title: String {
        switch self {
        case .offline: L10n.text("未连接网络")
        case .recovering: L10n.text("正在恢复网速读数")
        }
    }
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
    var headlineWidth: CGFloat
    var metrics: [SystemMetric]
    var shortUnits: Bool
    var spacing: MenuSpacing
    static let cat: CGFloat = 20
    static let providerIcon: CGFloat = 13
    static let padding: CGFloat = 8

    // Only the camera housing imposes a known boundary. A stale window on
    // another display (including one above this screen) is not a width limit.
    static func availableWidth(frame: CGRect, topRight: CGRect?) -> CGFloat {
        guard let topRight, frame.width > 0, frame.height > 0,
            frame.maxY > topRight.minY, frame.minY < topRight.maxY,
            frame.maxX > topRight.minX, frame.maxX <= topRight.maxX + 1
        else { return .infinity }
        return frame.maxX - topRight.minX - 6
    }

    init(_ settings: MonitorPreferences, available: CGFloat = .infinity, headline: StatusHeadline? = nil) {
        spacing = settings.menuSpacing
        func resolvedWidth(_ tier: MenuSpacing) -> CGFloat {
            settings.iconOnly ? 0 : (headline?.width(for: tier) ?? settings.menuMode.fallbackWidth)
        }
        let targetWidth = resolvedWidth(spacing)
        mode = targetWidth > 0 ? settings.menuMode : .off
        headlineWidth = mode == .off ? 0 : targetWidth
        metrics = settings.enabled && !settings.iconOnly ? settings.bar : []
        shortUnits = settings.compact
        if width + Self.padding > available && spacing != .compact {
            spacing = .compact
            headlineWidth = mode == .off ? 0 : resolvedWidth(.compact)
        }
        if width + Self.padding > available { shortUnits = true }
        while !metrics.isEmpty && width + Self.padding > available { metrics.removeLast() }
        if width + Self.padding > available {
            mode = .off
            headlineWidth = 0
        }
    }

    var width: CGFloat {
        let gap = spacing.sectionGap
        let label = mode == .off || headlineWidth <= 0 ? 0 : gap + headlineWidth
        return Self.cat + label + metrics.reduce(0) { $0 + gap + width(for: $1) }
    }

    func width(for metric: SystemMetric) -> CGFloat {
        switch metric {
        case .cpu: 36
        case .memory: 58
        case .network: shortUnits ? 51 : 62
        }
    }
}
