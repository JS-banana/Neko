import Foundation
import Testing

// Only "make prices" supplies the public tables and catalogs. The test process
// never makes requests, writes to the price list or reads any user data.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NEKO_PRICE_TABLES"] != nil))
struct OfficialPricingTests {
    private func document(_ name: String) throws -> String {
        let folder = try #require(ProcessInfo.processInfo.environment["NEKO_PRICE_TABLES"])
        return try String(contentsOf: URL(filePath: folder).appending(path: name), encoding: .utf8)
    }

    private func table(in text: String, after heading: String, prefix: String) throws -> [[String]] {
        let section = try #require(text.range(of: heading))
        return text[section.upperBound...].split(whereSeparator: \.isNewline)
            .prefix { !$0.hasPrefix("##") }
            .filter { $0.hasPrefix(prefix) }
            .map { $0.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
    }

    private func price(_ value: String) throws -> Double {
        let usd = try #require(value.split(separator: " ").first)
        try #require(usd.first == "$")
        return try #require(Double(usd.dropFirst()))
    }

    @Test func builtinRates() throws {
        try openAIStandardTextRates(catalog: nil)
        try claudeTextAndCacheRates(catalog: nil)
    }

    @Test func mergedRates() throws {
        let folder = try #require(ProcessInfo.processInfo.environment["NEKO_PRICE_TABLES"])
        let url = URL(filePath: folder)
        let catalog = try PricingCatalog.parse(
            openRouter: Data(contentsOf: url.appending(path: "openrouter.json")),
            modelsDev: Data(contentsOf: url.appending(path: "models-dev.json")))
        try openAIStandardTextRates(catalog: catalog)
        try claudeTextAndCacheRates(catalog: catalog)

        // Check effective prices on the downloaded data as well as the small offline fixtures.
        let change = RateCard.geminiFlashChange
        let monday = try #require(Timestamp.parse("2026-12-14T02:00:00Z"))
        for (model, dates) in [
            ("gemini-3.8-flash", [change.addingTimeInterval(-1), change]),
            ("deepseek-v4-pro", [monday, monday.addingTimeInterval(36_000)]),
            ("deepseek-flash", [monday, monday.addingTimeInterval(36_000)]),
        ] {
            for date in dates {
                let expected = try #require(RateCard.lookup(model, prompt: 1, at: date, catalog: nil))
                #expect(catalog.lookup(model, prompt: 1, at: date)?.input == expected.input, "\(model) at \(date)")
            }
        }
        for model in ["claude-opus-4-5-20251101", "claude-haiku-4-5-20251001"] {
            let expected = try #require(RateCard.lookup(model, prompt: 1, at: monday, catalog: nil))
            #expect(catalog.lookup(model, prompt: 1, at: monday)?.hourWrite == expected.hourWrite, "\(model) 1h")
        }
        let tiers = try #require(catalog.contextTiers("qwen3-coder-flash"))
        #expect(tiers.keys.sorted() == [32_000, 128_000, 256_000])
        #expect(catalog.lookup("qwen3-coder-flash", prompt: 260_000, at: monday) == tiers[256_000])
    }

    private func openAIStandardTextRates(catalog: PricingCatalog?) throws {
        let source = try document("openai.md")
        let limit = RateCard.contextThreshold("gpt-6.3-astra", catalog: catalog)
        #expect(source.contains("up to \(limit.formatted(.number.locale(Locale(identifier: "en_US")))) input tokens"))
        let rows = try table(in: source, after: "### Standard pricing data", prefix: "| gpt-")
        var verified = Set<String>()
        for row in rows {
            try #require(row.count == 11 || row.count == 4)
            let model = String(row[0].prefix { $0 != " " })
            // No cache price is published for some Pro models. Do not infer it.
            if row[3] == "-" {
                #expect(
                    RateCard.lookup(model, prompt: 0, at: .now, catalog: catalog) == nil, "\(model) lacks a cache rate")
                continue
            }
            for start in row.count == 11 ? [1, 6] : [1] {
                let prompt = start == 1 ? limit : limit + 1
                guard let rate = RateCard.lookup(model, prompt: prompt, at: .now, catalog: catalog) else {
                    Issue.record("Missing \(model) at \(prompt) input tokens")
                    continue
                }
                let expected = try row[start...start + 2].map(price)
                #expect([rate.input, rate.output, rate.read] == expected, "\(model) at \(prompt)")
                if row.count == 11 && row[start + 3] != "-" {
                    let write = try price(row[start + 3])
                    #expect(rate.write == write, "\(model) 30m write at \(prompt)")
                }
            }
            verified.insert(model)
        }
        #expect(verified.count >= 21, "Standard text price table is incomplete")
    }

    private func claudeTextAndCacheRates(catalog: PricingCatalog?) throws {
        let source = try document("claude.md")
        let rows = try table(in: source, after: "## Model pricing", prefix: "| Claude ")
        var verified = Set<String>()
        for row in rows {
            try #require(row.count == 6)
            let model = row[0].components(separatedBy: " (")[0].lowercased().replacingOccurrences(of: " ", with: "-")
            let limit = RateCard.contextThreshold(model, catalog: catalog)
            let prompt = row[0].contains("prompts over") ? limit + 1 : limit
            if row[0].contains("prompts") {
                #expect(row[0].contains(limit.formatted(.number.locale(Locale(identifier: "en_US")))))
            }
            guard let rate = RateCard.lookup(model, prompt: prompt, at: .now, catalog: catalog) else {
                Issue.record("Missing \(model) at \(prompt) input tokens")
                continue
            }
            let expected = try row.dropFirst().map(price)
            #expect(
                [rate.input, rate.write, rate.hourWrite, rate.read, rate.output] == expected, "\(model) at \(prompt)")
            verified.insert("\(model)/\(prompt)")
        }
        #expect(verified.count >= 22, "Claude model table is incomplete")
    }
}
