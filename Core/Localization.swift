import Foundation

nonisolated enum L10n {
    private final class BundleToken {}

    /// Resolves `Neko.app` at runtime and `NekoTests.xctest` in hostless unit tests.
    static let bundle: Bundle = Bundle(for: BundleToken.self)

    #if DEBUG || NEKO_TESTING
        @TaskLocal static var testLocale: Locale?
    #endif

    static var language: String {
        #if DEBUG || NEKO_TESTING
            if let testLocale {
                return testLocale.identifier.hasPrefix("zh") ? "zh-Hans" : "en"
            }
        #endif
        return bundle.preferredLocalizations.first ?? "en"
    }

    static var isChinese: Bool {
        language.hasPrefix("zh")
    }

    /// Locale aligned with the app's active localization while keeping compatible host region settings.
    static var locale: Locale {
        #if DEBUG || NEKO_TESTING
            if let testLocale { return testLocale }
        #endif
        return resolvedLocale(isChinese: isChinese, host: .current)
    }

    static func resolvedLocale(isChinese: Bool, host: Locale) -> Locale {
        var components = Locale.Components(locale: host)
        if isChinese {
            let probe = Locale(identifier: "zh_Hans_\(host.region?.identifier ?? "CN")")
            let region = probe.decimalSeparator == "." ? (host.region ?? .chinaMainland) : .chinaMainland
            components.languageComponents = Locale.Language.Components(
                languageCode: .chinese, script: .hanSimplified, region: region)
        } else {
            let probe = Locale(identifier: "en_\(host.region?.identifier ?? "US")")
            let region = probe.decimalSeparator == "." ? (host.region ?? .unitedStates) : .unitedStates
            components.languageComponents = Locale.Language.Components(
                languageCode: .english, script: nil, region: region)
        }
        return Locale(components: components)
    }

    static var activeBundle: Bundle {
        #if DEBUG || NEKO_TESTING
            if let testLocale {
                let code = testLocale.identifier.hasPrefix("zh") ? "zh-Hans" : "en"
                if let path = bundle.path(forResource: code, ofType: "lproj"),
                    let localized = Bundle(path: path)
                {
                    return localized
                }
            }
        #endif
        return bundle
    }

    static func text(_ key: String.LocalizationValue, comment: StaticString = "") -> String {
        String(localized: key, bundle: activeBundle, locale: locale, comment: comment)
    }

    static func list(_ items: [String]) -> String {
        guard !items.isEmpty else { return "" }
        if isChinese { return items.joined(separator: "、") }
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: items) ?? items.joined(separator: ", ")
    }

    static func joinClauses(_ items: [String]) -> String {
        items.filter { !$0.isEmpty }.joined(separator: isChinese ? "，" : ", ")
    }

    static func formatTokens(_ value: Int, numberLocale: Locale? = nil) -> String {
        let numLocale = numberLocale ?? locale
        if isChinese {
            if value < 10_000 { return value.formatted(.number.locale(numLocale)) }
            let divisor = value >= 100_000_000 ? 100_000_000.0 : 10_000.0
            let amount = Double(value) / divisor
            let text = amount.formatted(
                .number.locale(numLocale).precision(.fractionLength(0...(amount >= 100 ? 1 : 2))))
            return text + (divisor == 10_000 ? "万" : "亿")
        }
        if value < 1_000 { return value.formatted(.number.locale(numLocale)) }
        let divisor: Double
        let suffix: String
        if value >= 1_000_000_000 {
            divisor = 1_000_000_000.0
            suffix = "B"
        } else if value >= 1_000_000 {
            divisor = 1_000_000.0
            suffix = "M"
        } else {
            divisor = 1_000.0
            suffix = "K"
        }
        let amount = Double(value) / divisor
        let text = amount.formatted(.number.locale(numLocale).precision(.fractionLength(0...(amount >= 100 ? 1 : 2))))
        return text + suffix
    }

    static func modelName(_ raw: String) -> String {
        raw == "未知模型" ? text("未知模型") : raw
    }

    static var shortMemoryLabel: String {
        String(
            localized: "status.memory.short", defaultValue: "内存",
            bundle: activeBundle, locale: locale,
            comment: "Compact 3-letter menu bar memory label")
    }

    static func windowName(_ raw: String) -> String {
        if let separator = raw.range(of: " · ") {
            let group = String(raw[..<separator.lowerBound])
            let period = String(raw[separator.upperBound...])
            return "\(group) · \(localizedPeriod(period))"
        }
        return localizedPeriod(raw)
    }

    private static func localizedPeriod(_ raw: String) -> String {
        switch raw {
        case "当前周期":
            return text("当前周期", comment: "Quota window: current billing or usage period")
        case "5 小时":
            return text("5 小时", comment: "Quota window: 5-hour rolling window")
        case "每周":
            return text("每周", comment: "Quota window: weekly period")
        case "每月":
            return text("每月", comment: "Quota window: monthly period")
        case "消费上限":
            return text("消费上限", comment: "Quota window: spending limit")
        case "Opus 每周":
            return text("Opus 每周", comment: "Quota window: Claude Opus weekly period")
        case "Sonnet 每周":
            return text("Sonnet 每周", comment: "Quota window: Claude Sonnet weekly period")
        case "OAuth 应用每周":
            return text("OAuth 应用每周", comment: "Quota window: OAuth apps weekly period")
        default:
            if raw.hasSuffix(" 秒"), let count = Int(raw.dropLast(2)) {
                return String(
                    localized: "quota.window.seconds", defaultValue: "\(count) 秒",
                    bundle: activeBundle, locale: locale,
                    comment: "Quota window duration in seconds")
            }
            if raw.hasSuffix(" 分钟"), let count = Int(raw.dropLast(3)) {
                return String(
                    localized: "quota.window.minutes", defaultValue: "\(count) 分钟",
                    bundle: activeBundle, locale: locale,
                    comment: "Quota window duration in minutes")
            }
            if raw.hasSuffix(" 小时"), let count = Int(raw.dropLast(3)) {
                return String(
                    localized: "quota.window.hours", defaultValue: "\(count) 小时",
                    bundle: activeBundle, locale: locale,
                    comment: "Quota window duration in hours")
            }
            if raw.hasSuffix(" 天"), let count = Int(raw.dropLast(2)) {
                return String(
                    localized: "quota.window.days", defaultValue: "\(count) 天",
                    bundle: activeBundle, locale: locale,
                    comment: "Quota window duration in days")
            }
            return raw
        }
    }

    static func quotaSource(_ raw: String) -> String {
        switch raw {
        case "本机会话": return text("本机会话")
        case "Claude Code 状态栏": return text("Claude Code 状态栏")
        case "agy 状态栏": return text("agy 状态栏")
        case "Claude HUD · 外部用量": return text("Claude HUD · 外部用量")
        case "Claude HUD · 订阅": return text("Claude HUD · 订阅")
        case "Codex · 主动查询": return text("Codex · 主动查询")
        default: return raw
        }
    }
}

