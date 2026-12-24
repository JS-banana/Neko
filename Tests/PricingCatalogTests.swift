import Foundation
import Testing

struct PricingCatalogTests {
    private let openRouterFixture = """
        {
          "data": [
            {
              "id": "google/gemini-helium",
              "pricing": {
                "prompt": "0.0000015",
                "completion": "0.0000075",
                "input_cache_read": "0.000000075"
              }
            },
            {
              "id": "~google/gemini-helium-latest",
              "pricing": {
                "prompt": "0.000009",
                "completion": "0.000009",
                "input_cache_read": "0.000009"
              }
            },
            {
              "id": "google/gemini-helium:free",
              "pricing": { "prompt": "0", "completion": "0" }
            },
            {
              "id": "google/gemini-helium:batch",
              "pricing": { "prompt": "0.00000075", "completion": "0.00000375" }
            },
            {
              "id": "anthropic/claude-opus-5.6",
              "pricing": {
                "prompt": "0.000004",
                "completion": "0.00002",
                "input_cache_read": "0.0000002",
                "input_cache_write": "0.000005",
                "input_cache_write_1h": "0.000008"
              }
            },
            {
              "id": "openai/gpt-6.3-astra",
              "pricing": {
                "prompt": "0.000008",
                "completion": "0.00004",
                "input_cache_read": "0.0000004",
                "input_cache_write": "0.00001",
                "overrides": [
                  {
                    "min_prompt_tokens": 272000,
                    "prompt": "0.000016",
                    "completion": "0.00006",
                    "input_cache_read": "0.0000008",
                    "input_cache_write": "0.00002"
                  }
                ]
              }
            },
            {
              "id": "deepseek/deepseek-v4.1-flash-1214",
              "pricing": {
                "prompt": "0.0000003",
                "completion": "0.0000012",
                "input_cache_read": "0.000000006",
                "overrides": [
                  {
                    "utc_days": ["saturday", "sunday"],
                    "prompt": "0.00000015",
                    "completion": "0.0000006",
                    "input_cache_read": "0.000000003"
                  },
                  {
                    "utc_days": ["monday", "tuesday", "wednesday", "thursday", "friday"],
                    "utc_start": 100,
                    "utc_end": 400,
                    "prompt": "0.0000003",
                    "completion": "0.0000012",
                    "input_cache_read": "0.000000006"
                  },
                  {
                    "utc_days": ["monday", "tuesday", "wednesday", "thursday", "friday"],
                    "utc_start": 1000,
                    "utc_end": 0,
                    "prompt": "0.00000015",
                    "completion": "0.0000006",
                    "input_cache_read": "0.000000003"
                  }
                ]
              }
            },
            {
              "id": "deepseek/deepseek-v4-pro",
              "pricing": {
                "prompt": "0.0000008",
                "completion": "0.0000015",
                "input_cache_read": "0.0000002"
              }
            },
            {
              "id": "deepseek/deepseek-v4-pro-0813",
              "pricing": {
                "prompt": "0.00000132",
                "completion": "0.00000396",
                "input_cache_read": "0.000000044",
                "overrides": [
                  {
                    "utc_days": ["monday"],
                    "utc_start": 100,
                    "utc_end": 400,
                    "prompt": "0.00000132",
                    "completion": "0.00000396",
                    "input_cache_read": "0.000000044"
                  },
                  {
                    "utc_days": ["saturday", "sunday"],
                    "prompt": "0.00000066",
                    "completion": "0.00000198",
                    "input_cache_read": "0.000000022"
                  }
                ]
              }
            },
            {
              "id": "future/future-brand-model-v9",
              "pricing": {
                "prompt": "0.000002",
                "completion": "0.00001",
                "input_cache_read": "0.0000002"
              }
            }
          ]
        }
        """

    private let modelsDevFixture = """
        {
          "sensenova": {
            "models": {
              "glm-5.4": { "cost": { "input": 0, "output": 0, "cache_read": 0 } }
            }
          },
          "thirdparty-relay": {
            "models": {
              "future-brand-model-v9": { "cost": { "input": 99, "output": 99 } }
            }
          },
          "zai": {
            "models": {
              "glm-5.4": { "cost": { "input": 1.4, "output": 4.4, "cache_read": 0.26, "cache_write": 0 } }
            }
          },
          "anthropic": {
            "models": {
              "claude-opus-5-6": {
                "cost": { "input": 4, "output": 20, "cache_read": 0.2, "cache_write": 5 }
              }
            }
          },
          "openai": {
            "models": {
              "gpt-6.3-astra": {
                "cost": {
                  "input": 8,
                  "output": 40,
                  "cache_read": 0.4,
                  "cache_write": 10,
                  "tiers": [
                    {
                      "tier": { "type": "context", "size": 272000 },
                      "input": 16,
                      "output": 60,
                      "cache_read": 0.8,
                      "cache_write": 20
                    }
                  ]
                }
              }
            }
          }
        }
        """

