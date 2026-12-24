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
        try standardEstimates(catalog: nil)
    }

    @Test func mergedRates() async throws {
        let folder = try #require(ProcessInfo.processInfo.environment["NEKO_PRICE_TABLES"])
        let url = URL(filePath: folder)
        let router = try Data(contentsOf: url.appending(path: "openrouter.json"))
        let dev = try Data(contentsOf: url.appending(path: "models-dev.json"))
        let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: dev)
        print(
            "OpenRouter \(catalog.routerModels.count), models.dev \(catalog.devModels.count), merged \(catalog.entries.count) · \(catalog.revision)"
        )
        let refreshed = try PricingCatalog.parse(openRouter: router, modelsDev: dev, replacing: catalog)
        #expect(refreshed.revision == catalog.revision)
        try await UsageTests().checkHistoricalRepricing(using: refreshed)
        try openAIStandardTextRates(catalog: catalog)
        try claudeTextAndCacheRates(catalog: catalog)

        try standardEstimates(catalog: catalog)
        // models.dev, Alibaba Global. Check the complete request on each side of every boundary.
        let model = "qwen3-coder-flash"
        #expect(catalog.contextTiers(model)?.keys.sorted() == [32_000, 128_000, 256_000])
        for (size, input, output, read) in [
            (32_000, 0.3, 1.5, 0.06), (32_001, 0.5, 2.5, 0.1), (128_000, 0.5, 2.5, 0.1),
            (128_001, 0.8, 4, 0.16), (256_000, 0.8, 4, 0.16), (256_001, 1.6, 9.6, 0.32),
        ] {
            let tokens = Tokens(input: size - 1, output: 1, read: 1)
            let quote = try #require(
                RateCard.quote(model, at: .now, tokens: tokens, hourWrites: 0, matching: nil, catalog: catalog))
            #expect(abs(quote.cost - (Double(size - 1) * input + output + read) / 1_000_000) < 1e-12)
        }
    }

    // Independent expectations from the supplier references in SOURCES.md.
    // The legacy feeds lack effective dates and some TTLs. Exercise the resolved
    // standard estimate and require a model in the downloaded inputs as well.
    private func standardEstimates(catalog: PricingCatalog?) throws {
        let change = try #require(Timestamp.parse("2027-01-01T00:00:00Z"))
        let monday = try #require(Timestamp.parse("2026-12-14T02:00:00Z"))
        func rate(_ model: String, _ date: Date) throws -> RateCard {
            if let catalog {
                try #require(PricingCatalog.candidates(for: model).contains { catalog.entries[$0] != nil }, "\(model)")
                return try #require(catalog.lookup(model, prompt: 1, at: date))
            }
            return try #require(RateCard.lookup(model, prompt: 1, at: date, catalog: nil))
        }
        for name in ["gemini-3.6-flash", "gemini-3.7-flash", "gemini-3.8-flash"] {
            for (date, expected) in [
                (change.addingTimeInterval(-1), [0.75, 3.75, 0.075]), (change, [1.5, 7.5, 0.15]),
            ] {
                let card = try rate(name, date)
                #expect([card.input, card.output, card.quotedRead] == expected, "\(name) at \(date)")
            }
        }
        for (model, peak, offPeak) in [
            ("deepseek-v4-pro", [1.32, 3.96, 0.044], [0.66, 1.98, 0.022]),
            ("deepseek-flash", [0.3, 1.2, 0.006], [0.15, 0.6, 0.003]),
        ] {
            for (date, expected) in [(monday, peak), (monday.addingTimeInterval(36_000), offPeak)] {
                let card = try rate(model, date)
                #expect([card.input, card.output, card.quotedRead] == expected, "\(model) at \(date)")
            }
        }
        for (model, short, hour) in [
            ("claude-opus-4-5-20251101", 6.25, 10.0), ("claude-haiku-4-5-20251001", 1.25, 2),
            ("kimi-k3", 3, 6), ("kimi-k3.1-pro", 2, 4), ("kimi-k3.1-pro-highspeed", 4, 8),
        ] {
            let card = try rate(model, monday)
            #expect(card.quotedWrite == short && card.quotedHour == hour, "\(model) cache TTL")
        }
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
                    let twelve = try price(row[start + 4])
                    #expect(
                        rate.twelveHourPrice(for: model, above: start == 1 ? nil : limit) == twelve,
                        "\(model) 12h at \(prompt)")
                } else if row.count == 11 {
                    #expect(rate.write == rate.input && rate.hourWrite == rate.input, "\(model) fallback at \(prompt)")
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
