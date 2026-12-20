import Foundation
import Testing

// Only "make prices" supplies these two public Markdown files. The test process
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

    @Test func openAIStandardTextRates() throws {
        let source = try document("openai.md")
        let limit = RateCard.contextThreshold("gpt-6.3-astra")
        #expect(source.contains("up to \(limit.formatted(.number.locale(Locale(identifier: "en_US")))) input tokens"))
        let rows = try table(in: source, after: "### Standard pricing data", prefix: "| gpt-")
        var verified = Set<String>()
        for row in rows {
            try #require(row.count == 11 || row.count == 4)
            let model = String(row[0].prefix { $0 != " " })
            // No cache price is published for some Pro models. Do not infer it.
            if row[3] == "-" {
                #expect(RateCard.lookup(model, prompt: 0, at: .now) == nil, "\(model) lacks a cache rate")
                continue
            }
            for start in row.count == 11 ? [1, 6] : [1] {
                let prompt = start == 1 ? limit : limit + 1
                guard let rate = RateCard.lookup(model, prompt: prompt, at: .now) else {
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

    @Test func claudeTextAndCacheRates() throws {
        let source = try document("claude.md")
        let rows = try table(in: source, after: "## Model pricing", prefix: "| Claude ")
        var verified = Set<String>()
        for row in rows {
            try #require(row.count == 6)
            let model = row[0].components(separatedBy: " (")[0].lowercased().replacingOccurrences(of: " ", with: "-")
            let limit = RateCard.contextThreshold(model)
            let prompt = row[0].contains("prompts over") ? limit + 1 : limit
            if row[0].contains("prompts") {
                #expect(row[0].contains(limit.formatted(.number.locale(Locale(identifier: "en_US")))))
            }
            guard let rate = RateCard.lookup(model, prompt: prompt, at: .now) else {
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