    @Test func parsesAndMergesOpenRouterAndModelsDevFixtures() throws {
        let orEntries = try PricingCatalog.parseOpenRouter(Data(openRouterFixture.utf8))
        let mdEntries = try PricingCatalog.parseModelsDev(Data(modelsDevFixture.utf8))
        let mondayPeak = try #require(Timestamp.parse("2026-12-14T02:00:00Z"))
        let mondayOff = try #require(Timestamp.parse("2026-12-14T12:00:00Z"))

        // Skips :free / :batch and ignores ~ alias overwriting canonical key.
        #expect(orEntries["gemini-helium:free"] == nil)
        #expect(orEntries["gemini-helium:batch"] == nil)
        #expect(orEntries["gemini-helium"]?.base == RateCard(1.5, 7.5, 0.075))

        // Models.dev ignores non-canonical providers and treats cache_write 0 as input rate.
        #expect(mdEntries["glm-5.4"]?.base == RateCard(1.4, 4.4, 0.26, write: 1.4))
        #expect(mdEntries["future-brand-model-v9"] == nil)

        let catalog = PricingCatalog.merge(openRouter: orEntries, modelsDev: mdEntries)
        // Official models.dev base + preserved OpenRouter 1h cache write.
        #expect(catalog.lookup("claude-opus-5-6", prompt: 1, at: mondayPeak) == RateCard(4, 20, 0.2, write: 5, hour: 8))
        // Context tier preserved.
        #expect(catalog.lookup("gpt-6.3-astra", prompt: 272_000, at: mondayPeak)?.input == 8)
        #expect(catalog.lookup("gpt-6.3-astra", prompt: 272_001, at: mondayPeak)?.input == 16)
        #expect(catalog.contextThreshold("gpt-6.3-astra") == 272_000)
        // DeepSeek UTC schedule preserved (including dated -> dateless fill).
        #expect(catalog.lookup("deepseek-v4.1-flash-1214", prompt: 1, at: mondayPeak)?.input == 0.3)
        #expect(catalog.lookup("deepseek-v4.1-flash-1214", prompt: 1, at: mondayOff)?.input == 0.15)
        #expect(catalog.lookup("deepseek-v4-pro", prompt: 1, at: mondayPeak)?.input == 1.32)
        #expect(catalog.timeRates("deepseek-v4.1-flash-1214")?.offPeak.input == 0.15)
        // Deterministic revision hash.
        let again = PricingCatalog.merge(openRouter: orEntries, modelsDev: mdEntries)
        #expect(catalog.revision == again.revision)
        #expect(catalog.revision.hasPrefix("r-"))
    }

    @Test func normalizesClientAndFutureModelVariantsWithoutFalseMatches() throws {
        let orEntries = try PricingCatalog.parseOpenRouter(Data(openRouterFixture.utf8))
        let mdEntries = try PricingCatalog.parseModelsDev(Data(modelsDevFixture.utf8))
        let catalog = PricingCatalog.merge(openRouter: orEntries, modelsDev: mdEntries)
        let now = Date.now

        #expect(catalog.lookup("antigravity-gemini-helium", prompt: 1, at: now) == RateCard(1.5, 7.5, 0.075))
        #expect(catalog.lookup("gemini-4-helium-tiered-xhigh", prompt: 1, at: now) == RateCard(1.5, 7.5, 0.075))
        #expect(catalog.lookup("claude-opus-5-6-20261201[1m]", prompt: 1, at: now)?.hourWrite == 8)
        #expect(catalog.lookup("future-brand-model-v9-high", prompt: 1, at: now) == RateCard(2, 10, 0.2))
        #expect(catalog.lookup("gpt-6-sol-custom", prompt: 1, at: now) == nil)
        #expect(RateCard.lookup("gemini-helium", prompt: 1, at: now, catalog: nil) == RateCard(1.5, 7.5, 0.075))
        #expect(RateCard.lookup("gemini-4-helium", prompt: 1, at: now, catalog: nil) == RateCard(1.5, 7.5, 0.075))
    }

