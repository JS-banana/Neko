import Foundation
import Testing

struct CodexAccountTests {
    private typealias Failure = CodexAccount.Failure
    private let providers =
        #"{"defaultProviderId":"openai","data":[{"id":"openai","settings":{"type":"openai"},"baseUrl":null}]}"#
    private let identity =
        #"{"account":{"type":"chatgpt","planType":"pro","email":"sample@example.invalid"},"userId":"person-1","workspaceRouting":{"backendOrigin":"https://chatgpt.com","chatgptAccountId":"workspace-1"}}"#
    private let weekly =
        #"{"limitId":"codex","planType":"pro","primary":null,"secondary":{"usedPercent":32,"windowDurationMins":10080,"resetsAt":2050000000}}"#

    private var responses: [String] {
        [
            "{}", providers, #"{"providerId":"openai","required":false}"#, #"{"requirements":null}"#,
            identity, #"{"accountId":"workspace-1","rateLimits":\#(weekly)}"#, identity,
        ]
    }

    // Real pipes with synthetic frames only. No subprocess, account access or configuration files.
    private func read(
        _ results: [String], notification: String? = nil, inspect: (([LogObject]) -> Void)? = nil
    ) throws -> Quota {
        let input = Pipe(), output = Pipe()
        var frames = results.enumerated().map { index, value in
            #"{"id":\#(index + 1),"result":\#(value)}"#.replacingOccurrences(of: "\n", with: " ")
        }
        if let notification { frames.insert(notification, at: min(5, frames.count)) }
        let data = Data((frames.joined(separator: "\n") + "\n").utf8)
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        defer {
            try? output.fileHandleForWriting.close()
            let sent = output.fileHandleForReading.readDataToEndOfFile().split(separator: 10)
            inspect?(sent.compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? LogObject })
        }
        return try CodexAccount.exchange(
            reading: input.fileHandleForReading, writing: output.fileHandleForWriting,
            deadline: .now + .seconds(2))
    }

    @Test func confirmedAccountUsesOnlyReadMethodsAndKeepsIdentityPrivate() throws {
        let notice = #"{"method":"account/updated","params":{"reason":"workspaceRoutingReady"}}"#
        let quota = try read(responses, notification: notice) { sent in
            #expect(
                sent.compactMap { $0.string("method") } == [
                    "initialize", "initialized", "modelProvider/list", "account/gatewayOAuth/read",
                    "configRequirements/read", "account/read", "account/rateLimits/read", "account/read",
                ])
            let caps = sent.first?.object("params").object("capabilities")
            #expect(caps?["explicitGatewayOauth"] as? Bool == true)
            #expect(caps?["requestAttestation"] as? Bool == false)
            for frame in sent where frame.string("method") == "account/read" {
                #expect(frame.object("params")["refreshToken"] as? Bool == false)
            }
        }
        #expect(quota.id == "codex")
        #expect(quota.codexOrigin == .appServer)
        #expect(quota.plan == "pro")
        #expect(quota.planName == "Pro 200")
        #expect(quota.windows.map(\.id) == ["codex:10080"])
        #expect(quota.codexWeek(at: quota.observed)?.remaining == 68)
        #expect(quota.windows.first?.reset == Date(timeIntervalSince1970: 2050000000))
        #expect(quota.accountFingerprint != nil)
        let encoded = String(decoding: try JSONEncoder().encode(quota), as: UTF8.self)
        for privateField in ["person-1", "workspace-1", "sample@example.invalid"] {
            #expect(!encoded.contains(privateField))
        }
        let switched = responses.map { $0.replacingOccurrences(of: "person-1", with: "person-2") }
        let other = try read(switched)
        #expect(quota.accountFingerprint != other.accountFingerprint)
    }

    @Test func multipleBucketsDoNotBackfillTheDefaultWeekOrDuplicateTheLegacyBucket() throws {
        var frames = responses
        frames[5] = """
            {"rateLimits":\(weekly),"rateLimitsByLimitId":{
              "codex":{"planType":"future_tier","primary":{"usedPercent":120,"windowDurationMins":300}},
              "extra":{"limitId":"extra","limitName":"Extra","secondary":{"usedPercent":3,"windowDurationMins":10080}}
            }}
            """
        let quota = try read(frames)
        #expect(quota.windows.map(\.id) == ["codex:300", "extra:10080"])
        #expect(quota.windows.map(\.remaining) == [0, 97])
        #expect(quota.codexWeek(at: quota.observed) == nil)
        #expect(quota.plan == "future_tier")
        #expect(quota.planName == nil)
    }

    @Test func aProviderOverrideOrUnauthorizedRouteStopsBeforeQuotaRead() {
        let overrides = [
            (1, providers.replacingOccurrences(of: "openai", with: "custom")),
            (1, providers.replacingOccurrences(of: "null", with: #""https://chatgpt.com.example.invalid/usage""#)),
            (1, providers.replacingOccurrences(of: #""type":"openai""#, with: #""type":"customGateway""#)),
            (2, #"{"providerId":"openai","required":true}"#),
            (3, #"{"requirements":{"chatgptBaseUrl":"https://chatgpt.com@untrusted.invalid"}}"#),
            (4, identity.replacingOccurrences(of: "https://chatgpt.com", with: "https://notchatgpt.com")),
            (4, identity.replacingOccurrences(of: "https://chatgpt.com", with: "https://chatgpt.com:8080")),
        ]
        for (index, value) in overrides {
            var frames = responses
            frames[index] = value
            #expect(throws: Failure.gateway) {
                try read(frames) { sent in
                    #expect(!sent.contains { $0.string("method") == "account/rateLimits/read" })
                }
            }
        }
    }

    @Test func requiresChatGPTAndAConsistentAccountBeforeAndAfterReading() {
        for account in ["null", #"{"type":"apiKey"}"#, #"{"type":"amazonBedrock"}"#, #"{"type":"gcp"}"#] {
            var frames = responses
            frames[4] = #"{"account":\#(account)}"#
            #expect(throws: Failure.signedOut) { try read(frames) }
        }
        var other = responses
        other[6] = identity.replacingOccurrences(of: "person-1", with: "person-2")
        #expect(throws: Failure.changed) { try read(other) }
        other = responses
        other[5] = responses[5].replacingOccurrences(of: "workspace-1", with: "workspace-2")
        #expect(throws: Failure.changed) { try read(other) }
        #expect(throws: Failure.changed) {
            try read(responses, notification: #"{"method":"account/updated","params":{"reason":null}}"#)
        }
    }

    @Test func invalidMissingExpiredAndCashOnlyReadingsNeverBecomeWeeklyQuota() {
        for value in [
            #"{"individualLimit":{"unit":"usd","remainingPercent":90},"primary":null,"secondary":null}"#,
            #"{"primary":{"usedPercent":-1,"windowDurationMins":10080}}"#,
            #"{"primary":{"usedPercent":5,"windowDurationMins":10080,"resetsAt":1}}"#,
            #"{"primary":{"usedPercent":5,"windowDurationMins":10080,"resetsAt":-1}}"#,
        ] {
            var frames = responses
            frames[5] = #"{"rateLimits":\#(value)}"#
            #expect(throws: Failure.noQuota) { try read(frames) }
        }
    }

    @Test func streamFailureDoesNotExposeServerTextOrBlock() throws {
        #expect(!CodexAccount.isOfficialCLI(URL(filePath: "/usr/bin/true")))
        let input = Pipe(), output = Pipe()
        func query(_ deadline: ContinuousClock.Instant) throws -> Quota {
            try CodexAccount.exchange(
                reading: input.fileHandleForReading, writing: output.fileHandleForWriting, deadline: deadline)
        }
        let stalled = Pipe()
        try stalled.fileHandleForWriting.write(contentsOf: Data("{\"id\":".utf8))
        #expect(throws: Failure.timeout) {
            try CodexAccount.exchange(
                reading: stalled.fileHandleForReading, writing: output.fileHandleForWriting,
                deadline: .now + .milliseconds(20))
        }
        let response = #"{"id":1,"error":{"code":-32601,"message":"sensitive server text"}}"#
        try input.fileHandleForWriting.write(contentsOf: Data((response + "\n").utf8))
        try input.fileHandleForWriting.close()
        #expect(throws: Failure.unsupported) { try query(.now + .seconds(2)) }
        #expect(throws: Failure.unavailable) { try query(.now + .seconds(2)) }
    }

    @Test func unsolicitedOrOutOfSequenceFramesCannotBecomeSuccessfulReads() {
        let serverRequest = #"{"id":6,"method":"account/chatgptAuthTokens/refresh","params":{}}"#
        let otherResponse = #"{"id":123,"result":{"rateLimits":\#(weekly)}}"#
        for frame in [serverRequest, otherResponse] {
            #expect(throws: Failure.unavailable) { try read(responses, notification: frame) }
        }
    }
}
