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

        // A zero write placeholder is not evidence of a free write.
        #expect(mdEntries["glm-5.4"]?.base == RateCard(1.4, 4.4, 0.26))
        #expect(mdEntries["glm-5.4"]?.base.quotedWrite == nil)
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

    @Test func offlineAliasesKeepHistoricalAndScheduledRates() throws {
        let change = RateCard.geminiFlashChange
        for name in [
            "gemini-3.8-flash-20261220", "google/antigravity-gemini-3.8-flash-2026-12-20",
            "gemini-3.8-flash-preview-high", "gemini-3.8-flash-n-20261220",
        ] {
            #expect(RateCard.lookup(name, prompt: 1, at: change.addingTimeInterval(-1), catalog: nil)?.input == 0.75)
            #expect(RateCard.lookup(name, prompt: 1, at: change, catalog: nil)?.input == 1.5)
        }
        let peak = try #require(Timestamp.parse("2026-12-14T02:00:00Z"))
        let name = "deepseek/deepseek-v4-pro-0813"
        #expect(RateCard.lookup(name, prompt: 1, at: peak, catalog: nil)?.write == 1.32)
        #expect(RateCard.lookup(name, prompt: 1, at: peak.addingTimeInterval(36_000), catalog: nil)?.write == 0.66)
        #expect(RateCard.lookup("gemini-3.8-flash-custom", prompt: 1, at: change, catalog: nil) == nil)
        #expect(RateCard.lookup("gpt-5.4-pro", prompt: 300_000, at: change, catalog: nil) == nil)
    }

    @Test func persistsCatalogAndRepricesStoreAutomatically() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Neko-Pricing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let orEntries = try PricingCatalog.parseOpenRouter(Data(openRouterFixture.utf8))
        let catalog = PricingCatalog.merge(openRouter: orEntries, modelsDev: orEntries)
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
              "overrides":[{"utc_days":["monday"],"utc_start":100,"utc_end":400,"prompt":"0.00000132","completion":"0.00000396"},
                           {"utc_days":["monday"],"utc_start":1000,"utc_end":0,"prompt":"0.00000066","completion":"0.00000198"}]}}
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
                for (date, price) in [(peak, high), (off, low)] {
                    let rate = try #require(RateCard.lookup(name, prompt: 0, at: date, catalog: catalog))
                    #expect(rate.input == price && rate.write == price && rate.hourWrite == price)
                }
                #expect(RateCard.timeRates(name, catalog: catalog)?.peak.input == high)
            }
            let model = "google/antigravity-gemini-3.8-flash-high"
            #expect(catalog.lookup(model, prompt: 1, at: change.addingTimeInterval(-1)) == RateCard(0.75, 3.75, 0.075))
            #expect(catalog.lookup(model, prompt: 1, at: change) == RateCard(1.5, 7.5, 0.15))
        }
        #expect(revisions.count == 1)
    }

    @Test func historicalRoutesAndPromotionsUseEventTime() throws {
        let standard = RemoteRate(base: RateCard(1.5, 7.5, 0.15))
        let names = [
            "gemini-3.6-flash", "gemini-3.7-flash", "gemini-3.8-flash", "gemini-3.5-flash", "gemini-2.5-pro",
            "gemini-flash-latest",
        ]
        let catalog = PricingCatalog.merge(
            openRouter: [:], modelsDev: Dictionary(uniqueKeysWithValues: names.map { ($0, standard) }))
        let end = try #require(Timestamp.parse("2027-01-01T00:00:00Z"))
        let pro = try #require(Timestamp.parse("2026-12-01T00:00:00Z"))
        let flash = try #require(Timestamp.parse("2026-10-08T00:00:00Z"))
        for table: PricingCatalog? in [nil, catalog] {
            for model in names + ["google/antigravity-gemini-3.6-flash-20261220-high", "gemini-3.8-flash-n-preview"] {
                for (date, expected) in [
                    (end.addingTimeInterval(-1), RateCard(0.75, 3.75, 0.075)), (end, RateCard(1.5, 7.5, 0.15)),
                ] {
                    let rate = try #require(RateCard.lookup(model, prompt: 1_000_000, at: date, catalog: table))
                    #expect(rate == expected, "\(model) at \(date)")
                    #expect(rate.cost(Tokens(input: 1_000_000), hourWrites: 0) == expected.input)
                }
            }
            let before = pro.addingTimeInterval(-1)
            #expect(
                RateCard.lookup("gemini-2.5-pro", prompt: 200_000, at: before, catalog: table)
                    == RateCard(1.25, 10, 0.125))
            #expect(
                RateCard.lookup("gemini-2.5-pro", prompt: 200_001, at: before, catalog: table)
                    == RateCard(2.5, 15, 0.25))
            let quote = try #require(
                RateCard.quote(
                    "gemini-2.5-pro", at: before, tokens: Tokens(input: 200_000, read: 1), hourWrites: 0, matching: nil,
                    catalog: table))
            #expect(abs((quote.surcharge ?? 0) - 0.250000125) < 1e-10)
            #expect(
                RateCard.lookup("gemini-2.5-pro", prompt: 300_000, at: pro, catalog: table)
                    == RateCard(0.75, 3.75, 0.075))
            #expect(
                RateCard.lookup("gemini-3.5-flash", prompt: 1, at: flash.addingTimeInterval(-1), catalog: table)
                    == RateCard(1.5, 9, 0.15))
            #expect(
                RateCard.lookup("gemini-3.5-flash", prompt: 1, at: flash, catalog: table) == RateCard(0.75, 3.75, 0.075)
            )
            #expect(RateCard.lookup("gemini-flash-latest", prompt: 1, at: flash, catalog: table) == nil)
        }
    }

    @Test func kimiCacheTTLAndVendorAreIndependentOfChannelPrefix() throws {
        let router = Data(
            #"{"data":[{"id":"moonshotai/kimi-k3.1-pro","pricing":{"prompt":"0.0000003","completion":"0.000008","input_cache_read":"0.00000015"}}]}"#
                .utf8)
        let md = Data(
            """
            {"alibaba":{"models":{"kimi-k3.1-pro":{"cost":{"input":1.837,"output":9.611,"cache_read":0.184,"cache_write":1.837}}}},
             "moonshotai":{"models":{"kimi-k3":{"cost":{"input":3,"output":15,"cache_read":0.3,"cache_write":3}},
             "kimi-k3.1-pro":{"cost":{"input":2,"output":10,"cache_read":0.2,"cache_write":2}},
             "kimi-k3.1-pro-highspeed":{"cost":{"input":4,"output":20,"cache_read":0.2,"cache_write":4}}}}}
            """.utf8)
        let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: md)
        for table: PricingCatalog? in [nil, catalog] {
            for (key, short, hour) in [
                ("kimi-k3", 3.0, 6.0), ("kimi-k3.1-pro", 2, 4), ("kimi-k3.1-pro-highspeed", 4, 8),
            ] {
                let rate = try #require(RateCard.lookup(key, prompt: 1, at: .now, catalog: table))
                #expect(rate.write == short && rate.hourWrite == hour)
            }
            for name in ["kimi-k3.1-pro", "k3.1-pro", "moonshotai/kimi-k3.1-pro", "alibaba/kimi-k3.1-pro"] {
                for (hour, usd) in [(0, 2.0), (250_000, 2.5), (1_000_000, 4.0)] {
                    let quote = try #require(
                        RateCard.quote(
                            name, at: .now, tokens: Tokens(write: 1_000_000), hourWrites: hour, matching: nil,
                            catalog: table))
                    #expect(quote.cost == usd && quote.cacheCost == usd)
                }
            }
        }
        let thirdParty = Data(#"{"alibaba":{"models":{"kimi-k3.1-pro":{"cost":{"input":1.837,"output":9.611}}}}}"#.utf8)
        #expect(try PricingCatalog.parseModelsDev(thirdParty)["kimi-k3.1-pro"] == nil)
    }

    @Test func manufacturerRatesSurviveRelayMarkupsAndRealUpdates() throws {
        let relay = RemoteRate(
            base: RateCard(5.5, 33, 0.55, write: 6.875),
            tiers: [272_000: RateCard(11, 49.5, 1.1, write: 13.75)])
        let model = "gpt-5.6-sol"
        let catalog = PricingCatalog.merge(openRouter: [model: relay], modelsDev: [:])
        #expect(catalog.lookup(model, prompt: 272_000, at: .now) == RateCard(5, 30, 0.5, write: 6.25))
        #expect(catalog.lookup(model, prompt: 272_001, at: .now) == RateCard(10, 45, 1, write: 12.5))
        let flash = "gemini-3.6-flash"
        let end = try #require(Timestamp.parse("2027-01-01T00:00:00Z"))
        let next = RateCard(1.8, 9, 0.18)
        let changed = PricingCatalog.merge(openRouter: [:], modelsDev: [flash: RemoteRate(base: next)])
        #expect(changed.lookup(flash, prompt: 1, at: end.addingTimeInterval(-1)) == RateCard(0.75, 3.75, 0.075))
        #expect(changed.lookup(flash, prompt: 1, at: end) == next)
        let before = try #require(Timestamp.parse("2026-11-22T23:59:59Z"))
        #expect(changed.lookup("gemini-flash-latest-high", prompt: 1, at: before) == nil)
    }

    @Test func matchingCacheFieldsCannotCrossConflictingTiers() throws {
        let vendor = RemoteRate(base: RateCard(2, 10, 0.2, write: 2.5), tiers: [100: RateCard(4, 15, 0.4, write: 5)])
        let conflicting = RemoteRate(
            base: RateCard(2, 9, 0.2, write: 2.5, hour: 8), tiers: [100: RateCard(4, 15, 0.3, write: 5, hour: 10)])
        let merged = PricingCatalog.merge(openRouter: ["x": conflicting], modelsDev: ["x": vendor])
        #expect(merged.entries["x"] == vendor)
        for base in [RateCard(2, 10, 0.2, write: 3), RateCard(2, 10, 0.2, write: 2.5, hour: 7)] {
            let relay = RemoteRate(base: base, tiers: [200: RateCard(8, 20, 1)])
            let primary = RemoteRate(base: RateCard(2, 10, 0.2, write: 2.5, hour: 4))
            let result = PricingCatalog.merge(openRouter: ["x": relay], modelsDev: ["x": primary])
            #expect(result.entries["x"] == primary)
        }
        let absent = RateCard(5, 30, 0.5)
        #expect(absent.shortWritePrice(for: "gpt-5.6-sol") == nil)
        #expect(absent.shortWritePrice(for: "gpt-5.5") == 5)
        let free = RateCard(2, 10, 0, write: 0, hour: 0)
        #expect(free.cost(Tokens(read: 1, write: 2), hourWrites: 1) == 0)
        let data = Data(
            #"{"openai":{"models":{"gpt-5.4-pro":{"cost":{"input":30,"output":180,"cache_read":0}},"x":{"cost":{"input":2,"output":3,"cache_write":0}},"y":{"cost":{"input":2,"output":3}}}}}"#
                .utf8)
        let entries = try PricingCatalog.parseModelsDev(data)
        #expect(entries["gpt-5.4-pro"] == nil)
        let catalog = PricingCatalog.merge(openRouter: [:], modelsDev: entries)
        for name in ["x", "y"] {
            #expect(
                RateCard.quote(
                    name, at: .now, tokens: Tokens(write: 100), hourWrites: 0, matching: nil, catalog: catalog) == nil)
        }
    }

    @Test func cacheReadsNeedAnApplicableQuote() throws {
        let router = Data(
            """
            {"data":[{"id":"partial","pricing":{"prompt":"0.000001","completion":"0.000002",
              "input_cache_read":"0.0000002","overrides":[{"min_prompt_tokens":100,"prompt":"0.000004","completion":"0.000002"}]}}]}
            """.utf8)
        let dev = Data(
            #"{"openai":{"models":{"missing":{"cost":{"input":1,"output":2}},"placeholder":{"cost":{"input":1,"output":2,"cache_read":0}}}}}"#
                .utf8)
        let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: dev)
        for model in ["missing", "placeholder", "partial"] {
            #expect(
                RateCard.quote(
                    model, at: .now, tokens: Tokens(read: 101), hourWrites: 0, matching: nil, catalog: catalog) == nil)
            #expect(
                RateCard.quote(
                    model, at: .now, tokens: Tokens(input: 101), hourWrites: 0, matching: nil, catalog: catalog) != nil)
        }
        #expect(
            RateCard.quote(
                "partial", at: .now, tokens: Tokens(read: 100), hourWrites: 0, matching: nil, catalog: catalog)?.cost
                == 0.00002)
    }

    @Test func deepSeekBoundariesUseUTCWeekdays() throws {
        let monday = try #require(Timestamp.parse("2026-12-14T00:00:00Z"))
        let flat = RemoteRate(base: RateCard(9, 9, 9))
        let catalog = PricingCatalog.merge(
            openRouter: [:], modelsDev: ["deepseek-v4-pro": flat, "deepseek-flash": flat])
        for table: PricingCatalog? in [nil, catalog] {
            for (key, peak, off) in [
                ("deepseek-v4-pro", RateCard(1.32, 3.96, 0.044), RateCard(0.66, 1.98, 0.022)),
                ("deepseek-flash", RateCard(0.3, 1.2, 0.006), RateCard(0.15, 0.6, 0.003)),
            ] {
                for (hour, rising) in [(1, true), (4, false), (6, true), (10, false)] {
                    let at = monday.addingTimeInterval(Double(hour * 3600))
                    for (date, expected) in [
                        (at.addingTimeInterval(-1), rising ? off : peak), (at, rising ? peak : off),
                        (at.addingTimeInterval(5 * 86400), off), (at.addingTimeInterval(6 * 86400), off),
                    ] {
                        #expect(RateCard.lookup(key, prompt: 1, at: date, catalog: table) == expected)
                    }
                }
            }
        }
    }

    @Test func cacheWritesUseTheSelectedTierAndPreserveExplicitPrices() throws {
        let router = Data(
            """
            {"data":[{"id":"timed","pricing":{"prompt":"0.00000066","completion":"0.000002",
              "overrides":[{"utc_days":["monday"],"prompt":"0.00000132","completion":"0.000002"}]}},
              {"id":"gpt-5.4","pricing":{"prompt":"0.0000025","completion":"0.000015",
              "overrides":[{"min_prompt_tokens":272000,"prompt":"0.000005","completion":"0.0000225","input_cache_write":"0"}]}},
              {"id":"special","pricing":{"prompt":"0.000001","completion":"0.000002","input_cache_write_1h":"0.000002",
              "overrides":[{"min_prompt_tokens":100000,"prompt":"0.000004","completion":"0.000002","input_cache_write":"0.000005",
              "input_cache_write_1h":"0.000008"}]}}]}
            """.utf8)
        let models = Data(
            """
            {"openai":{"models":{"gpt-5.5":{"cost":{"input":5,"output":30,
              "tiers":[{"tier":{"type":"context","size":272000},"input":10,"output":45}]}},
              "special":{"cost":{"input":1,"output":2,
              "tiers":[{"tier":{"type":"context","size":100000},"input":4,"output":2,"cache_write":5}]}}}}}
            """.utf8)
        let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: models)
        let monday = try #require(Timestamp.parse("2026-12-14T02:00:00Z"))
        let timed = try #require(catalog.lookup("timed", prompt: 0, at: monday))
        #expect(timed.write == 1.32 && timed.hourWrite == 1.32)
        for (model, price) in [("gpt-5.4", 5.0), ("gpt-5.5", 10.0)] {
            let tokens = Tokens(input: 200_000, write: 100_000)
            let rate = try #require(catalog.lookup(model, prompt: tokens.prompt, at: monday))
            #expect(rate.input == price && rate.write == price && rate.hourWrite == price)
            let quote = try #require(
                RateCard.quote(model, at: monday, tokens: tokens, hourWrites: 50_000, matching: nil, catalog: catalog))
            #expect(quote.cost == price * 0.3 && quote.cacheCost == price * 0.1)
            #expect(quote.surcharge == price * 0.15)
        }
        let special = try #require(catalog.lookup("special", prompt: 100_001, at: monday))
        #expect(special.write == 5 && special.hourWrite == 8)
    }

    @Test func allContextTiersUseStrictRequestBoundariesAndChangeRevision() throws {
        let name = "qwen3-coder-flash"
        let router = Data(
            """
            {"data":[{"id":"qwen/qwen3-coder-flash","pricing":{"prompt":"0.0000003","completion":"0.0000015","input_cache_read":"0.0000003",
              "overrides":[{"min_prompt_tokens":128000,"prompt":"0.0000008","completion":"0.000004","input_cache_read":"0.00000016","input_cache_write":"0.000001"},
                           {"min_prompt_tokens":32000,"prompt":"0.0000004","completion":"0.0000025"}]}}]}
            """.utf8)
        let models = """
            {"alibaba":{"models":{"qwen3-coder-flash":{"cost":{"input":0.3,"output":1.5,"cache_read":0.3,"cache_write":0.375,
              "tiers":[{"tier":{"type":"context","size":256000},"input":1.6,"output":9.6,"cache_read":0.3,"cache_write":2},
                       {"tier":{"type":"context","size":32000},"input":0.5,"output":2.5,"cache_read":0.1,"cache_write":0.625}]}}}}}
            """
        let missingWrite = models.replacingOccurrences(of: #","cache_write":2"#, with: "")
        #expect(throws: PricingCatalog.Rejection.rules) {
            try PricingCatalog.parse(openRouter: router, modelsDev: Data(missingWrite.utf8))
        }
        let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: Data(models.utf8))
        #expect(catalog.contextThreshold(name) == 32_000)
        for (prompt, input) in [
            (32_000, 0.3), (32_001, 0.5), (128_000, 0.5), (128_001, 0.8), (256_000, 0.8), (256_001, 1.6),
            (260_000, 1.6),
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
                  {"utc_days":["sunday"],"utc_start":2400},{"min_prompt_tokens":32000,"prompt":"0.000002","completion":"0.000004"}]}}]}
                """.utf8)
            let models = Data(
                """
                {"google":{"models":{"sample":{"cost":{"input":1,"output":2,"tiers":[
                  {"tier":{"type":"context","size":\(invalid)}},{"tier":{"type":"context","size":128000},"input":4,"output":8}]}}}}}
                """.utf8)
            let catalog = try PricingCatalog.parse(openRouter: router, modelsDev: models)
            let entry = try #require(catalog.entries["sample"])
            #expect(entry.tiers.keys.sorted() == [32_000, 128_000])
            #expect(entry.schedule.isEmpty)
        }
    }

    @Test func nonemptyTruncatedResponsesCannotMaskBuiltinTiers() throws {
        let full = try PricingSample.catalog()
        let date = try #require(Timestamp.parse("2026-12-14T12:00:00Z"))
        for (model, usd) in [("gpt-5.4", 1.50), ("qwen3-coder-flash", 0.48)] {
            let quote = try #require(
                RateCard.quote(
                    model, at: date, tokens: Tokens(input: 300_000), hourWrites: 0, matching: nil, catalog: full))
            #expect(quote.cost == usd)
        }
        #expect(throws: (any Error).self) {
            try PricingSample.catalog(long: false, qwen: false)
        }
    }

    @Test func incompleteTierPricesCannotInheritBaseRates() throws {
        let router = """
            {"data":[{"id":"openai/gpt-5.4","pricing":{"prompt":"0.0000025","completion":"0.000015","input_cache_read":"0.00000025",
              "overrides":[{"min_prompt_tokens":272000,"prompt":"0.000005","completion":"0.0000225","input_cache_read":"0.0000005"}]}},
              {"id":"timed","pricing":{"prompt":"0.000001","completion":"0.000002",
              "overrides":[{"utc_days":["monday"],"prompt":"0.000003","completion":"0.000004"}]}}]}
            """
        let dev = """
            {"openai":{"models":{"gpt-5.4":{"cost":{"input":2.5,"output":15,"cache_read":0.25,
              "tiers":[{"tier":{"type":"context","size":272000},"input":5,"output":22.5,"cache_read":0.5}]}}}}}
            """
        let full = try PricingCatalog.parse(openRouter: Data(router.utf8), modelsDev: Data(dev.utf8))
        #expect(full.lookup("gpt-5.4", prompt: 300_000, at: .now)?.input == 5)
        for (or, md) in [
            (router, dev.replacingOccurrences(of: #""input":5,"#, with: "")),
            (router, dev.replacingOccurrences(of: #""output":22.5,"#, with: "")),
            (router, dev.replacingOccurrences(of: "22.5", with: "null")),
            (router.replacingOccurrences(of: #""prompt":"0.000005","#, with: ""), dev),
            (router.replacingOccurrences(of: #""completion":"0.0000225","#, with: ""), dev),
            (router.replacingOccurrences(of: "0.000003", with: "bad"), dev),
            (router.replacingOccurrences(of: #","completion":"0.000004""#, with: ""), dev),
        ] {
            for previous in [nil, full] {
                #expect(throws: PricingCatalog.Rejection.rules) {
                    try PricingCatalog.parse(openRouter: Data(or.utf8), modelsDev: Data(md.utf8), replacing: previous)
                }
            }
        }
    }

    @Test func sourceLossConflictsAndUnreviewedRuleLossAreRejected() throws {
        let previous = try PricingSample.catalog()
        #expect(throws: PricingCatalog.Rejection.rules) { try PricingSample.catalog(long: false, replacing: previous) }
        #expect(throws: PricingCatalog.Rejection.source) { try PricingSample.catalog(qwen: false, replacing: previous) }

        let models = Data(#"{"openai":{"models":{"sample":{"cost":{"input":1,"output":2}}}}}"#.utf8)
        let item = #"{"id":"sample","pricing":{"prompt":"0.000001","completion":"0.000002"}}"#
        let other = item.replacingOccurrences(of: "sample", with: "other")
        func parse(
            _ items: String, replacing old: PricingCatalog? = nil,
            reviewed: [String: PricingCatalog.ReviewedChange] = [:]
        ) throws -> PricingCatalog {
            try PricingCatalog.parse(
                openRouter: Data(#"{"data":[\#(items)]}"#.utf8), modelsDev: models, replacing: old, reviewed: reviewed)
        }
        let different = item.replacingOccurrences(of: "0.000001", with: "0.000003")
        for items in [item + "," + different, different + "," + item] {
            #expect(throws: PricingCatalog.Rejection.conflict) { try parse(items) }
        }

        let flat = try parse(item + "," + other)
        // Same merged rates, but the router silently lost a model. Do not refresh the TTL.
        #expect(try parse(other).revision == flat.revision)
        #expect(throws: PricingCatalog.Rejection.source) { try parse(other, replacing: flat) }
        let sample = try #require(flat.entries["sample"])
        let confirmed = PricingCatalog.ReviewedChange(from: sample, to: sample)
        let moved = try parse(other, replacing: flat, reviewed: ["sample": confirmed])
        #expect(moved.revision == flat.revision && moved.routerModels == ["other"])
        let wrong = PricingCatalog.ReviewedChange(from: sample, to: RemoteRate(base: RateCard(2, 2, nil)))
        #expect(throws: PricingCatalog.Rejection.source) {
            try parse(other, replacing: flat, reviewed: ["sample": wrong])
        }
        let changedName = other.replacingOccurrences(of: "other", with: "another")
        #expect(throws: PricingCatalog.Rejection.source) { try parse(item + "," + changedName, replacing: flat) }
        let retired = try parse(
            item, replacing: flat, reviewed: ["other": .init(from: #require(flat.entries["other"]), to: nil)])
        #expect(try parse(item, replacing: retired).entries == flat.entries)

        for fields in [
            #""input_cache_read":"0.000001""#,
            #""input_cache_write_1h":"0.000003""#,
            #""overrides":[{"utc_days":["monday"],"prompt":"0.000004","completion":"0.000002"}]"#,
            #""overrides":[{"min_prompt_tokens":8000,"prompt":"0.000004","completion":"0.000002"}]"#,
        ] {
            let rich = other.replacingOccurrences(of: "}}", with: "," + fields + "}}")
            let complete = try parse(item + "," + rich)
            #expect(throws: PricingCatalog.Rejection.rules) { try parse(item + "," + other, replacing: complete) }
            let replacement = PricingCatalog.ReviewedChange(
                from: try #require(complete.entries["other"]), to: flat.entries["other"])
            let approved = try parse(item + "," + other, replacing: complete, reviewed: ["other": replacement])
            #expect(approved.entries == flat.entries)
        }
    }

    @Test func cacheMustMatchItsOwnContentAndRuleCoverage() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let full = try PricingSample.catalog()
        let changed = try PricingSample.catalog(top: 2)
        let damaged = PricingCatalog(
            schemaVersion: PricingCatalog.currentSchemaVersion, revision: full.revision, fetchedAt: full.fetchedAt,
            routerModels: full.routerModels, devModels: full.devModels, entries: changed.entries)
        try damaged.save(to: url)
        #expect(PricingCatalog.load(from: url) == nil)
        let flat = ["gpt-5.4": RemoteRate(base: RateCard(2.5, 15, 0.25))]
        try PricingCatalog.merge(openRouter: flat, modelsDev: flat).save(to: url)
        #expect(PricingCatalog.load(from: url) == nil)
        try PricingCatalog.merge(openRouter: full.entries, modelsDev: [:]).save(to: url)
        #expect(PricingCatalog.load(from: url) == nil)
    }

    @Test func networkFailureNeverProducesAPartialCandidate() async throws {
        let old = try PricingSample.catalog()
        for failed in [
            Set([PricingCatalog.openRouterURL]), Set([PricingCatalog.modelsDevURL]),
            Set([PricingCatalog.openRouterURL, PricingCatalog.modelsDevURL]),
        ] {
            await #expect(throws: URLError.self) {
                try await PricingCatalog.fetch(replacing: old) { url in
                    if failed.contains(url) { throw URLError(.notConnectedToInternet) }
                    return url == PricingCatalog.openRouterURL
                        ? Data(#"{"data":[{"id":"x","pricing":{"prompt":"0.000001","completion":"0.000002"}}]}"#.utf8)
                        : Data(#"{"openai":{"models":{"x":{"cost":{"input":1,"output":2}}}}}"#.utf8)
                }
            }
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
        let stale = PricingCatalog(
            schemaVersion: 2, revision: full.revision, fetchedAt: .now, routerModels: full.routerModels,
            devModels: full.devModels, entries: full.entries)
        try stale.save(to: url)
        #expect(PricingCatalog.load(from: url) == nil)
        try full.save(to: url)
        for (or, md) in [(router, Data("{}".utf8)), (Data(#"{"data":[]}"#.utf8), models), (Data(), models)] {
            #expect(throws: (any Error).self) {
                try PricingCatalog.parse(openRouter: or, modelsDev: md).save(to: url)
            }
            #expect(PricingCatalog.load(from: url) == full)
        }
    }
}

enum PricingSample {
    static func catalog(
        long: Bool = true, qwen: Bool = true, top: Double = 1.6,
        replacing previous: PricingCatalog? = nil, fetchedAt: Date = .now
    ) throws -> PricingCatalog {
        let tier =
            long
            ? #","overrides":[{"min_prompt_tokens":272000,"prompt":"0.000005","completion":"0.0000225","input_cache_read":"0.0000005"}]"#
            : ""
        let router = """
            {"data":[{"id":"openai/gpt-5.4","pricing":{"prompt":"0.0000025","completion":"0.000015","input_cache_read":"0.00000025"\(tier)}}]}
            """
        let tiers =
            qwen
            ? """
            ,"alibaba":{"models":{"qwen3-coder-flash":{"cost":{"input":0.3,"output":1.5,"cache_read":0.06,"cache_write":0.375,
              "tiers":[{"tier":{"type":"context","size":32000},"input":0.5,"output":2.5,"cache_read":0.1,"cache_write":0.625},
                       {"tier":{"type":"context","size":128000},"input":0.8,"output":4,"cache_read":0.16,"cache_write":1},
                       {"tier":{"type":"context","size":256000},"input":\(top),"output":9.6,"cache_read":0.32,"cache_write":2}]}}}}
            """ : ""
        let models = """
            {"openai":{"models":{"gpt-5.4":{"cost":{"input":2.5,"output":15,"cache_read":0.25}}}}\(tiers)}
            """
        return try PricingCatalog.parse(
            openRouter: Data(router.utf8), modelsDev: Data(models.utf8), replacing: previous, fetchedAt: fetchedAt)
    }
}
