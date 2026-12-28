import CryptoKit
import Foundation

nonisolated struct RemoteRate: Codable, Equatable, Sendable {
    nonisolated struct TimeRule: Codable, Equatable, Sendable {
        let weekdays: [Int]  // Calendar weekday: 1 = Sunday ... 7 = Saturday
        let startHHMM: Int
        let endHHMM: Int
        let rate: RateCard
    }

    let base: RateCard
    let tiers: [Int: RateCard]
    let schedule: [TimeRule]

    init(base: RateCard, tiers: [Int: RateCard] = [:], schedule: [TimeRule] = []) {
        self.base = base
        self.tiers = tiers
        self.schedule = schedule
    }

    func resolve(prompt: Int, at date: Date) -> RateCard {
        rule("", prompt: prompt, at: date, source: .builtin).rate
    }

    func rule(_ key: String, prompt: Int, at date: Date, source: RateCard.Rule.Source) -> RateCard.Rule {
        if !schedule.isEmpty {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = .gmt
            let weekday = utc.component(.weekday, from: date)
            let hhmm = utc.component(.hour, from: date) * 100 + utc.component(.minute, from: date)
            for rule in schedule where rule.weekdays.contains(weekday) {
                let matches =
                    rule.startHHMM <= rule.endHHMM
                    ? (hhmm >= rule.startHHMM && hhmm < rule.endHHMM)
                    : (hhmm >= rule.startHHMM || hhmm < rule.endHHMM)
                if matches { return RateCard.Rule(key: key, source: source, rate: rule.rate) }
            }
        }
        let limit = tiers.keys.lazy.filter { prompt > $0 }.max()
        return RateCard.Rule(key: key, source: source, rate: limit.flatMap { tiers[$0] } ?? base, above: limit)
    }

    func timeRates() -> (peak: RateCard, offPeak: RateCard)? {
        guard !schedule.isEmpty else { return nil }
        let rates = [base] + schedule.map(\.rate)
        guard let peak = rates.max(by: { $0.input < $1.input }),
            let offPeak = rates.min(by: { $0.input < $1.input }),
            peak != offPeak
        else { return nil }
        return (peak, offPeak)
    }
}