    @Test func persistsCatalogAndRepricesStoreAutomatically() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Neko-Pricing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let orEntries = try PricingCatalog.parseOpenRouter(Data(openRouterFixture.utf8))
        let catalog = PricingCatalog.merge(openRouter: orEntries, modelsDev: [:])
        let cacheURL = folder.appending(path: "pricing-catalog.json")
        try catalog.save(to: cacheURL)
        #expect(PricingCatalog.load(from: cacheURL) == catalog)

        // First write an event for a model unknown to the built-in fallback table.
        let store1 = try UsageStore(folder: folder, catalog: nil)
        let fileURL = folder.appending(path: "fixture.jsonl")
        try Data("{}".utf8).write(to: fileURL)
        let file = try #require(SourceFile(fileURL, agent: .pi))
        let eventDate = try #require(Timestamp.parse("2026-12-20T10:00:00Z"))
        let event = try #require(
            Generation(
                id: "ev1", date: eventDate,
                model: "future-brand-model-v9", tokens: Tokens(input: 1_000_000, output: 1_000_000)))
        var parsed = ParsedFile(cursor: FileCursor())
        parsed.append(event)
        try store1.store(parsed, file: file, replacing: false)
        let before = try store1.days().totalUsage
        #expect(before.unpriced == 1 && before.cost == 0)

        // Reopen with the remote catalog: UsageStore reprices automatically.
        let store2 = try UsageStore(folder: folder, catalog: catalog)
        #expect(store2.revisionsChanged)
        let after = try store2.days().totalUsage
        #expect(after.unpriced == 0)
        #expect(abs(after.cost - 12.0) < 1e-9)
    }
}

