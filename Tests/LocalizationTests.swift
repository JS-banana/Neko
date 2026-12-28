import Foundation
import Testing

struct LocalizationTests {
    @Test("Core bundle resolves both English and Simplified Chinese tables with plurals")
    func coreStringsAndPlurals() {
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            #expect(L10n.language == "en")
            #expect(!L10n.isChinese)
            #expect(Period.today.title == "Today")
            #expect(Period.week.title == "7 Days")
            #expect(Period.all.title == "All Time")
            #expect(Metric.tokens.title == "Tokens")
            #expect(Metric.cost.title == "Cost")
            #expect(MenuSpacing.compact.title == "Compact")
            #expect(MenuSpacing.standard.title == "Standard")
            #expect(MenuSpacing.relaxed.title == "Relaxed")
            #expect(QuotaStyle.bars.title == "Bars")
            #expect(QuotaStyle.ring.title == "Ring")
            #expect(QuotaStyle.number.title == "Number")
            #expect(Provider.bigModel.title == "GLM · Balance")
            #expect(Provider.compatible.title == "Compatible Endpoint")
            #expect(PricingCatalog.Rejection.source.message == "Missing source rates")
            #expect(CodexAccount.Failure.missing.localizedDescription.contains("Codex"))
            #expect(QuotaError.unauthorized.localizedDescription.contains("API key"))
            #expect(L10n.modelName("未知模型") == "Unknown model")
            #expect(L10n.modelName("gpt-6.3-astra") == "gpt-6.3-astra")
            #expect(L10n.text("内存") == "Memory")
            #expect(L10n.shortMemoryLabel == "RAM")
            // Plurals
            #expect(L10n.text("\(1) 天") == "1 day")
            #expect(L10n.text("\(3) 天") == "3 days")
            #expect(L10n.text("\(1) 个文件") == "1 file")
            #expect(L10n.text("\(5) 个文件") == "5 files")
            #expect(L10n.text("每 \(1) 分钟") == "Every minute")
            #expect(L10n.text("每 \(5) 分钟") == "Every 5 minutes")
            #expect(L10n.text("另有 \(1) 个模型") == "1 more model")
            #expect(L10n.text("另有 \(4) 个模型") == "4 more models")
            #expect(L10n.text("\(1) 分钟后重置") == "Resets in 1 min")
            #expect(L10n.text("\(12) 分钟后重置") == "Resets in 12 mins")
            // Lists & clauses
            #expect(L10n.list(["Claude Code", "Codex"]) == "Claude Code and Codex")
            #expect(L10n.joinClauses(["CPU 12%", "RAM 16 GB"]) == "CPU 12%, RAM 16 GB")
        }

        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            #expect(L10n.language == "zh-Hans")
            #expect(L10n.isChinese)
            #expect(Period.today.title == "今天")
            #expect(Metric.cost.title == "费用")
            #expect(MenuSpacing.compact.title == "紧凑")
            #expect(L10n.modelName("未知模型") == "未知模型")
            #expect(L10n.text("内存") == "内存")
            #expect(L10n.shortMemoryLabel == "内存")
            #expect(L10n.list(["Claude Code", "Codex"]) == "Claude Code、Codex")
            #expect(L10n.joinClauses(["CPU 12%", "内存 16 GB"]) == "CPU 12%，内存 16 GB")
        }
    }

    @Test("Compact token formatting adapts to English K/M/B and Chinese 万/亿")
    func compactTokenFormatting() {
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            #expect(L10n.formatTokens(0) == "0")
            #expect(L10n.formatTokens(850) == "850")
            #expect(L10n.formatTokens(1_700) == "1.7K")
            #expect(L10n.formatTokens(125_000) == "125K")
            #expect(L10n.formatTokens(999_949) == "999.9K")
            #expect(L10n.formatTokens(999_950) == "1M")
            #expect(L10n.formatTokens(1_250_000) == "1.25M")
            #expect(L10n.formatTokens(999_949_999) == "999.9M")
            #expect(L10n.formatTokens(999_950_000) == "1B")
            #expect(L10n.formatTokens(2_320_000_000) == "2.32B")
        }
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            #expect(L10n.formatTokens(1_700) == "1,700")
            #expect(L10n.formatTokens(125_000) == "12.5万")
            #expect(L10n.formatTokens(99_999_499) == "9,999.9万")
            #expect(L10n.formatTokens(99_999_500) == "1亿")
            #expect(L10n.formatTokens(2_320_000_000) == "23.2亿")
        }
    }

    @Test("Quota windows keep canonical IDs across languages while localizing display labels")
    func quotaWindowCanonicalIdentity() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let limits: [String: Any] = [
            "five_hour": ["used_percentage": 20],
            "seven_day": ["used_percentage": 45],
            "seven_day_opus": ["used_percentage": 10],
            "seven_day_oauth_apps": ["used_percentage": 5],
            "spend_limit": ["used_percentage": 30],
        ]
        let snapshot = try #require(
            SnapshotReader.parse(
                limits, id: "claude", title: "Claude Code", source: "Claude Code 状态栏", fallbackDate: now)
        )
        let idsBefore = snapshot.windows.map(\.id)
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            #expect(snapshot.windows.map(\.id) == idsBefore)
            #expect(snapshot.displaySource == "Claude Code status line")
            #expect(
                snapshot.windows.map(\.displayName)
                    == ["5-hour", "Weekly", "Spending Limit", "Opus Weekly", "OAuth Apps Weekly"])
            #expect(L10n.windowName("Gemini · 5 小时") == "Gemini · 5-hour")
            #expect(L10n.windowName("Claude / GPT · 每周") == "Claude / GPT · Weekly")
            #expect(L10n.windowName("MCP · 每月") == "MCP · Monthly")
            #expect(L10n.windowName("3 小时") == "3-hour")
            #expect(L10n.windowName("7 天") == "7-day")
        }
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            #expect(snapshot.windows.map(\.id) == idsBefore)
            #expect(snapshot.displaySource == "Claude Code 状态栏")
            #expect(snapshot.windows.map(\.displayName) == ["5 小时", "每周", "消费上限", "Opus 每周", "OAuth 应用每周"])
        }
    }

    @Test("UsageSelection backTitle localizes cleanly")
    func usageSelectionBackTitle() {
        var selection = UsageSelection()
        let today = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        selection.selectPeriod(.week)
        selection.selectDay(today)
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            #expect(selection.backTitle == "Back to 7 Days")
        }
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            #expect(selection.backTitle == "返回 7 天")
        }
        selection.openActivityDay(today)
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            #expect(selection.backTitle == "Back to Activity")
        }
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            #expect(selection.backTitle == "返回年度活动")
        }
    }

    @Test("English share receipt formats copy, plurals, unknown model, and cost privacy cleanly")
    func englishShareReceipt() {
        let today = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        var snapshot = Snapshot(scannedAt: today)
        snapshot.days = [
            DailyUsage(
                day: today, agent: .codex, model: "gpt-6.3-astra",
                usage: Usage(
                    tokens: Tokens(input: 1_000_000, output: 250_000, read: 500_000, write: 100_000),
                    requests: 12, cost: 4.25, pricing: Pricing(explained: 12))),
            DailyUsage(
                day: today, agent: .pi, model: "未知模型",
                usage: Usage(tokens: Tokens(input: 500, output: 100), requests: 1, unpriced: 1)),
        ]
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            let source = ShareSource(snapshot: snapshot, selection: UsageSelection(), now: today)
            #expect(source.subtitle.hasSuffix("All Tools"))
            let costReceipt = ShareReceipt(source: source, options: ShareOptions(metric: .cost))
            #expect(costReceipt.heading == "Today's AI Usage Receipt")
            #expect(costReceipt.heroEyebrow == "Known Cost")
            #expect(costReceipt.heroValue == "$4.25")
            #expect(costReceipt.kpiRows.first(where: { $0.label == "Streak" })?.value == "1 day")
            #expect(costReceipt.pricingNotice == "* Known costs only; 1 request has no pricing.")
            #expect(costReceipt.groups.flatMap(\.models).contains { $0.label == "Unknown model" })
            #expect(costReceipt.plainTextSummary().contains("Tool / Model (Cost)"))
            #expect(!costReceipt.plainTextSummary().contains("未知模型"))

            let privateReceipt = ShareReceipt(
                source: source, options: ShareOptions(metric: .cost, hideCost: true, hideModels: true))
            let text = privateReceipt.plainTextSummary()
            #expect(privateReceipt.heroEyebrow == "Total Tokens")
            #expect(privateReceipt.heroValue == "1.85M")
            #expect(!text.contains("$"))
            #expect(!text.contains("Cost"))
            #expect(!text.contains("unpriced"))
            #expect(!text.contains("gpt-6.3-astra"))
        }
    }

    @Test("AppLanguage persists per-app AppleLanguages cleanly and computes restart need")
    func appLanguagePersistence() throws {
        let suite = "io.github.js-banana.neko.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(AppLanguage.current(domain: suite, defaults: defaults) == .system)
        AppLanguage.english.apply(to: defaults)
        #expect(AppLanguage.current(domain: suite, defaults: defaults) == .english)
        AppLanguage.simplifiedChinese.apply(to: defaults)
        #expect(AppLanguage.current(domain: suite, defaults: defaults) == .simplifiedChinese)
        AppLanguage.system.apply(to: defaults)
        #expect(AppLanguage.current(domain: suite, defaults: defaults) == .system)

        #expect(AppLanguage.english.requiresRestart(activeLanguage: "zh-Hans", preferredLanguages: ["zh-Hans-CN"]))
        #expect(!AppLanguage.english.requiresRestart(activeLanguage: "en", preferredLanguages: ["zh-Hans-CN"]))
        #expect(
            !AppLanguage.simplifiedChinese.requiresRestart(
                activeLanguage: "zh-Hans", preferredLanguages: ["zh-Hans-CN"]))
        #expect(AppLanguage.system.requiresRestart(activeLanguage: "en", preferredLanguages: ["zh-Hans-CN"]))
        #expect(!AppLanguage.system.requiresRestart(activeLanguage: "en", preferredLanguages: ["en-US"]))
        #expect(!AppLanguage.system.requiresRestart(activeLanguage: "en", preferredLanguages: ["ja-JP"]))
    }

    @Test("MenuSpacing persists canonical Chinese raw values regardless of active locale")
    func menuSpacingPersistenceStable() throws {
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            let encoded = try? JSONEncoder().encode(MenuSpacing.relaxed)
            #expect(encoded.flatMap { String(data: $0, encoding: .utf8) } == "\"宽松\"")
            #expect(MenuSpacing.relaxed.title == "Relaxed")
        }
    }

    @Test("Default API account names stay localized across language switches while custom aliases persist")
    func apiAccountDefaultNamesAcrossLanguages() {
        let glmFromZH = APIAccount(provider: .bigModel, name: "GLM · 账户余额")
        let compatibleFromZH = APIAccount(provider: .compatible, name: "兼容用量接口", customURL: "https://example.com/u")
        let compatibleFromEN = APIAccount(
            provider: .compatible, name: "Compatible Endpoint", customURL: "https://example.com/u")
        let custom = APIAccount(provider: .bigModel, name: "Work GLM")

        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            let glmConn = Connection(id: glmFromZH.id, api: glmFromZH, options: .init())
            let compatConn = Connection(id: compatibleFromZH.id, api: compatibleFromZH, options: .init())
            let customConn = Connection(id: custom.id, api: custom, options: .init())
            #expect(glmConn.alias == nil)
            #expect(glmConn.title == "GLM")
            #expect(compatConn.alias == nil)
            #expect(compatConn.title == "Compatible Endpoint")
            #expect(customConn.alias == "Work GLM")
            #expect(customConn.title == "Work GLM")
        }
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            let compatConn = Connection(id: compatibleFromEN.id, api: compatibleFromEN, options: .init())
            #expect(compatConn.alias == nil)
            #expect(compatConn.title == "兼容用量接口")
        }

        // Service picker labels have never been auto-saved as API account names.
        for language in ["en", "zh-Hans"] {
            L10n.$testLocale.withValue(Locale(identifier: language)) {
                for name in ["兼容接口", "Compatible API"] {
                    let api = APIAccount(provider: .compatible, name: name, customURL: "https://example.com/u")
                    #expect(!api.provider.isDefaultName(name))
                    #expect(Connection(id: api.id, api: api, options: .init()).title == name)
                }
            }
        }

        // An explicit options.alias must not be hidden even if it matches a default provider label.
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            var opts = AccountOptions()
            opts.alias = "GLM · Balance"
            let explicitAliasConn = Connection(id: glmFromZH.id, api: glmFromZH, options: opts)
            #expect(explicitAliasConn.alias == "GLM · Balance")
            #expect(explicitAliasConn.title == "GLM · Balance")
        }
    }

    @MainActor
    @Test("Editing an API account after switching language preserves an explicit custom alias")
    func crossLanguageAPIAccountEditPreservesAlias() async throws {
        actor MemoryClient: APIAccountClient {
            func save(_ key: String, for account: APIAccount) throws {}
            func update(_ old: APIAccount, to account: APIAccount, key: String) throws {}
            func remove(_ account: APIAccount) throws {}
            func copyKey(for account: APIAccount, from oldBundleID: String) throws {}
            func matches(_ secret: String, account: APIAccount) throws -> Bool { false }
            func query(_ account: APIAccount, background: Bool) async throws -> Quota { throw QuotaError.schema }
        }

        let suite = "io.github.js-banana.neko.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let accounts = Accounts(client: MemoryClient(), defaults: defaults)
        let created = APIAccount(provider: .bigModel, name: "GLM · 账户余额")
        try await accounts.save(created, key: "secret-key")
        accounts.display[created.id].alias = "Work Account"

        // Re-save with the English default name for the same provider (as happens across a language switch).
        var edited = created
        edited.name = "GLM · Balance"
        try await accounts.save(edited, key: "", replacing: created)
        #expect(accounts.display[created.id].alias == "Work Account")

        // Reload from persisted defaults and verify alias survives.
        let reloaded = Accounts(client: MemoryClient(), defaults: defaults)
        #expect(reloaded.display[created.id].alias == "Work Account")

        // An actual custom rename in APIEditor still clears the old alias.
        var renamed = edited
        renamed.name = "Team GLM"
        try await reloaded.save(renamed, key: "", replacing: edited)
        #expect(reloaded.display[created.id].alias == nil)
    }

    @Test("ShareReceipt freezes localized summary strings and keeps distinct model IDs")
    func shareReceiptFrozenSummaryAndDistinctModelIDs() {
        let today = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        var snapshot = Snapshot(scannedAt: today)
        // Coexisting unnamed model ("未知模型") and literal "Unknown model" plus folded agents & models
        snapshot.days = [
            DailyUsage(
                day: today, agent: .codex, model: "未知模型",
                usage: Usage(tokens: Tokens(input: 5000), requests: 5, cost: 2.0, pricing: Pricing(explained: 5))),
            DailyUsage(
                day: today, agent: .codex, model: "Unknown model",
                usage: Usage(tokens: Tokens(input: 4000), requests: 4, cost: 1.5, pricing: Pricing(explained: 4))),
            DailyUsage(
                day: today, agent: .codex, model: "gpt-6.3-astra",
                usage: Usage(tokens: Tokens(input: 3000), requests: 3, cost: 1.0, pricing: Pricing(explained: 3))),
        ]
        for (i, agent) in [Agent.claude, .agy, .pi, .dsh, .kimi].enumerated() {
            snapshot.days.append(
                DailyUsage(
                    day: today, agent: agent, model: "m-\(i)",
                    usage: Usage(
                        tokens: Tokens(input: 2000 - i * 100), requests: 2, cost: Double(5 - i) * 0.1,
                        pricing: Pricing(explained: 2))))
        }

        let zhReceipt = L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            ShareReceipt(
                source: ShareSource(snapshot: snapshot, selection: UsageSelection(), now: today),
                options: ShareOptions(metric: .tokens))
        }
        let enReceipt = L10n.$testLocale.withValue(Locale(identifier: "en")) {
            ShareReceipt(
                source: ShareSource(snapshot: snapshot, selection: UsageSelection(), now: today),
                options: ShareOptions(metric: .tokens))
        }

        // Model IDs stay distinct even when display labels collide in English.
        let codexEN = enReceipt.groups.first { $0.agent == .codex }
        #expect(codexEN?.models.map(\.label) == ["Unknown model", "Unknown model"])
        #expect(Set(codexEN?.models.map(\.id) ?? []).count == 2)

        // Calling plainTextSummary() inside the opposite locale must keep the frozen language!
        let zhTextInEN = L10n.$testLocale.withValue(Locale(identifier: "en")) { zhReceipt.plainTextSummary() }
        #expect(zhTextInEN.contains("客户端 / 模型（Token）"))
        #expect(zhTextInEN.contains("另有 1 个模型"))
        #expect(zhTextInEN.contains("另有 1 个客户端"))

        let enTextInZH = L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) { enReceipt.plainTextSummary() }
        #expect(enTextInZH.contains("Tool / Model (Tokens)"))
        #expect(enTextInZH.contains("1 more model"))
        #expect(enTextInZH.contains("1 more tool"))
    }

    @Test("resolvedLocale preserves compatible host region and weekday overrides while keeping dot decimals")
    func resolvedLocalePreservesCompatibleHostPreferences() {
        let sample = Date(timeIntervalSince1970: 1_800_000_000)

        let ukEnglish = L10n.resolvedLocale(isChinese: false, host: Locale(identifier: "zh_GB"))
        #expect(ukEnglish.language.languageCode?.identifier == "en")
        #expect(ukEnglish.region?.identifier == "GB")
        #expect(ukEnglish.firstDayOfWeek == .monday)
        let style = Date.FormatStyle(locale: ukEnglish, timeZone: .gmt).month(.abbreviated).day()
        #expect(sample.formatted(style) == "15 Jan")

        let customMonday = L10n.resolvedLocale(
            isChinese: false, host: Locale(identifier: "zh_Hans_CN@calendar=gregorian;fw=mon"))
        #expect(customMonday.firstDayOfWeek == .monday)

        let commaRegion = L10n.resolvedLocale(isChinese: false, host: Locale(identifier: "de_DE"))
        #expect((1234.56).formatted(.number.locale(commaRegion).precision(.fractionLength(2))) == "1,234.56")

        let commaRegionZH = L10n.resolvedLocale(isChinese: true, host: Locale(identifier: "de_DE"))
        #expect(commaRegionZH.language.languageCode?.identifier == "zh")
        #expect((1234.56).formatted(.number.locale(commaRegionZH).precision(.fractionLength(2))) == "1,234.56")
    }
}
