import Foundation
import os

// USD per million tokens at standard rates. Remote PricingCatalog takes precedence;
// built-in entries serve as offline fallback. See docs/SOURCES.md.
nonisolated struct RateCard: Codable, Equatable, Sendable {
    static let builtinRevision = "2026-12-23.2"
    private static let catalogLock = OSAllocatedUnfairLock<PricingCatalog?>(initialState: nil)
    static var activeCatalog: PricingCatalog? {
        get { catalogLock.withLock { $0 } }
        set { catalogLock.withLock { $0 = newValue } }
    }
    static func revision(for catalog: PricingCatalog? = activeCatalog) -> String {
        catalog.map { "\(builtinRevision)+\($0.revision)" } ?? builtinRevision
    }
    static var revision: String { revision(for: activeCatalog) }
    static let geminiFlashChange = Date(timeIntervalSince1970: 1_798_761_600)  // 2027-01-01 UTC
    static let geminiFlashModels: Set<String> = ["gemini-3.7-flash", "gemini-3.8-flash", "gemini-3.8-flash-n"]
    static let originalFlashRate = RateCard(0.75, 3.75, 0.075)
    let input: Double
    let output: Double
    let read: Double
    let write: Double
    let hourWrite: Double

    init(_ input: Double, _ output: Double, _ read: Double, write: Double? = nil, hour: Double? = nil) {
        self.input = input
        self.output = output
        self.read = read
        self.write = write ?? input
        self.hourWrite = hour ?? self.write
    }

    static func lookup(
        _ model: String, prompt: Int, at date: Date, catalog: PricingCatalog? = activeCatalog
    ) -> RateCard? {
        if let remote = catalog?.lookup(model, prompt: prompt, at: date) {
            return remote
        }
        return builtinLookup(model, prompt: prompt, at: date)
    }

    private static func builtinLookup(_ model: String, prompt: Int, at date: Date) -> RateCard? {
        var name = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if name.hasPrefix("antigravity-") { name.removeFirst("antigravity-".count) }
        if name.hasPrefix("claude-") {
            name = name.replacingOccurrences(of: ".", with: "-")
            for suffix in ["[1m]", "-thinking", "-low", "-medium", "-high", "-xhigh", "-max"]
            where name.hasSuffix(suffix) {
                name.removeLast(suffix.count)
            }
            if name.count > 9, name.suffix(8).allSatisfy(\.isNumber), name.dropLast(8).hasSuffix("-") {
                name.removeLast(9)
            }
        }
        if name.hasPrefix("gemini-") {
            for suffix in [
                "-tiered-xhigh", "-tiered-high", "-tiered-medium", "-tiered-low", "-tiered-minimal",
                "-xhigh", "-high", "-medium", "-low", "-minimal", "-preview",
            ] where name.hasSuffix(suffix) {
                name.removeLast(suffix.count)
                break
            }
        }
        let rate: RateCard
        let long = prompt > builtinContextThreshold(name)
        switch name {
        case "claude-opus-5-6", "claude-opus-5-5": rate = RateCard(4, 20, 0.20, write: 5, hour: 8)
        case "claude-sonnet-5-6", "claude-sonnet-5-5": rate = RateCard(2, 10, 0.10, write: 2.5, hour: 4)
        case "claude-haiku-5-5":
            rate =
                long
                ? RateCard(0.50, 2.50, 0.05, write: 0.625, hour: 1)
                : RateCard(0.10, 0.50, 0.01, write: 0.125, hour: 0.20)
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
        case "gpt-6.3-astra", "gpt-6.2-astra":
            rate = long ? RateCard(16, 60, 0.8, write: 20) : RateCard(8, 40, 0.40, write: 10)
        case "gpt-6-astra":
            rate = long ? RateCard(20, 75, 2, write: 25) : RateCard(10, 50, 1, write: 12.5)
        case "gpt-6.1-sol", "gpt-6.2-sol":
            rate = long ? RateCard(4, 15, 0.2, write: 5) : RateCard(2, 10, 0.10, write: 2.5)
        case "gpt-6-sol":
            rate = long ? RateCard(4, 15, 0.40, write: 5) : RateCard(2, 10, 0.20, write: 2.5)
        case "gpt-6.1-terra":
            rate = long ? RateCard(2, 7.5, 0.1, write: 2.5) : RateCard(1, 5, 0.05, write: 1.25)
        case "gpt-6-luna":
            rate = long ? RateCard(0.2, 0.75, 0.02, write: 0.25) : RateCard(0.1, 0.5, 0.01, write: 0.125)
        case "gpt-5.6-sol":
            rate = long ? RateCard(10, 45, 1, write: 12.5) : RateCard(5, 30, 0.50, write: 6.25)
        case "gpt-5.6-terra":
            rate = long ? RateCard(4, 18, 0.40, write: 5) : RateCard(2, 12, 0.20, write: 2.5)
        case "gpt-5.6-luna":
            rate = long ? RateCard(0.4, 1.8, 0.04, write: 0.5) : RateCard(0.2, 1.2, 0.02, write: 0.25)
        case "gpt-5.5": rate = long ? RateCard(10, 45, 1) : RateCard(5, 30, 0.50)
        case "gpt-5.4": rate = long ? RateCard(5, 22.5, 0.50) : RateCard(2.5, 15, 0.25)
        case "gpt-5.3-codex", "gpt-5.2-codex", "gpt-5.2": rate = RateCard(1.75, 14, 0.175)
        case "gpt-5.4-mini": rate = RateCard(0.75, 4.5, 0.075)
        case "gpt-5.4-nano": rate = RateCard(0.20, 1.25, 0.02)
        case "gpt-5.1": rate = RateCard(1.25, 10, 0.125)
        case "gpt-4.1": rate = RateCard(2, 8, 0.50)
        case "gpt-4.1-mini": rate = RateCard(0.40, 1.60, 0.10)
        case "gpt-4o": rate = RateCard(2.50, 10, 1.25)
        case "gpt-4o-mini": rate = RateCard(0.15, 0.60, 0.075)
        case "gemini-3-flash", "gemini-3-flash-preview": rate = RateCard(0.50, 3, 0.05)
        case _ where geminiFlashModels.contains(name):
            rate = date >= geminiFlashChange ? RateCard(1.5, 7.5, 0.15) : originalFlashRate
        case "gemini-helium", "gemini-4-helium", "gemini-4-hydrogen":
            rate = RateCard(1.5, 7.5, 0.075)
        case "gemini-4-carbon": rate = RateCard(4, 20, 0.20)
        case "gemini-4-neon": rate = RateCard(3, 15, 0.15)
        case "glm-5.4", "glm-5.3", "glm-5.2", "glm-5.1": rate = RateCard(1.4, 4.4, 0.26)
        case "glm-5.3-flash": rate = RateCard(0.15, 0.5, 0.03)
        case "glm-5.3-flashx": rate = RateCard(0.37, 1.25, 0.075)
        case "glm-5": rate = RateCard(1, 3.2, 0.2)
        case "glm-4.7", "glm-4.6": rate = RateCard(0.6, 2.2, 0.11)
        case "kimi-k3", "k3", "k3-256k": rate = RateCard(3, 15, 0.30, hour: 6)
        case "kimi-k3.1-pro", "k3.1-pro": rate = RateCard(2, 10, 0.20, hour: 4)
        case "kimi-k3.1-pro-highspeed", "k3.1-pro-highspeed": rate = RateCard(4, 20, 0.20, hour: 8)
        case "minimax-m4": rate = RateCard(0.8, 3.1, 0.05)
        case "hy4-preview", "hy4": rate = RateCard(0.834, 2.501, 0.042)
        default: return scheduledRate(name, at: date)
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
        if let remote = catalog?.contextTiers(model) { return remote }
        let threshold = builtinContextThreshold(model)
        guard let long = builtinLookup(model, prompt: threshold + 1, at: date),
            long != builtinLookup(model, prompt: 0, at: date)
        else { return [:] }
        return [threshold: long]
    }

    static func contextThreshold(_ model: String, catalog: PricingCatalog? = activeCatalog) -> Int {
        catalog?.contextThreshold(model) ?? builtinContextThreshold(model)
    }

    private static func builtinContextThreshold(_ model: String) -> Int {
        model.lowercased().contains("claude-haiku") ? 100_000 : 272_000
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

    func cost(_ t: Tokens, hourWrites: Int) -> Double {
        let hour = min(max(0, hourWrites), t.write)
        let prompt = Double(t.input) * input + Double(t.read) * read
        let cache = Double(t.write - hour) * write + Double(hour) * hourWrite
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
        guard let rate = lookup(model, prompt: tokens.prompt, at: date, catalog: catalog) else { return nil }
        let cost = rate.cost(tokens, hourWrites: hourWrites)
        if let loggedUSD, abs(cost - loggedUSD) >= 0.000_000_000_5 { return nil }
        var surcharge: Double?
        if tokens.prompt > contextThreshold(model, catalog: catalog),
            let base = lookup(model, prompt: 0, at: date, catalog: catalog), rate != base
        {
            surcharge = cost - base.cost(tokens, hourWrites: hourWrites)
        }
        return Quote(
            cost: cost, surcharge: surcharge,
            cacheCost: rate.cost(Tokens(read: tokens.read, write: tokens.write), hourWrites: hourWrites),
            cacheSavings: Double(tokens.read) * (rate.input - rate.read) / 1_000_000)
    }
}
