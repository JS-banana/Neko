import CryptoKit
import Foundation

nonisolated enum Agent: String, CaseIterable, Codable, Identifiable, Sendable {
    case claude, codex, agy, pi, dsh, zcode, kimi, opencode, hermes, cursor, workbuddy, gemini
    var id: Self { self }

    var title: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .agy: "Antigravity CLI"
        case .pi: "Pi"
        case .dsh: "DeepSeek Harness"
        case .zcode: "ZCode"
        case .kimi: "Kimi Code"
        case .opencode: "OpenCode"
        case .hermes: "Hermes Agent"
        case .cursor: "Cursor"
        case .workbuddy: "WorkBuddy"
        case .gemini: "Gemini CLI"
        }
    }

    var location: String {
        switch self {
        case .claude: "~/.claude/projects"
        case .codex: "~/.codex/{sessions,archived_sessions}"
        case .agy: "~/.gemini/antigravity-cli/{conversations,brain}"
        case .pi: "~/.pi/agent/sessions"
        case .dsh: "~/.dsh/sessions"
        case .zcode: L10n.text("~/.zcode/cli/db/db.sqlite 或 ~/.zcode/projects")
        case .kimi: L10n.list(["~/.kimi-code/sessions", "~/.kimi/sessions"])
        case .opencode: "~/.local/share/opencode"
        case .hermes: L10n.text("~/.hermes/state.db 及 profiles")
        case .cursor: L10n.text("用量导出文件及 ~/.config/tokens/cursor-cache")
        case .workbuddy: L10n.list(["~/.workbuddy/projects", "~/.workbuddy-ai/projects"])
        case .gemini: "~/.gemini/tmp/*/chats"
        }
    }
}

// The five buckets are mutually exclusive, even if a log embeds reasoning in output.
nonisolated struct Tokens: Equatable, Sendable, Codable {
    var input = 0
    var output = 0
    var read = 0
    var write = 0
    var reasoning = 0

    var prompt: Int { input + read + write }
    var generated: Int { output + reasoning }
    var total: Int { prompt + generated }
    var hitRate: Double? { prompt == 0 ? nil : Double(read) / Double(prompt) }

    // ZCode and WorkBuddy have both inclusive and additive historical
    // formats. A supplied total identifies which fields overlap.
    static func normalizingTotals(input: Int, output: Int, read: Int, write: Int, reasoning: Int, total: Int) -> Tokens
    {
        let i = validCount(input), o = validCount(output), r = validCount(read), w = validCount(write),
            g = validCount(reasoning)
        let cached = r + w
        let inclusive = total > 0 && total == i + o
        let inputIncludesCache = inclusive || (total > 0 && total == i + o + g && total != i + o + cached)
        let outputIncludesReasoning = inclusive || (total > 0 && total == i + o + cached)
        let reads = inputIncludesCache ? min(i, r) : r
        let writes = inputIncludesCache ? min(i - reads, w) : w
        let thinking = outputIncludesReasoning ? min(o, g) : g
        return Tokens(
            input: inputIncludesCache ? i - reads - writes : i,
            output: outputIncludesReasoning ? o - thinking : o, read: reads, write: writes, reasoning: thinking)
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        Tokens(
            input: lhs.input + rhs.input, output: lhs.output + rhs.output,
            read: lhs.read + rhs.read, write: lhs.write + rhs.write,
            reasoning: lhs.reasoning + rhs.reasoning
        )
    }
}

nonisolated enum PriceSource: Int, Sendable {
    case rateCard = 0, reported, clientEstimate, free

    static func client(model: String?, amount: Double?, fromProvider: Bool = false) -> PriceSource {
        let name = model?.lowercased() ?? ""
        if amount == 0 && (fromProvider || name.hasSuffix("-free") || name.hasSuffix(":free")) { return .free }
        return fromProvider ? .reported : .clientEstimate
    }
}

// A logged amount can differ from the public tariff. Only show a breakdown
// for calls whose total actually reconciles with those rates.
nonisolated struct Pricing: Equatable, Sendable {
    var reported = 0
    var clientEstimated = 0
    var free = 0
    var explained = 0
    var longRequests = 0
    var surcharge = 0.0
    var cacheCost = 0.0
    var cacheSavings = 0.0
    var twelveHourWrites = 0
    var unknownWrites = 0

    static func + (lhs: Self, rhs: Self) -> Self {
        Pricing(
            reported: lhs.reported + rhs.reported, clientEstimated: lhs.clientEstimated + rhs.clientEstimated,
            free: lhs.free + rhs.free, explained: lhs.explained + rhs.explained,
            longRequests: lhs.longRequests + rhs.longRequests, surcharge: lhs.surcharge + rhs.surcharge,
            cacheCost: lhs.cacheCost + rhs.cacheCost, cacheSavings: lhs.cacheSavings + rhs.cacheSavings,
            twelveHourWrites: lhs.twelveHourWrites + rhs.twelveHourWrites,
            unknownWrites: lhs.unknownWrites + rhs.unknownWrites
        )
    }
}