extension PricingCatalogTests {
    @Test func remoteQuotesRespectHistoricalAndScheduledPricesInEitherOrder() throws {
        let plain = """
            {"id":"deepseek/deepseek-v4-pro","pricing":{"prompt":"0.00000066","completion":"0.00000198"}}
            """
        let timed = """
            {"id":"deepseek/deepseek-v4-pro-0813","pricing":{"prompt":"0.00000132","completion":"0.00000396",
              "overrides":[{"utc_days":["monday"],"utc_start":100,"utc_end":400,"prompt":"0.00000132"},
                           {"utc_days":["monday"],"utc_start":1000,"utc_end":0,"prompt":"0.00000066"}]}}
            """
        let models = Data(
            """
            {"deepseek":{"models":{
              "deepseek-v4-pro":{"cost":{"input":0.66,"output":1.98}},
              "deepseek-flash":{"cost":{"input":0.15,"output":0.6,"cache_read":0.003}}}},
             "google":{"models":{"gemini-3.8-flash":{"cost":{"input":1.5,"output":7.5,"cache_read":0.15}}}}}
            """.utf8)
        let peak = try #require(Timestamp.parse("2026-12-14T02:00:00Z"))
        let off = try #require(Timestamp.parse("2026-12-14T12:00:00Z"))
        let change = RateCard.geminiFlashChange
        var revisions = Set<String>()
        for items in [[plain, timed], [timed, plain]] {
            let data = Data(#"{"data":[\#(items.joined(separator: ","))]}"#.utf8)
            let catalog = try PricingCatalog.parse(openRouter: data, modelsDev: models)
            revisions.insert(catalog.revision)
            #expect(catalog.entries["deepseek-v4-pro"]?.schedule.count == 2)
            for (name, high, low) in [("deepseek-v4-pro", 1.32, 0.66), ("deepseek-flash", 0.30, 0.15)] {
                #expect(RateCard.lookup(name, prompt: 0, at: peak, catalog: catalog)?.input == high)
                #expect(RateCard.lookup(name, prompt: 0, at: off, catalog: catalog)?.input == low)
                #expect(RateCard.timeRates(name, catalog: catalog)?.peak.input == high)
            }
            let model = "google/antigravity-gemini-3.8-flash-high"
            #expect(catalog.lookup(model, prompt: 1, at: change.addingTimeInterval(-1)) == RateCard(0.75, 3.75, 0.075))
            #expect(catalog.lookup(model, prompt: 1, at: change) == RateCard(1.5, 7.5, 0.15))
        }
        #expect(revisions.count == 1)
    }

    @Test func allContextTiersUseStrictRequestBoundariesAndChangeRevision() throws {
        let name = "qwen3-coder-flash"
        let router = Data(
            """
            {"data":[{"id":"qwen/qwen3-coder-flash","pricing":{"prompt":"0.0000003","completion":"0.0000015",
              "overrides":[{"min_prompt_tokens":128000,"prompt":"0.0000008"},
                           {"min_prompt_tokens":32000,"prompt":"0.0000004"}]}}]}
            """.utf8)
        let models = """
            {"alibaba":{"models":{"qwen3-coder-flash":{"cost":{"input":0.3,"output":1.5,
              "tiers":[{"tier":{"type":"context","size":256000},"input":1.6},
                       {"tier":{"type":"context","size":32000},"input":0.5}]}}}}}
            """
        let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: Data(models.utf8))
        #expect(catalog.contextThreshold(name) == 32_000)
        for (prompt, input) in [
            (32_000, 0.3), (32_001, 0.5), (128_000, 0.5), (128_001, 0.8), (256_000, 0.8), (260_000, 1.6),
        ] {
            #expect(catalog.lookup(name, prompt: prompt, at: .now)?.input == input)
        }
        let quote = try #require(
            RateCard.quote(
                name, at: .now, tokens: Tokens(input: 100_000, read: 160_000), hourWrites: 0, matching: nil,
                catalog: catalog))
        #expect(abs((quote.surcharge ?? 0) - 0.13) < 1e-9)
        let changed = models.replacingOccurrences(of: "0.5", with: "0.55")
        #expect(
            try PricingCatalog.parse(openRouter: router, modelsDev: Data(changed.utf8)).revision != catalog.revision)
    }

    @Test func cacheRatesRespectModelAliasesAndMissingProPrices() throws {
        let router = Data(
            """
            {"data":[{"id":"openai/gpt-5.4-pro","pricing":{"prompt":"0.00003","completion":"0.00018"}},
             {"id":"anthropic/claude-opus-4.5","pricing":{"prompt":"0.000005","completion":"0.000025",
              "input_cache_write":"0.00000625","input_cache_write_1h":"0.00001"}}]}
            """.utf8)
        let models = Data(
            """
            {"openai":{"models":{"gpt-5.5-pro":{"cost":{"input":30,"output":180}}}},
             "anthropic":{"models":{"claude-opus-4-5-20251101":{"cost":{"input":5,"output":25,"cache_write":6.25}}}}}
            """.utf8)
        let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: models)
        for model in ["gpt-5.4-pro", "gpt-5.5-pro"] {
            #expect(RateCard.lookup(model, prompt: 300_000, at: .now, catalog: catalog) == nil)
        }
        for model in ["claude-opus-4-5", "claude-opus-4-5-20251101"] {
            let rate = try #require(catalog.lookup(model, prompt: 1, at: .now))
            #expect(rate.write == 6.25 && rate.hourWrite == 10)
        }
    }

    @Test func invalidRemoteNumbersCannotBecomeTiersOrTimes() throws {
        for invalid in ["1e20", "1.5", "true", "-5"] {
            let router = Data(
                """
                {"data":[{"id":"sample","pricing":{"prompt":"0.000001","completion":"0.000002","overrides":[
                  {"min_prompt_tokens":\(invalid)},{"utc_days":["monday"],"utc_start":\(invalid)},
                  {"utc_days":["monday"],"utc_end":\(invalid)},{"utc_days":["sunday"],"utc_end":1260},
                  {"utc_days":["sunday"],"utc_start":2400},{"min_prompt_tokens":32000}]}}]}
                """.utf8)
            let models = Data(
                """
                {"google":{"models":{"sample":{"cost":{"input":1,"output":2,"tiers":[
                  {"tier":{"type":"context","size":\(invalid)}},{"tier":{"type":"context","size":128000}}]}}}}}
                """.utf8)
            let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: models)
            let entry = try #require(catalog.entries["sample"])
            #expect(entry.tiers.keys.sorted() == [32_000, 128_000])
            #expect(entry.schedule.isEmpty)
        }
    }

    @Test func incompleteResponsesAndLegacySingleTierCacheAreNotActivated() throws {
        let router = Data(openRouterFixture.utf8)
        let models = Data(modelsDevFixture.utf8)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "pricing-catalog.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = """
            {"schemaVersion":1,"revision":"r-v1","fetchedAt":1,"sources":["openrouter","models.dev"],
            "entries":{"gpt-5.4-pro":{"base":{"input":30,"output":180,"read":30,"write":30,"hourWrite":30},"schedule":[]}}}
            """
        try Data(old.utf8).write(to: url)
        #expect(PricingCatalog.load(from: url) == nil)
        let full = try PricingCatalog.parse(openRouter: router, modelsDev: models)
        try full.save(to: url)
        for (or, md) in [(router, Data("{}".utf8)), (Data(#"{"data":[]}"#.utf8), models), (Data(), models)] {
            #expect(throws: (any Error).self) {
                try PricingCatalog.parse(openRouter: or, modelsDev: md).save(to: url)
            }
            #expect(PricingCatalog.load(from: url) == full)
        }
    }
}
