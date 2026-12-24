import Foundation
import os

// USD per million tokens at standard rates. Remote PricingCatalog takes precedence;
// built-in entries serve as offline fallback. See docs/SOURCES.md.
nonisolated struct RateCard: Codable, Hashable, Sendable {
    static let builtinRevision = "2026-12-24.3+" + StandardRates.revision
    private static let catalogLock = OSAllocatedUnfairLock<PricingCatalog?>(initialState: nil)
    static var activeCatalog: PricingCatalog? {
        get { catalogLock.withLock { $0 } }
        set { catalogLock.withLock { $0 = newValue } }
    }
    static func revision(for catalog: PricingCatalog? = activeCatalog) -> String {
        catalog.map { "\(builtinRevision)+\($0.revision)" } ?? builtinRevision
    }
    static var revision: String { revision(for: activeCatalog) }
    static let geminiFlashChange = Date(timeIntervalSince1970: StandardRates.flashChange)
    static let promotionalFlash = StandardRates.promotionalFlash
    private static let proMigration = Date(timeIntervalSince1970: 1_796_083_200)  // 2026-12-01 UTC
    private static let flashMigration = Date(timeIntervalSince1970: 1_791_417_600)  // 2026-10-08 UTC
    static let latestFlashObservation = Date(timeIntervalSince1970: 1_795_392_000)  // 2026-11-23 UTC
    private static let oldPro = RemoteRate(base: RateCard(1.25, 10, 0.125), tiers: [200_000: RateCard(2.5, 15, 0.25)])
    private static let flashModels: Set<String> = [
        "gemini-3.6-flash", "gemini-3.7-flash", "gemini-3.8-flash", "gemini-3.8-flash-n",
        "gemini-3.5-flash", "gemini-2.5-pro", "gemini-flash-latest",
    ]

    // Google bills the target after a route change. A current v1 quote doesn't
    // describe the preceding period. See SOURCES for the historical snapshots.
    static func googleRate(_ key: String, at date: Date) -> RemoteRate? {
        guard flashModels.contains(key) else { return nil }
        if key == "gemini-2.5-pro", date < proMigration { return oldPro }
        if key == "gemini-3.5-flash", date < flashMigration { return RemoteRate(base: RateCard(1.5, 9, 0.15)) }
        if key == "gemini-flash-latest", date < latestFlashObservation { return nil }
        return RemoteRate(base: date < geminiFlashChange ? promotionalFlash : StandardRates.standardFlash)
    }

    static func kimiRate(_ key: String) -> RateCard? {
        let name: String
        switch key {
        case "k3", "k3-256k": name = "kimi-k3"
        case "k3.1-pro", "k3.1-pro-highspeed": name = "kimi-" + key
        default: name = key
        }
        return name.hasPrefix("kimi-") ? StandardRates.prices[name]?.base : nil
    }

    let input: Double
    let output: Double
    let quotedRead: Double?
    var read: Double { quotedRead ?? input }
    let quotedWrite: Double?
    let quotedHour: Double?
    var write: Double { quotedWrite ?? input }
    var hourWrite: Double { quotedHour ?? write }

    init(_ input: Double, _ output: Double, _ read: Double?, write: Double? = nil, hour: Double? = nil) {
        self.input = input
        self.output = output
        quotedRead = read
        quotedWrite = write
        quotedHour = hour
    }

    // One copy per distinct applied rule in the current index revision.
    // Missing fields stay nil, including when a local write convention applies.
    struct Rule: Codable, Hashable, Sendable {
        enum Source: String, Codable, Sendable { case builtin, catalog }
        let key: String
        let source: Source
        let rate: RateCard
        var above: Int?
        var derivedWrite: Double?
        var twelveHourPrice: Double?
    }

    static func lookup(
        _ model: String, prompt: Int, at date: Date, catalog: PricingCatalog? = activeCatalog
    ) -> RateCard? {
        match(model, prompt: prompt, at: date, catalog: catalog)?.rate
    }

    private static func match(_ model: String, prompt: Int, at date: Date, catalog: PricingCatalog?) -> Rule? {
        if let remote = catalog?.match(model, prompt: prompt, at: date) { return remote }
        let name = PricingCatalog.normalizeKey(model)
        if let rate = builtinMatch(name, prompt: prompt, at: date) { return rate }
        guard name.hasPrefix("claude-") || name.hasPrefix("gemini-") || name.hasPrefix("deepseek-") else {
            return nil
        }
        for alias in PricingCatalog.candidates(for: name).dropFirst() {
            if let rate = builtinMatch(alias, prompt: prompt, at: date) { return rate }
        }
        return nil
    }

    private static func builtinMatch(_ key: String, prompt: Int, at date: Date) -> Rule? {
        if let google = googleRate(key, at: date) {
            return google.rule(key, prompt: prompt, at: date, source: .builtin)
        }
        if let price = StandardRates.prices[key] {
            return price.rule(key, prompt: prompt, at: date, source: .builtin)
        }
        guard let rate = builtinRate(key, at: date) else { return nil }
        return Rule(key: key, source: .builtin, rate: rate)
    }

    private static func builtinRate(_ name: String, at date: Date) -> RateCard? {
        let rate: RateCard
        switch name {
        case "claude-fable-5-2", "claude-mythos-5-2": rate = RateCard(8, 40, 0.20, write: 10, hour: 16)
        case "claude-fable-5-1", "claude-mythos-5-1": rate = RateCard(10, 50, 0.25, write: 12.5, hour: 20)
        case "claude-fable-5", "claude-mythos-5": rate = RateCard(10, 50, 1, write: 12.5, hour: 20)
        case "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6", "claude-opus-4-5":
            rate = RateCard(5, 25, 0.50, write: 6.25, hour: 10)
        case "claude-opus-4", "claude-opus-4-1": rate = RateCard(15, 75, 1.50, write: 18.75, hour: 30)
        case "claude-sonnet-5": rate = RateCard(2, 10, 0.20, write: 2.5, hour: 4)
        case "claude-sonnet-4-6", "claude-sonnet-4-5", "claude-sonnet-4":
            rate = RateCard(3, 15, 0.30, write: 3.75, hour: 6)
        case "claude-haiku-4-5": rate = RateCard(1, 5, 0.10, write: 1.25, hour: 2)
        case "gpt-5.3-codex", "gpt-5.2-codex", "gpt-5.2": rate = RateCard(1.75, 14, 0.175)
        case "gpt-5.4-mini": rate = RateCard(0.75, 4.5, 0.075)
        case "gpt-5.4-nano": rate = RateCard(0.20, 1.25, 0.02)
        case "gpt-5.1": rate = RateCard(1.25, 10, 0.125)
        case "gpt-4.1": rate = RateCard(2, 8, 0.50)
        case "gpt-4.1-mini": rate = RateCard(0.40, 1.60, 0.10)
        case "gpt-4o": rate = RateCard(2.50, 10, 1.25)
        case "gpt-4o-mini": rate = RateCard(0.15, 0.60, 0.075)
        case "gemini-3-flash", "gemini-3-flash-preview": rate = RateCard(0.50, 3, 0.05)
        case "gemini-helium", "gemini-4-helium", "gemini-4-hydrogen":
            rate = RateCard(1.5, 7.5, 0.075)
        case "gemini-4-carbon": rate = RateCard(4, 20, 0.20)
        case "gemini-4-neon": rate = RateCard(3, 15, 0.15)
        case "glm-5.4", "glm-5.3", "glm-5.2", "glm-5.1": rate = RateCard(1.4, 4.4, 0.26)
        case "glm-5.3-flash": rate = RateCard(0.15, 0.5, 0.03)
        case "glm-5.3-flashx": rate = RateCard(0.37, 1.25, 0.075)
        case "glm-5": rate = RateCard(1, 3.2, 0.2)
        case "glm-4.7", "glm-4.6": rate = RateCard(0.6, 2.2, 0.11)
        case "minimax-m4": rate = RateCard(0.8, 3.1, 0.05)
        case "hy4-preview", "hy4": rate = RateCard(0.834, 2.501, 0.042)
        default: return kimiRate(name) ?? scheduledRate(name, at: date)
        }
        return rate
    }

    static func scheduledRate(_ model: String, at date: Date) -> RateCard? {
        guard let rates = builtinTimeRates(model) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let hour = utc.component(.hour, from: date)
        let peak =
            (2...6).contains(utc.component(.weekday, from: date))
            && ((1..<4).contains(hour) || (6..<10).contains(hour))
        return peak ? rates.peak : rates.offPeak
    }

    static func contextTiers(
        _ model: String, at date: Date, catalog: PricingCatalog? = activeCatalog
    ) -> [Int: RateCard] {
        if model.lowercased().contains("gemini-") {
            for name in PricingCatalog.candidates(for: model) {
                if date < geminiFlashChange, let google = googleRate(name, at: date) { return google.tiers }
            }
        }
        if let remote = catalog?.contextTiers(model) { return remote }
        for key in PricingCatalog.candidates(for: model) {
            if let entry = StandardRates.prices[key] { return entry.tiers }
        }
        return [:]
    }

    static func contextThreshold(_ model: String, catalog: PricingCatalog? = activeCatalog) -> Int {
        contextTiers(model, at: geminiFlashChange, catalog: catalog).keys.min() ?? 272_000
    }

    static func timeRates(
        _ model: String, catalog: PricingCatalog? = activeCatalog
    ) -> (peak: RateCard, offPeak: RateCard)? {
        if let remote = catalog?.timeRates(model) { return remote }
        for key in PricingCatalog.candidates(for: model) {
            if let rates = builtinTimeRates(key) { return rates }
        }
        return nil
    }

    private static func builtinTimeRates(_ model: String) -> (peak: RateCard, offPeak: RateCard)? {
        switch model.lowercased().split(separator: "/").last {
        case "deepseek-v4-pro": (RateCard(1.32, 3.96, 0.044), RateCard(0.66, 1.98, 0.022))
        case "deepseek-flash", "deepseek-v4-flash", "deepseek-v4.1-flash", "deepseek-v4.1-flash-1214":
            (RateCard(0.3, 1.2, 0.006), RateCard(0.15, 0.6, 0.003))
        default: nil
        }
    }

    // A missing field in a price feed is not evidence of free cache usage.
    // ZCode separates creation from plain input. Z.ai charges for the
    // uncached tokens once, with no separate storage charge.
    func shortWritePrice(for model: String) -> Double? {
        if let quotedWrite { return quotedWrite }
        let supported = PricingCatalog.candidates(for: model).contains { key in
            if key.hasPrefix("gpt-"),
                let builtin = Self.lookup(key, prompt: 0, at: Self.geminiFlashChange, catalog: nil)
            {
                return builtin.quotedWrite == nil
            }
            return Self.builtinTimeRates(key) != nil || key == "glm-5.4" || key == "glm-5.3"
        }
        return supported ? input : nil
    }

    func twelveHourPrice(for model: String, above limit: Int?) -> Double? {
        guard let prices = StandardRates.twelveHour[model], let entry = StandardRates.prices[model] else {
            return nil
        }
        guard let price = prices[limit ?? 0], self == (limit.flatMap { entry.tiers[$0] } ?? entry.base) else {
            return nil
        }
        return price
    }

    func cost(_ t: Tokens, hourWrites: Int) -> Double {
        cost(t, hourWrites: hourWrites, twelveHourWrites: 0, twelveHourPrice: 0)
    }

    private func cost(_ t: Tokens, hourWrites: Int, twelveHourWrites: Int, twelveHourPrice: Double) -> Double {
        let hour = min(max(0, hourWrites), t.write)
        let prompt = Double(t.input) * input + Double(t.read) * read
        let cache =
            Double(t.write - hour - twelveHourWrites) * write + Double(hour) * hourWrite
            + Double(twelveHourWrites) * twelveHourPrice
        return (prompt + cache + Double(t.generated) * output) / 1_000_000
    }

    struct Quote: Sendable {
        let cost: Double
        let surcharge: Double?
        let cacheCost: Double
        let cacheSavings: Double
    }

    // Both ingestion and repricing use the event time and the full prompt
    // of one request. A different logged amount cannot be broken down.
    static func quote(
        _ model: String, at date: Date, tokens: Tokens, hourWrites: Int, matching loggedUSD: Double?,
        catalog: PricingCatalog? = activeCatalog
    ) -> Quote? {
        assess(
            model, at: date, tokens: tokens, hourWrites: hourWrites, twelveHourWrites: 0, matching: loggedUSD,
            catalog: catalog
        ).quote
    }

    static func assess(
        _ model: String, at date: Date, tokens: Tokens, hourWrites: Int, twelveHourWrites: Int,
        matching loggedUSD: Double?, catalog: PricingCatalog? = activeCatalog
    ) -> (rule: Rule?, quote: Quote?) {
        guard var rule = match(model, prompt: tokens.prompt, at: date, catalog: catalog) else { return (nil, nil) }
        let rate = rule.rate
        if tokens.write > 0 && rate.quotedWrite == nil { rule.derivedWrite = rate.shortWritePrice(for: rule.key) }
        if twelveHourWrites > 0 { rule.twelveHourPrice = rate.twelveHourPrice(for: rule.key, above: rule.above) }

        func amount(_ card: RateCard, twelve: Double?) -> Double? {
            guard tokens.read == 0 || card.quotedRead != nil,
                twelveHourWrites == 0 || twelve != nil,
                tokens.write == twelveHourWrites || (tokens.write == hourWrites && card.quotedHour != nil)
                    || card.shortWritePrice(for: rule.key) != nil
            else { return nil }
            return card.cost(
                tokens, hourWrites: hourWrites, twelveHourWrites: twelveHourWrites,
                twelveHourPrice: twelve ?? 0)
        }
        guard let cost = amount(rate, twelve: rule.twelveHourPrice) else { return (rule, nil) }
        if let loggedUSD, abs(cost - loggedUSD) >= 0.000_000_000_5 { return (nil, nil) }
        var surcharge: Double?
        if rule.above != nil, let base = lookup(model, prompt: 0, at: date, catalog: catalog), rate != base,
            let ordinary = amount(base, twelve: base.twelveHourPrice(for: rule.key, above: nil))
        {
            surcharge = cost - ordinary
        }
        let quote = Quote(
            cost: cost, surcharge: surcharge,
            cacheCost: rate.cost(
                Tokens(read: tokens.read, write: tokens.write), hourWrites: hourWrites,
                twelveHourWrites: twelveHourWrites, twelveHourPrice: rule.twelveHourPrice ?? 0),
            cacheSavings: Double(tokens.read) * (rate.input - rate.read) / 1_000_000)
        return (rule, quote)
    }
}
