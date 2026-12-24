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
                if matches { return rule.rate }
            }
        }
        return tiers.lazy.filter { prompt > $0.key }.max { $0.key < $1.key }?.value ?? base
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
    static let currentSchemaVersion = 2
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
    let sources: [String]
    let entries: [String: RemoteRate]

    init(
        schemaVersion: Int = currentSchemaVersion, revision: String, fetchedAt: Date,
        sources: [String], entries: [String: RemoteRate]
    ) {
        self.schemaVersion = schemaVersion
        self.revision = revision
        self.fetchedAt = fetchedAt
        self.sources = sources
        self.entries = entries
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

    private func entry(for keys: [String]) -> RemoteRate? {
        let matches = keys.lazy.compactMap { entries[$0] }
        // A plain alias must not mask the schedule on its canonical model.
        return matches.first { !$0.schedule.isEmpty } ?? matches.first
    }

    func lookup(_ model: String, prompt: Int, at date: Date) -> RateCard? {
        let keys = Self.candidates(for: model)
        // Current quotes have no effective date. They cannot reprice the earlier period.
        if date < RateCard.geminiFlashChange, keys.contains(where: RateCard.geminiFlashModels.contains) {
            return RateCard.originalFlashRate
        }
        guard let entry = entry(for: keys) else { return nil }
        if entry.schedule.isEmpty, keys.first?.hasPrefix("deepseek-") == true {
            for key in keys {
                if let rate = RateCard.scheduledRate(key, at: date) { return rate }
            }
        }
        return entry.resolve(prompt: prompt, at: date)
    }

    func contextThreshold(_ model: String) -> Int? {
        contextTiers(model)?.keys.min()
    }

    func contextTiers(_ model: String) -> [Int: RateCard]? {
        entry(for: Self.candidates(for: model))?.tiers
    }

    func timeRates(_ model: String) -> (peak: RateCard, offPeak: RateCard)? {
        entry(for: Self.candidates(for: model))?.timeRates()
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

    private static func cacheRead(_ value: Double?, input: Double, key: String) -> Double? {
        if let value { return value }
        // GPT Pro has no published cache rate. A missing rate is not a full-price read.
        if key.hasPrefix("gpt-"), candidates(for: key).contains(where: { $0.hasSuffix("-pro") }) { return nil }
        return input
    }

    static func parseOpenRouter(_ data: Data) throws -> [String: RemoteRate] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let items = root["data"] as? [[String: Any]]
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var result: [String: RemoteRate] = [:]
        func perTokenToPerMillion(_ raw: Any?) -> Double? { rate(raw, perToken: true) }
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
            if isAlias && canonicalKeys.contains(key) { continue }

            guard let read = cacheRead(perTokenToPerMillion(pricing["input_cache_read"]), input: input, key: key)
            else { continue }
            let rawWrite = perTokenToPerMillion(pricing["input_cache_write"])
            let write = (rawWrite ?? 0) > 0 ? rawWrite! : input
            let rawHour = perTokenToPerMillion(pricing["input_cache_write_1h"])
            let hour = (rawHour ?? 0) > 0 ? rawHour! : write
            let base = RateCard(input, output, read, write: write, hour: hour)

            var tiers: [Int: RateCard] = [:]
            var schedule: [RemoteRate.TimeRule] = []
            if let overrides = pricing["overrides"] as? [[String: Any]] {
                for override in overrides {
                    let oInput = perTokenToPerMillion(override["prompt"]) ?? base.input
                    let oOutput = perTokenToPerMillion(override["completion"]) ?? base.output
                    let oRead = perTokenToPerMillion(override["input_cache_read"]) ?? base.read
                    let rawOWrite = perTokenToPerMillion(override["input_cache_write"])
                    let oWrite = (rawOWrite ?? 0) > 0 ? rawOWrite! : base.write
                    let rawOHour = perTokenToPerMillion(override["input_cache_write_1h"])
                    let oHour =
                        (rawOHour ?? 0) > 0 ? rawOHour! : (rawOWrite != nil && rawOWrite! > 0 ? oWrite : base.hourWrite)
                    let card = RateCard(oInput, oOutput, oRead, write: oWrite, hour: oHour)

                    if let dayNames = override["utc_days"] as? [String] {
                        let weekdays = dayNames.compactMap { weekdayMap[$0.lowercased()] }
                        guard !weekdays.isEmpty, weekdays.count == dayNames.count,
                            let start = utcTime(override["utc_start"], end: false),
                            let end = utcTime(override["utc_end"], end: true), start != end
                        else { continue }
                        schedule.append(
                            RemoteRate.TimeRule(weekdays: weekdays, startHHMM: start, endHHMM: end, rate: card))
                    } else if let size = contextSize(override["min_prompt_tokens"]) {
                        tiers[size] = card
                    }
                }
            }
            result[key] = RemoteRate(base: base, tiers: tiers, schedule: schedule)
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
                guard !key.isEmpty, result[key] == nil else { continue }
                guard let read = cacheRead(rate(cost["cache_read"]), input: input, key: key) else { continue }
                let rawWrite = rate(cost["cache_write"])
                let write = (rawWrite ?? 0) > 0 ? rawWrite! : input
                let base = RateCard(input, output, read, write: write)

                var tiers: [Int: RateCard] = [:]
                if let prices = cost["tiers"] as? [[String: Any]] {
                    for tier in prices {
                        guard let meta = tier["tier"] as? [String: Any],
                            (meta["type"] as? String) == "context", let size = contextSize(meta["size"])
                        else { continue }
                        let tInput = rate(tier["input"]) ?? base.input
                        let tOutput = rate(tier["output"]) ?? base.output
                        let tRead = rate(tier["cache_read"]) ?? base.read
                        let rawTWrite = rate(tier["cache_write"])
                        let tWrite = (rawTWrite ?? 0) > 0 ? rawTWrite! : base.write
                        tiers[size] = RateCard(tInput, tOutput, tRead, write: tWrite)
                    }
                }
                result[key] = RemoteRate(base: base, tiers: tiers)
            }
        }
        return result
    }

    static func merge(
        openRouter: [String: RemoteRate], modelsDev: [String: RemoteRate],
        sources: [String]? = nil, fetchedAt: Date = .now
    ) -> PricingCatalog {
        func supplement(_ card: RateCard, from other: RateCard?) -> RateCard {
            guard card.hourWrite == card.write, let other else { return card }
            return RateCard(card.input, card.output, card.read, write: card.write, hour: other.hourWrite)
        }

        var merged = openRouter
        for (key, md) in modelsDev {
            let matches = candidates(for: key).compactMap { openRouter[$0] }
            if let timed = matches.first(where: { !$0.schedule.isEmpty }) {
                merged[key] = timed
                continue
            }
            let base = supplement(md.base, from: matches.map(\.base).first { $0.hourWrite != $0.write })
            var tiers = matches.first?.tiers ?? [:]
            for (size, card) in md.tiers {
                let other = matches.compactMap { $0.tiers[size] }.first { $0.hourWrite != $0.write }
                tiers[size] = supplement(card, from: other)
            }
            merged[key] = RemoteRate(base: base, tiers: tiers, schedule: md.schedule)
        }
        let usedSources =
            sources
            ?? [
                openRouter.isEmpty ? nil : "openrouter",
                modelsDev.isEmpty ? nil : "models.dev",
            ].compactMap { $0 }
        return PricingCatalog(
            revision: computeRevision(merged), fetchedAt: fetchedAt, sources: usedSources, entries: merged)
    }

    private static func computeRevision(_ entries: [String: RemoteRate]) -> String {
        var hasher = SHA256()
        func feed(_ text: String) { hasher.update(data: Data(text.utf8)) }
        func feedCard(_ card: RateCard) {
            feed("\(card.input),\(card.output),\(card.read),\(card.write),\(card.hourWrite);")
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
            !catalog.entries.isEmpty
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
        request.setValue("Neko/0.4.0", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    @concurrent static func fetch(session: URLSession = makeSession()) async throws -> PricingCatalog {
        async let openRouter = download(openRouterURL, session: session)
        async let modelsDev = download(modelsDevURL, session: session)
        let data = try await (openRouter, modelsDev)
        try Task.checkCancellation()
        return try parse(openRouter: data.0, modelsDev: data.1)
    }

    static func parse(openRouter: Data, modelsDev: Data) throws -> PricingCatalog {
        let orEntries = try parseOpenRouter(openRouter)
        let mdEntries = try parseModelsDev(modelsDev)
        guard !orEntries.isEmpty, !mdEntries.isEmpty else { throw URLError(.badServerResponse) }
        return merge(openRouter: orEntries, modelsDev: mdEntries, fetchedAt: .now)
    }
}
