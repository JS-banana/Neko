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

    /// Locale aligned with the app's active localization rather than the host region alone.
    static var locale: Locale {
        #if DEBUG || NEKO_TESTING
            if let testLocale { return testLocale }
        #endif
        if isChinese { return Locale(identifier: "zh_Hans") }
        let current = Locale.current
        if current.language.languageCode?.identifier == "en" { return current }
        return Locale(identifier: "en_US")
    }

    private static var activeBundle: Bundle {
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

    static func windowName(_ raw: String) -> String {
        if isChinese { return raw }
        if let separator = raw.range(of: " · ") {
            let group = String(raw[..<separator.lowerBound])
            let period = String(raw[separator.upperBound...])
            return "\(group) · \(englishPeriod(period))"
        }
        return englishPeriod(raw)
    }

    private static func englishPeriod(_ raw: String) -> String {
        switch raw {
        case "当前周期": return "Current Window"
        case "5 小时": return "5-hour"
        case "每周": return "Weekly"
        case "每月": return "Monthly"
        case "消费上限": return "Spending Limit"
        case "Opus 每周": return "Opus Weekly"
        case "Sonnet 每周": return "Sonnet Weekly"
        case "OAuth 应用每周": return "OAuth Apps Weekly"
        default:
            if raw.hasSuffix(" 秒"), let count = Int(raw.dropLast(2)) { return "\(count)-sec" }
            if raw.hasSuffix(" 分钟"), let count = Int(raw.dropLast(3)) { return "\(count)-min" }
            if raw.hasSuffix(" 小时"), let count = Int(raw.dropLast(3)) { return "\(count)-hour" }
            if raw.hasSuffix(" 天"), let count = Int(raw.dropLast(2)) { return "\(count)-day" }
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