nonisolated struct Usage: Equatable, Sendable {
    var tokens = Tokens()
    var requests = 0
    var cost = 0.0
    var unpriced = 0
    var failures = 0
    var aggregates = 0
    var pricing = Pricing()

    var hasPrice: Bool { requests > unpriced }
    var partial: Bool { hasPrice && unpriced > 0 }
    var costPerMillion: Double? {
        guard unpriced == 0, tokens.total > 0, cost > 0 else { return nil }
        return cost * 1_000_000 / Double(tokens.total)
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        Usage(
            tokens: lhs.tokens + rhs.tokens, requests: lhs.requests + rhs.requests,
            cost: lhs.cost + rhs.cost, unpriced: lhs.unpriced + rhs.unpriced,
            failures: lhs.failures + rhs.failures, aggregates: lhs.aggregates + rhs.aggregates,
            pricing: lhs.pricing + rhs.pricing
        )
    }
}

nonisolated struct DailyUsage: Equatable, Sendable {
    let day: Date
    let agent: Agent
    let model: String
    let usage: Usage
}

nonisolated func fingerprint(_ value: String) -> String {
    Data(SHA256.hash(data: Data(value.utf8)).prefix(16)).base64EncodedString()
}

nonisolated struct Generation: Sendable {
    let key: String
    let date: Date
    let model: String
    let tokens: Tokens
    let rawModel: String?
    let provider: String?
    let fiveMinuteWrites: Int
    let hourWrites: Int
    let halfHourWrites: Int
    let twelveHourWrites: Int
    let rule: RateCard.Rule?

    // Provider labels can be user-defined URLs or account names. Keep only
    // known service IDs, never infer a billing identity from a model prefix.
    static func knownProvider(_ value: String?) -> String? {
        guard let key = value?.lowercased(),
            PricingCatalog.canonicalModelsDevProviders.contains(key) || key == "openrouter" || key == "z-ai"
        else { return nil }
        return key
    }
    let cost: Double?
    let source: PriceSource
    let aggregate: Bool
    let surcharge: Double?
    let cacheCost: Double?
    let cacheSavings: Double?

    init?(
        id: String, date: Date, model: String?, tokens: Tokens,
        rawModel: String? = nil, provider: String? = nil,
        fiveMinuteWrites: Int = 0, hourWrites: Int = 0, halfHourWrites: Int = 0, twelveHourWrites: Int = 0,
        reportedUSD: Double? = nil, priceSource: PriceSource = .reported,
        failed: Bool = false, aggregate: Bool = false
    ) {
        guard tokens.total > 0 || failed else { return nil }
        self.key = fingerprint(id)
        self.date = date
        self.aggregate = aggregate
        let name = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.model =
            name.isEmpty || name.utf8.count > 192 || name.contains(where: \.isNewline) || name.contains("\0")
            ? "未知模型" : name
        self.tokens = tokens
        self.provider = Self.knownProvider(provider)
        if let rawModel, rawModel != self.model, !rawModel.isEmpty, rawModel.utf8.count <= 192,
            !rawModel.contains(where: \.isNewline), !rawModel.contains("\0"), !rawModel.contains("://")
        {
            self.rawModel = rawModel
        } else {
            self.rawModel = nil
        }
        // Write lifetimes partition the write count. A malformed breakdown
        // supplies no duration evidence and must not inflate total input.
        if fiveMinuteWrites >= 0, hourWrites >= 0, halfHourWrites >= 0, twelveHourWrites >= 0,
            fiveMinuteWrites <= tokens.write, hourWrites <= tokens.write - fiveMinuteWrites,
            halfHourWrites <= tokens.write - fiveMinuteWrites - hourWrites,
            twelveHourWrites <= tokens.write - fiveMinuteWrites - hourWrites - halfHourWrites
        {
            self.fiveMinuteWrites = fiveMinuteWrites
            self.hourWrites = hourWrites
            self.halfHourWrites = halfHourWrites
            self.twelveHourWrites = twelveHourWrites
        } else {
            self.fiveMinuteWrites = 0
            self.hourWrites = 0
            self.halfHourWrites = 0
            self.twelveHourWrites = 0
        }
        let logged: Double?
        if tokens.total == 0 {
            self.source = .rateCard
            logged = nil
        } else if let reportedUSD, reportedUSD.isFinite, reportedUSD > 0 {
            self.source = priceSource
            logged = reportedUSD
        } else if priceSource == .free {
            self.source = .free
            logged = 0
        } else {
            self.source = .rateCard
            logged = nil
        }
        let result =
            aggregate || tokens.total == 0 || source == .free
            ? nil
            : RateCard.assess(
                self.model, at: date, tokens: tokens, hourWrites: self.hourWrites,
                twelveHourWrites: self.twelveHourWrites, matching: logged)
        rule = result?.rule
        let quote = result?.quote
        cost = logged ?? quote?.cost
        surcharge = quote?.surcharge
        cacheCost = quote?.cacheCost
        cacheSavings = quote?.cacheSavings
    }
}

nonisolated struct SourceStatus: Equatable, Sendable {
    var files = 0
    var failed = 0
    var skippedLines = 0
    var accessible = true
    var latest: Date?

    var incomplete: Bool { !accessible || failed > 0 || skippedLines > 0 }
}

nonisolated struct Snapshot: Sendable {
    var days: [DailyUsage] = []
    var sources: [Agent: SourceStatus] = [:]
    var quotas: [Quota] = []
    var scannedAt: Date?
    var rateCardRevision = RateCard.revision
    var incomplete: Bool { sources.values.contains(where: \.incomplete) }
}

extension Sequence where Element == DailyUsage {
    nonisolated var totalUsage: Usage { reduce(Usage()) { $0 + $1.usage } }
}