nonisolated struct PricingCatalog: Codable, Equatable, Sendable {
    // v3 did not retain which models each source actually returned.
    static let currentSchemaVersion = 4
    static let openRouterURL = URL(string: "https://openrouter.ai/api/v1/models")!
    static let modelsDevURL = URL(string: "https://models.dev/api.json")!
    static let canonicalModelsDevProviders = [
        "openai", "anthropic", "google", "deepseek", "moonshotai",
        "zai", "minimax", "tencent", "alibaba", "qwen",
    ]
    static let refreshInterval: TimeInterval = 6 * 3600

    let schemaVersion: Int
    let revision: String
    let fetchedAt: Date
    let routerModels: [String]
    let devModels: [String]
    let entries: [String: RemoteRate]

    enum Rejection: String, Error {
        case source = "来源报价缺失"
        case conflict = "同名报价冲突"
        case rules = "计价规则缺失"
        case invalid = "价目内容异常"

        var message: String {
            switch self {
            case .source: L10n.text("来源报价缺失")
            case .conflict: L10n.text("同名报价冲突")
            case .rules: L10n.text("计价规则缺失")
            case .invalid: L10n.text("价目内容异常")
            }
        }
    }

    // Pin both sides of a reviewed change. A nil replacement means delisting:
    // retain the last exact rate for previously indexed requests.
    struct ReviewedChange {
        let from: RemoteRate
        let to: RemoteRate?
    }

    private static let trailingSuffixes = [
        "[1m]", "-thinking", "-tiered-xhigh", "-tiered-high", "-tiered-medium",
        "-tiered-low", "-tiered-minimal", "-xhigh", "-high", "-medium", "-low",
        "-minimal", "-max", "-latest", "-preview",
    ]

    private static let aliases: [String: [String]] = [
        "gemini-4-helium": ["gemini-helium"],
        "gemini-helium": ["gemini-4-helium"],
        "k3": ["kimi-k3"],
        "k3-256k": ["kimi-k3"],
        "k3.1-pro": ["kimi-k3.1-pro"],
        "k3.1-pro-highspeed": ["kimi-k3.1-pro-highspeed"],
        "deepseek-flash": ["deepseek-v4-flash"],
        "hy4-preview": ["hy4"],
    ]

    static func normalizeKey(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let slash = name.lastIndex(of: "/") {
            name = String(name[name.index(after: slash)...])
        }
        if name.hasPrefix("antigravity-") {
            name.removeFirst("antigravity-".count)
        }
        if name.hasPrefix("claude-") {
            name = name.replacingOccurrences(of: ".", with: "-")
        }
        return name
    }

    private static func stripSuffixes(_ value: String) -> String {
        var result = value
        var changed = true
        while changed {
            changed = false
            if result == "gemini-flash-latest" { break }
            for suffix in trailingSuffixes where result.hasSuffix(suffix) {
                result.removeLast(suffix.count)
                changed = true
                break
            }
        }
        return result
    }

    private static func stripDateSuffix(_ value: String) -> String? {
        // -YYYY-MM-DD
        if value.count > 11 {
            let suffix = String(value.suffix(11))
            let parts = suffix.dropFirst().split(separator: "-", omittingEmptySubsequences: false)
            if suffix.hasPrefix("-"), parts.count == 3,
                parts[0].count == 4, parts[0].allSatisfy(\.isNumber),
                parts[1].count == 2, parts[1].allSatisfy(\.isNumber),
                parts[2].count == 2, parts[2].allSatisfy(\.isNumber)
            {
                return String(value.dropLast(11))
            }
        }
        // -YYYYMMDD
        if value.count > 9 {
            let suffix = String(value.suffix(9))
            let digits = suffix.dropFirst()
            if suffix.hasPrefix("-"), digits.count == 8, digits.allSatisfy(\.isNumber) {
                return String(value.dropLast(9))
            }
        }
        // -MMDD
        if value.count > 5 {
            let suffix = String(value.suffix(5))
            let digits = suffix.dropFirst()
            if suffix.hasPrefix("-"), digits.count == 4, digits.allSatisfy(\.isNumber),
                let month = Int(digits.prefix(2)), let day = Int(digits.suffix(2)),
                (1...12).contains(month), (1...31).contains(day)
            {
                return String(value.dropLast(5))
            }
        }
        return nil
    }

    static func candidates(for raw: String) -> [String] {
        let base = normalizeKey(raw)
        guard !base.isEmpty else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        func append(_ value: String) {
            guard !value.isEmpty, seen.insert(value).inserted else { return }
            result.append(value)
        }
        func expand(_ value: String) {
            append(value)
            let stripped = stripSuffixes(value)
            append(stripped)
            for alias in aliases[value] ?? [] { append(alias) }
            for alias in aliases[stripped] ?? [] { append(alias) }
            if let dateless = stripDateSuffix(stripped) {
                append(dateless)
                let datelessStripped = stripSuffixes(dateless)
                append(datelessStripped)
                for alias in aliases[dateless] ?? [] { append(alias) }
                for alias in aliases[datelessStripped] ?? [] { append(alias) }
            }
        }
        expand(base)
        if let dateless = stripDateSuffix(base) {
            expand(dateless)
        }
        return result
    }

    private func entry(for keys: [String]) -> (key: String, price: RemoteRate)? {
        let matches = keys.lazy.compactMap { key in entries[key].map { (key, $0) } }
        // A plain alias must not mask the schedule on its canonical model.
        return matches.first { !$0.1.schedule.isEmpty } ?? matches.first
    }

    func lookup(_ model: String, prompt: Int, at date: Date) -> RateCard? {
        match(model, prompt: prompt, at: date)?.rate
    }

    func match(_ model: String, prompt: Int, at date: Date) -> RateCard.Rule? {
        let keys = Self.candidates(for: model)
        if keys.first?.hasPrefix("gemini-") == true {
            for key in keys {
                if key == "gemini-flash-latest", date < RateCard.latestFlashObservation { return nil }
                if let rate = RateCard.googleRate(key, at: date) {
                    if date >= RateCard.geminiFlashChange, let current = entries[key],
                        current.base != RateCard.promotionalFlash
                    {
                        return current.rule(key, prompt: prompt, at: date, source: .catalog)
                    }
                    return rate.rule(key, prompt: prompt, at: date, source: .builtin)
                }
            }
        }
        guard let (key, entry) = entry(for: keys) else { return nil }
        if entry.schedule.isEmpty, keys.first?.hasPrefix("deepseek-") == true {
            for name in keys {
                if let rate = RateCard.scheduledRate(name, at: date) {
                    return RateCard.Rule(key: name, source: .builtin, rate: rate)
                }
            }
        }
        return entry.rule(key, prompt: prompt, at: date, source: .catalog)
    }

    func contextThreshold(_ model: String) -> Int? {
        contextTiers(model)?.keys.min()
    }

    func contextTiers(_ model: String) -> [Int: RateCard]? {
        entry(for: Self.candidates(for: model))?.price.tiers
    }

    func timeRates(_ model: String) -> (peak: RateCard, offPeak: RateCard)? {
        entry(for: Self.candidates(for: model))?.price.timeRates()
    }

    // MARK: - Parsers

    private static let weekdayMap: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4,
        "thursday": 5, "friday": 6, "saturday": 7,
    ]

    private static func rate(_ raw: Any?, perToken: Bool = false) -> Double? {
        let value = (raw as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } ?? quotaNumber(raw)
        guard let value, value >= 0 else { return nil }
        let scaled = value * (perToken ? 1_000_000_000_000 : 1_000_000)
        return scaled.isFinite ? scaled.rounded() / 1_000_000 : nil
    }

    private static func contextSize(_ raw: Any?) -> Int? {
        guard let value = quotaNumber(raw), let size = Int(exactly: value), validCount(size) > 0 else { return nil }
        return size
    }

    private static func utcTime(_ raw: Any?, end: Bool) -> Int? {
        guard let raw else { return end ? 2400 : 0 }
        guard let value = quotaNumber(raw), let time = Int(exactly: value) else { return nil }
        if end && (time == 0 || time == 2400) { return 2400 }
        guard (0..<2400).contains(time), time % 100 < 60 else { return nil }
        return time
    }

    private static func missingProRate(_ key: String, read: Double?) -> Bool {
        read == nil && key.hasPrefix("gpt-") && candidates(for: key).contains { $0.hasSuffix("-pro") }
    }

    // The legacy feeds use zero as a placeholder. Explicitly free logged
    // requests bypass this parser. Keep an absent price absent through merge.
    private static func cacheRate(_ raw: Any?, perToken: Bool = false) -> Double? {
        guard let price = rate(raw, perToken: perToken), price > 0 else { return nil }
        return price
    }

    // Keep the channel until we have decided whether it can quote the
    // manufacturer's tariff. A reseller prefix on a log is not a billing mode.
    private static func accepts(_ key: String, provider: String) -> Bool {
        switch key {
        case _ where key.hasPrefix("kimi-") || RateCard.kimiRate(key) != nil: provider == "moonshotai"
        case _ where key.hasPrefix("gpt-"): provider == "openai"
        case _ where key.hasPrefix("claude-"): provider == "anthropic"
        case _ where key.hasPrefix("gemini-"): provider == "google"
        case _ where key.hasPrefix("deepseek-"): provider == "deepseek"
        case _ where key.hasPrefix("glm-"): provider == "zai" || provider == "z-ai"
        case _ where key.hasPrefix("minimax-"): provider == "minimax"
        case _ where key.hasPrefix("qwen"): provider == "qwen" || provider == "alibaba"
        default: true
        }
    }

    static func parseOpenRouter(_ data: Data) throws -> [String: RemoteRate] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let items = root["data"] as? [[String: Any]]
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var result: [String: RemoteRate] = [:]
        func perTokenToPerMillion(_ raw: Any?) -> Double? { rate(raw, perToken: true) }
        // Inheriting a missing price from the base would hide a truncated
        // tier from both the merge and the previous-catalog comparison.
        func overrideRate(_ fields: [String: Any]) throws -> RateCard {
            guard let input = perTokenToPerMillion(fields["prompt"]),
                let output = perTokenToPerMillion(fields["completion"])
            else { throw Rejection.rules }
            return RateCard(
                input, output, cacheRate(fields["input_cache_read"], perToken: true),
                write: cacheRate(fields["input_cache_write"], perToken: true),
                hour: cacheRate(fields["input_cache_write_1h"], perToken: true))
        }
        var canonicalKeys = Set<String>()
        for item in items {
            guard let id = item["id"] as? String, !id.contains(":"),
                let pricing = item["pricing"] as? [String: Any],
                let input = perTokenToPerMillion(pricing["prompt"]),
                let output = perTokenToPerMillion(pricing["completion"]),
                input > 0 || output > 0
            else { continue }
            let isAlias = id.hasPrefix("~")
            let rawID = isAlias ? String(id.dropFirst()) : id
            let key = normalizeKey(rawID)
            guard !key.isEmpty else { continue }
            if let slash = rawID.firstIndex(of: "/"), !accepts(key, provider: rawID[..<slash].lowercased()) {
                continue
            }
            if isAlias && canonicalKeys.contains(key) { continue }

            let read = cacheRate(pricing["input_cache_read"], perToken: true)
            guard !missingProRate(key, read: read) else { continue }
            let base = RateCard(
                input, output, read, write: cacheRate(pricing["input_cache_write"], perToken: true),
                hour: cacheRate(pricing["input_cache_write_1h"], perToken: true))

            var tiers: [Int: RateCard] = [:]
            var schedule: [RemoteRate.TimeRule] = []
            if let overrides = pricing["overrides"] as? [[String: Any]] {
                for override in overrides {
                    if let dayNames = override["utc_days"] as? [String] {
                        let weekdays = dayNames.compactMap { weekdayMap[$0.lowercased()] }
                        guard !weekdays.isEmpty, weekdays.count == dayNames.count,
                            let start = utcTime(override["utc_start"], end: false),
                            let end = utcTime(override["utc_end"], end: true), start != end
                        else { continue }
                        schedule.append(
                            RemoteRate.TimeRule(
                                weekdays: weekdays, startHHMM: start, endHHMM: end, rate: try overrideRate(override)))
                    } else if let size = contextSize(override["min_prompt_tokens"]) {
                        tiers[size] = try overrideRate(override)
                    }
                }
            }
            let entry = RemoteRate(base: base, tiers: tiers, schedule: schedule)
            if let prior = result[key], canonicalKeys.contains(key) == !isAlias, prior != entry {
                throw Rejection.conflict
            }
            result[key] = entry
            if !isAlias { canonicalKeys.insert(key) }
        }
        // Resolve dated aliases after reading all exact keys. A scheduled
        // variant beats a flat quote regardless of response order.
        for key in result.keys.sorted(by: >) {
            guard let dateless = stripDateSuffix(key), let entry = result[key] else { continue }
            if result[dateless] == nil || (result[dateless]?.schedule.isEmpty == true && !entry.schedule.isEmpty) {
                result[dateless] = entry
            }
        }
        return result
    }

    static func parseModelsDev(_ data: Data) throws -> [String: RemoteRate] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var result: [String: RemoteRate] = [:]
        for provider in canonicalModelsDevProviders {
            guard let block = root[provider] as? [String: Any],
                let models = block["models"] as? [String: Any]
            else { continue }
            for (modelID, rawModel) in models {
                guard let info = rawModel as? [String: Any],
                    let cost = info["cost"] as? [String: Any],
                    let input = rate(cost["input"]),
                    let output = rate(cost["output"]),
                    input > 0 || output > 0
                else { continue }
                let key = normalizeKey(modelID)
                guard !key.isEmpty, accepts(key, provider: provider) else { continue }
                let read = cacheRate(cost["cache_read"])
                guard !missingProRate(key, read: read) else { continue }
                let base = RateCard(
                    input, output, read, write: cacheRate(cost["cache_write"]),
                    hour: cacheRate(cost["cache_write_1h"]))

                var tiers: [Int: RateCard] = [:]
                if let prices = cost["tiers"] as? [[String: Any]] {
                    for tier in prices {
                        guard let meta = tier["tier"] as? [String: Any],
                            (meta["type"] as? String) == "context", let size = contextSize(meta["size"])
                        else { continue }
                        guard let tInput = rate(tier["input"]), let tOutput = rate(tier["output"]) else {
                            throw Rejection.rules
                        }
                        let tRead = cacheRate(tier["cache_read"])
                        tiers[size] = RateCard(
                            tInput, tOutput, tRead, write: cacheRate(tier["cache_write"]),
                            hour: cacheRate(tier["cache_write_1h"]))
                    }
                }
                let entry = RemoteRate(base: base, tiers: tiers)
                if let prior = result[key], prior != entry { throw Rejection.conflict }
                result[key] = entry
            }
        }
        return result
    }

    static func merge(
        openRouter: [String: RemoteRate], modelsDev: [String: RemoteRate],
        fetchedAt: Date = .now, retained: [String: RemoteRate] = [:]
    ) -> PricingCatalog {
        func agrees(_ card: RateCard, _ other: RateCard) -> Bool {
            guard card.input == other.input, card.output == other.output else { return false }
            if let read = card.quotedRead, let alternate = other.quotedRead, read != alternate { return false }
            if let write = card.quotedWrite, let alternate = other.quotedWrite, write != alternate { return false }
            if let hour = card.quotedHour, let alternate = other.quotedHour, hour != alternate { return false }
            return true
        }

        func supplement(_ card: RateCard, from others: [RateCard]) -> RateCard {
            var result = card
            for other in others where agrees(result, other) {
                result = RateCard(
                    card.input, card.output, result.quotedRead ?? other.quotedRead,
                    write: result.quotedWrite ?? other.quotedWrite, hour: result.quotedHour ?? other.quotedHour)
            }
            return result
        }

        var merged = openRouter
        for (key, md) in modelsDev {
            let matches = candidates(for: key).compactMap { openRouter[$0] }
            if let timed = matches.first(where: { !$0.schedule.isEmpty }) {
                merged[key] = timed
                continue
            }
            let builtin = RateCard.lookup(key, prompt: 0, at: RateCard.geminiFlashChange, catalog: nil)
            let base = supplement(md.base, from: [builtin].compactMap { $0 } + matches.map(\.base))
            let compatible = matches.filter { agrees(base, $0.base) && $0.base.quotedRead == base.quotedRead }
            var tiers = compatible.first?.tiers ?? [:]
            let knownTiers = RateCard.contextTiers(key, at: RateCard.geminiFlashChange, catalog: nil)
            for (size, card) in md.tiers {
                let alternatives = [knownTiers[size]] + compatible.map { $0.tiers[size] }
                tiers[size] = supplement(card, from: alternatives.compactMap { $0 })
            }
            merged[key] = RemoteRate(base: base, tiers: tiers, schedule: md.schedule)
        }
        for key in openRouter.keys where modelsDev[key] == nil {
            if let kimi = RateCard.kimiRate(key) {
                merged[key] = RemoteRate(base: kimi)
            } else if let standard = RateCard.googleRate(key, at: RateCard.geminiFlashChange) {
                merged[key] = standard
            } else if let remote = openRouter[key], remote.schedule.isEmpty,
                let base = RateCard.lookup(key, prompt: 0, at: RateCard.geminiFlashChange, catalog: nil)
            {
                // A relay markup (e.g. GPT-5.6 Sol) is not the standard price.
                // Never manufacture a missing tier. Validation must see the loss.
                let tiers = RateCard.contextTiers(key, at: RateCard.geminiFlashChange, catalog: nil)
                func resolve(_ card: RateCard, _ builtin: RateCard) -> RateCard {
                    if key.hasPrefix("gpt-") { return builtin }
                    return supplement(card, from: [builtin])
                }
                var resolved = remote.tiers
                for (size, card) in remote.tiers {
                    if let known = tiers[size] { resolved[size] = resolve(card, known) }
                }
                merged[key] = RemoteRate(base: resolve(remote.base, base), tiers: resolved)
            }
        }
        merged.merge(retained) { current, _ in current }
        return PricingCatalog(
            schemaVersion: currentSchemaVersion, revision: computeRevision(merged), fetchedAt: fetchedAt,
            routerModels: openRouter.keys.sorted(), devModels: modelsDev.keys.sorted(), entries: merged)
    }

    private static func computeRevision(_ entries: [String: RemoteRate]) -> String {
        var hasher = SHA256()
        func feed(_ text: String) { hasher.update(data: Data(text.utf8)) }
        func feedCard(_ card: RateCard) {
            feed(
                "\(card.input),\(card.output),\(card.quotedRead ?? -1),\(card.quotedWrite ?? -1),\(card.quotedHour ?? -1);"
            )
        }
        for key in entries.keys.sorted() {
            let entry = entries[key]!
            feed(key + "=")
            feedCard(entry.base)
            for threshold in entry.tiers.keys.sorted() {
                feed("ctx\(threshold):")
                feedCard(entry.tiers[threshold]!)
            }
            for rule in entry.schedule {
                feed("sch\(rule.weekdays),\(rule.startHHMM)-\(rule.endHHMM):")
                feedCard(rule.rate)
            }
            feed("\n")
        }
        let hex = hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
        return "r-" + hex
    }

    // MARK: - Persistence & Network

    static func load(from url: URL) -> PricingCatalog? {
        guard let data = try? Data(contentsOf: url),
            let catalog = try? JSONDecoder().decode(PricingCatalog.self, from: data),
            catalog.schemaVersion == currentSchemaVersion,
            catalog.fetchedAt <= Date.now.addingTimeInterval(300),
            catalog.revision == computeRevision(catalog.entries),
            !catalog.routerModels.isEmpty, !catalog.devModels.isEmpty,
            catalog.routerModels == Set(catalog.routerModels).sorted(),
            catalog.devModels == Set(catalog.devModels).sorted(),
            Set(catalog.routerModels + catalog.devModels).isSubset(of: catalog.entries.keys),
            (try? catalog.validateRules()) != nil
        else { return nil }
        return catalog
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }

    private static func download(_ url: URL, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        request.setValue("Neko/\(version)", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    @concurrent static func fetch(
        replacing previous: PricingCatalog?, session: URLSession = makeSession()
    ) async throws -> PricingCatalog {
        try await fetch(replacing: previous) { url in try await download(url, session: session) }
    }

    @concurrent static func fetch(
        replacing previous: PricingCatalog?, load: @Sendable (URL) async throws -> Data
    ) async throws -> PricingCatalog {
        async let openRouter = load(openRouterURL)
        async let modelsDev = load(modelsDevURL)
        let data = try await (openRouter, modelsDev)
        try Task.checkCancellation()
        return try parse(openRouter: data.0, modelsDev: data.1, replacing: previous)
    }

    static func parse(
        openRouter: Data, modelsDev: Data, replacing previous: PricingCatalog? = nil,
        reviewed: [String: ReviewedChange] = [:], fetchedAt: Date = .now
    ) throws -> PricingCatalog {
        let router = try parseOpenRouter(openRouter)
        let dev = try parseModelsDev(modelsDev)
        guard !router.isEmpty, !dev.isEmpty else { throw Rejection.source }
        // Preserve delisted rates across subsequent syncs. The first disappearance
        // must still be reviewed, even if the other source supplies the same price.
        let retained = previous?.entries.filter { router[$0.key] == nil && dev[$0.key] == nil } ?? [:]
        let candidate = merge(openRouter: router, modelsDev: dev, fetchedAt: fetchedAt, retained: retained)
        try candidate.validateRules()
        if let previous {
            let removed = Set(previous.routerModels).subtracting(router.keys)
                .union(Set(previous.devModels).subtracting(dev.keys))
            for key in removed {
                let replacement = retained[key] == nil ? candidate.entries[key] : nil
                guard let change = reviewed[key], change.from == previous.entries[key], change.to == replacement
                else { throw Rejection.source }
            }
            for (key, old) in previous.entries {
                guard let next = candidate.entries[key] else { throw Rejection.source }
                if let change = reviewed[key], change.from == old, change.to == next { continue }
                guard next.preserves(old) else { throw Rejection.rules }
            }
        }
        return candidate
    }

    private func validateRules() throws {
        for (key, entry) in entries {
            guard !key.isEmpty, key == Self.normalizeKey(key), entry.valid else { throw Rejection.invalid }
            // Check the exact key as well as any canonical model it can mask.
            for name in Self.candidates(for: key) {
                let tiers = RateCard.contextTiers(name, at: RateCard.geminiFlashChange, catalog: nil)
                guard tiers.keys.allSatisfy({ entry.tiers[$0] != nil }) else { throw Rejection.rules }
                // A dated model can have a different tariff. Only protect fields
                // the offline lookup would actually use for this exact identifier.
                if name == key, entry.schedule.isEmpty, RateCard.timeRates(name, catalog: nil) == nil,
                    let builtin = RateCard.lookup(key, prompt: 0, at: RateCard.geminiFlashChange, catalog: nil),
                    !entry.preserves(RemoteRate(base: builtin, tiers: tiers))
                {
                    throw Rejection.rules
                }
            }
        }
    }
}

nonisolated extension RemoteRate {
    fileprivate var valid: Bool {
        func validTime(_ time: Int) -> Bool { (0..<2400).contains(time) && time % 100 < 60 }
        func validRate(_ r: RateCard) -> Bool {
            (r.input > 0 || r.output > 0)
                && [r.input, r.output, r.read, r.write, r.hourWrite].allSatisfy { $0.isFinite && $0 >= 0 }
        }
        return validRate(base) && tiers.allSatisfy { validCount($0.key) > 0 && validRate($0.value) }
            && schedule.allSatisfy { rule in
                !rule.weekdays.isEmpty && rule.weekdays.allSatisfy { (1...7).contains($0) }
                    && validTime(rule.startHHMM) && (rule.endHHMM == 2400 || validTime(rule.endHHMM))
                    && rule.startHHMM != rule.endHHMM && validRate(rule.rate)
            }
    }

    fileprivate func preserves(_ prior: RemoteRate) -> Bool {
        func covers(_ old: RateCard, _ next: RateCard?) -> Bool {
            guard let next else { return false }
            return (old.input == 0 || next.input > 0) && (old.output == 0 || next.output > 0)
                && (old.quotedHour == nil || next.quotedHour != nil)
                && (old.quotedWrite == nil || next.quotedWrite != nil)
                && (old.quotedRead == nil || next.quotedRead != nil)
        }
        guard covers(prior.base, base), prior.tiers.allSatisfy({ covers($0.value, tiers[$0.key]) }),
            prior.timeRates() == nil || timeRates() != nil
        else { return false }
        return prior.schedule.allSatisfy { old in
            schedule.contains {
                $0.startHHMM == old.startHHMM && $0.endHHMM == old.endHHMM
                    && Set($0.weekdays) == Set(old.weekdays) && covers(old.rate, $0.rate)
            }
        }
    }
}
