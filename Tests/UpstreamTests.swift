import Foundation
import Testing

extension UsageTests {
    private var examples: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Tokens/examples")
    }

    private var replayDirectory: URL? {
        ProcessInfo.processInfo.environment["NEKO_REPLAY_DIR"].map { URL(filePath: $0) }
    }

    func comparisonCatalog() throws -> PricingCatalog {
        let quotes = try Data(contentsOf: examples.appending(path: "quotes.json"))
        let entries = try PricingCatalog.parseModelsDev(quotes)
        return PricingCatalog.merge(openRouter: [:], modelsDev: entries)
    }

    @Test func offlineStandardRatesCoverEveryReviewedTier() throws {
        let date = try #require(Timestamp.parse("2026-12-14T12:00:00Z"))
        for (name, model) in StandardRates.prices {
            let keys = model.tiers.keys.sorted()
            for size in [0] + keys.flatMap({ [$0, $0 + 1] }) {
                let expected = model.resolve(prompt: size, at: date)
                #expect(RateCard.lookup(name, prompt: size, at: date, catalog: nil) == expected, "\(name) at \(size)")
            }
        }
        let qwen = RateCard.quote(
            "qwen3-coder-flash", at: date, tokens: Tokens(input: 300_000), hourWrites: 0, matching: nil,
            catalog: nil)
        #expect(qwen?.cost == 0.48)
        #expect(
            RateCard.lookup("gemini-3.7-flash", prompt: 1, at: date, catalog: nil) == StandardRates.promotionalFlash)
    }

    // Both offline Rust probes read these exact requests and public price fields.
    @Test func fixedRequestPricesMatchSupplierExamples() throws {
        struct Request: Decodable {
            let id, model: String
            let tokens: [Int]
            let at: String?
            let hour, count: Int?
            let usd: Double?
        }
        let inputs = try Data(contentsOf: examples.appending(path: "requests.json"))
        let catalog = try comparisonCatalog()
        var rows = "id,model,requests,expected_usd,total_usd,revision\n"
        for request in try JSONDecoder().decode([Request].self, from: inputs) {
            let date = try #require(Timestamp.parse(request.at ?? "2026-12-14T12:00:00Z"))
            let t = request.tokens
            try #require(t.count == 5)
            let tokens = Tokens(input: t[0], output: t[1], read: t[2], write: t[3], reasoning: t[4])
            let quote = RateCard.quote(
                request.model, at: date, tokens: tokens, hourWrites: request.hour ?? 0, matching: nil,
                catalog: catalog)
            let count = request.count ?? 1
            let total = quote.map { $0.cost * Double(count) }
            if let usd = request.usd {
                let actual = try #require(total, "\(request.id)")
                #expect(abs(actual - usd) < 1e-12, "\(request.id)")
            } else {
                #expect(quote == nil, "\(request.id)")
            }
            rows += "\(request.id),\(request.model),\(count),"
            rows += (request.usd?.description ?? "") + "," + (total?.description ?? "")
            rows += ",\(RateCard.revision(for: catalog))\n"
        }
        if let replayDirectory {
            try rows.write(to: replayDirectory.appending(path: "neko.prices.csv"), atomically: true, encoding: .utf8)
        }
    }

    // Only the explicitly selected synthetic files are shared. The SQLite index,
    // cursor state and private identifiers never leave the temporary test home.
    func saveReplay(_ name: String, file: URL, index: URL) throws {
        guard let folder = replayDirectory else { return }
        let target = folder.appending(path: name).appendingPathExtension(file.pathExtension)
        if file.pathExtension == "db" {
            try SQLite(file).execute("PRAGMA wal_checkpoint(TRUNCATE)")
        }
        try FileManager.default.copyItem(at: file, to: target)
        let db = try SQLite(index.appending(path: UsageStore.filename), readOnly: true)
        let query = try db.prepare(
            """
            SELECT time,model,input,output,read,write,reasoning,hour_writes,aggregate_record,price_source,cost
            FROM events ORDER BY time,model,cost
            """)
        var rows = "unix,model,input,output,read,write,reasoning,hour,aggregate,source,usd\n"
        while try query.step() {
            rows += (0..<11).map { query.text(Int32($0)) }.joined(separator: ",") + "\n"
        }
        try rows.write(to: folder.appending(path: name + ".neko.csv"), atomically: true, encoding: .utf8)
    }
}