nonisolated enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    var id: Self { self }

    var title: String {
        switch self {
        case .system: L10n.text("跟随系统")
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }

    static let defaultsKey = "AppleLanguages"

    static func current(domain: String? = Bundle.main.bundleIdentifier, defaults: UserDefaults = .standard) -> Self {
        let stored: [String]?
        if let domain {
            stored = defaults.persistentDomain(forName: domain)?[defaultsKey] as? [String]
        } else {
            stored = defaults.stringArray(forKey: defaultsKey)
        }
        return from(languages: stored)
    }

    static func from(languages: [String]?) -> Self {
        guard let first = languages?.first?.lowercased() else { return .system }
        if first.hasPrefix("en") { return .english }
        if first.hasPrefix("zh") { return .simplifiedChinese }
        return .system
    }

    func apply(to defaults: UserDefaults = .standard) {
        switch self {
        case .system:
            defaults.removeObject(forKey: Self.defaultsKey)
        case .english:
            defaults.set(["en"], forKey: Self.defaultsKey)
        case .simplifiedChinese:
            defaults.set(["zh-Hans"], forKey: Self.defaultsKey)
        }
    }

    func requiresRestart(
        activeLanguage: String = L10n.language,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> Bool {
        let target: String
        switch self {
        case .english:
            target = "en"
        case .simplifiedChinese:
            target = "zh-Hans"
        case .system:
            target =
                Bundle.preferredLocalizations(from: ["en", "zh-Hans"], forPreferences: preferredLanguages).first
                ?? "en"
        }
        return target.hasPrefix("zh") != activeLanguage.hasPrefix("zh")
    }
}
