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
    let contextThreshold: Int?
    let longContext: RateCard?
    let schedule: [TimeRule]

    init(
        base: RateCard, contextThreshold: Int? = nil, longContext: RateCard? = nil, schedule: [TimeRule] = []
    ) {
        self.base = base
        self.contextThreshold = contextThreshold
        self.longContext = longContext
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
            return base
        }
        if let contextThreshold, let longContext, prompt > contextThreshold {
            return longContext
        }
        return base
    }

    func timeRates() -> (peak: RateCard, offPeak: RateCard)? {
        guard schedule.count >= 2 else { return nil }
        let rates = schedule.map(\.rate)
        guard let peak = rates.max(by: { $0.input < $1.input }),
            let offPeak = rates.min(by: { $0.input < $1.input }),
            peak != offPeak
        else { return nil }
        return (peak, offPeak)
    }
}

nonisolated struct PricingCatalog: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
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

    private func entry(for model: String) -> RemoteRate? {
        for key in Self.candidates(for: model) {
            if let match = entries[key] { return match }
        }
        return nil
    }

    func lookup(_ model: String, prompt: Int, at date: Date) -> RateCard? {
        entry(for: model)?.resolve(prompt: prompt, at: date)
    }

    func contextThreshold(_ model: String) -> Int? {
        entry(for: model)?.contextThreshold
    }

    func timeRates(_ model: String) -> (peak: RateCard, offPeak: RateCard)? {
        entry(for: model)?.timeRates()
    }

    // MARK: - Parsers

    private static let weekdayMap: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4,
        "thursday": 5, "friday": 6, "saturday": 7,
    ]

    private static func perTokenToPerMillion(_ raw: Any?) -> Double? {
        let value: Double?
        if let text = raw as? String {
            value = Double(text.trimmingCharacters(in: .whitespaces))
        } else if let number = raw as? Double {
            value = number
        } else if let number = raw as? Int {
            value = Double(number)
        } else {
            value = nil
        }
        guard let value, value.isFinite, value >= 0 else { return nil }
        return (value * 1_000_000_000_000).rounded() / 1_000_000
    }

    private static func positiveMillionRate(_ raw: Any?) -> Double? {
        let value: Double?
        if let number = raw as? Double {
            value = number
        } else if let number = raw as? Int {
            value = Double(number)
        } else if let text = raw as? String {
            value = Double(text.trimmingCharacters(in: .whitespaces))
        } else {
            value = nil
        }
        guard let value, value.isFinite, value >= 0 else { return nil }
        return (value * 1_000_000).rounded() / 1_000_000
    }

    static func parseOpenRouter(_ data: Data) throws -> [String: RemoteRate] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let items = root["data"] as? [[String: Any]]
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var result: [String: RemoteRate] = [:]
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

            let read = perTokenToPerMillion(pricing["input_cache_read"]) ?? input
            let rawWrite = perTokenToPerMillion(pricing["input_cache_write"])
            let write = (rawWrite ?? 0) > 0 ? rawWrite! : input
            let rawHour = perTokenToPerMillion(pricing["input_cache_write_1h"])
            let hour = (rawHour ?? 0) > 0 ? rawHour! : write
            let base = RateCard(input, output, read, write: write, hour: hour)

            var threshold: Int?
            var longRate: RateCard?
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

                    if let minPrompt = override["min_prompt_tokens"] as? Int, minPrompt > 0 {
                        threshold = minPrompt
                        longRate = card
                    } else if let minPrompt = override["min_prompt_tokens"] as? Double, minPrompt > 0 {
                        threshold = Int(minPrompt)
                        longRate = card
                    }
                    if let dayNames = override["utc_days"] as? [String] {
                        let weekdays = dayNames.compactMap { weekdayMap[$0.lowercased()] }
                        guard !weekdays.isEmpty else { continue }
                        let start =
                            (override["utc_start"] as? Int) ?? (override["utc_start"] as? Double).map(Int.init) ?? 0
                        let rawEnd = (override["utc_end"] as? Int) ?? (override["utc_end"] as? Double).map(Int.init)
                        let end = (rawEnd == nil || rawEnd == 0) ? 2400 : rawEnd!
                        schedule.append(
                            RemoteRate.TimeRule(weekdays: weekdays, startHHMM: start, endHHMM: end, rate: card))
                    }
                }
            }
            let entry = RemoteRate(
                base: base, contextThreshold: threshold, longContext: longRate, schedule: schedule)
            result[key] = entry
            if !isAlias { canonicalKeys.insert(key) }
            if let dateless = stripDateSuffix(key), !dateless.isEmpty {
                if result[dateless] == nil || (result[dateless]?.schedule.isEmpty == true && !schedule.isEmpty) {
                    result[dateless] = entry
                    if !isAlias { canonicalKeys.insert(dateless) }
                }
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
                    let input = positiveMillionRate(cost["input"]),
                    let output = positiveMillionRate(cost["output"]),
                    input > 0 || output > 0
                else { continue }
                let key = normalizeKey(modelID)
                guard !key.isEmpty, result[key] == nil else { continue }
                let read = positiveMillionRate(cost["cache_read"]) ?? input
                let rawWrite = positiveMillionRate(cost["cache_write"])
                let write = (rawWrite ?? 0) > 0 ? rawWrite! : input
                let base = RateCard(input, output, read, write: write)

                var threshold: Int?
                var longRate: RateCard?
                if let tiers = cost["tiers"] as? [[String: Any]] {
                    for tier in tiers {
                        guard let meta = tier["tier"] as? [String: Any],
                            (meta["type"] as? String) == "context"
                        else { continue }
                        let size = (meta["size"] as? Int) ?? (meta["size"] as? Double).map(Int.init) ?? 0
                        guard size > 0 else { continue }
                        let tInput = positiveMillionRate(tier["input"]) ?? base.input
                        let tOutput = positiveMillionRate(tier["output"]) ?? base.output
                        let tRead = positiveMillionRate(tier["cache_read"]) ?? base.read
                        let rawTWrite = positiveMillionRate(tier["cache_write"])
                        let tWrite = (rawTWrite ?? 0) > 0 ? rawTWrite! : base.write
                        threshold = size
                        longRate = RateCard(tInput, tOutput, tRead, write: tWrite)
                        break
                    }
                }
                result[key] = RemoteRate(base: base, contextThreshold: threshold, longContext: longRate)
            }
        }
        return result
    }

    static func merge(
        openRouter: [String: RemoteRate], modelsDev: [String: RemoteRate],
        sources: [String]? = nil, fetchedAt: Date = .now
    ) -> PricingCatalog {
        var merged = openRouter
        for (key, md) in modelsDev {
            if let or = merged[key] {
                if !or.schedule.isEmpty && md.schedule.isEmpty {
                    continue
                }
                let hourWrite =
                    or.base.hourWrite != or.base.write && md.base.hourWrite == md.base.write
                    ? or.base.hourWrite : md.base.hourWrite
                let base = RateCard(
                    md.base.input, md.base.output, md.base.read, write: md.base.write, hour: hourWrite)
                let threshold = md.contextThreshold ?? or.contextThreshold
                let longContext: RateCard?
                if let mdLong = md.longContext {
                    let longHour =
                        (or.longContext.map { $0.hourWrite != $0.write } == true
                            && mdLong.hourWrite == mdLong.write)
                        ? or.longContext!.hourWrite : mdLong.hourWrite
                    longContext = RateCard(
                        mdLong.input, mdLong.output, mdLong.read, write: mdLong.write, hour: longHour)
                } else {
                    longContext = or.longContext
                }
                merged[key] = RemoteRate(
                    base: base, contextThreshold: threshold, longContext: longContext, schedule: or.schedule)
            } else {
                merged[key] = md
            }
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
            if let threshold = entry.contextThreshold, let long = entry.longContext {
                feed("ctx\(threshold):")
                feedCard(long)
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

    static func fetch(session: URLSession = makeSession()) async throws -> PricingCatalog {
        async let openRouterTask: [String: RemoteRate]? = {
            guard let data = try? await download(openRouterURL, session: session) else { return nil }
            return try? parseOpenRouter(data)
        }()
        async let modelsDevTask: [String: RemoteRate]? = {
            guard let data = try? await download(modelsDevURL, session: session) else { return nil }
            return try? parseModelsDev(data)
        }()
        let (openRouter, modelsDev) = await (openRouterTask, modelsDevTask)
        guard let orEntries = openRouter ?? (modelsDev != nil ? [:] : nil),
            let mdEntries = modelsDev ?? (openRouter != nil ? [:] : nil),
            !orEntries.isEmpty || !mdEntries.isEmpty
        else {
            throw URLError(.cannotLoadFromNetwork)
        }
        return merge(openRouter: orEntries, modelsDev: mdEntries, fetchedAt: .now)
    }
}
