import Foundation

typealias LogObject = [String: Any]

extension Dictionary where Key == String, Value == Any {
    nonisolated func object(_ key: String) -> LogObject { self[key] as? LogObject ?? [:] }
    nonisolated func string(_ key: String) -> String? {
        guard let s = self[key] as? String, !s.isEmpty else { return nil }
        return s
    }
    nonisolated func counter(_ key: String) -> Int { validCount(self[key] as? Int) }
    nonisolated func eventTime(_ key: String) -> Date? {
        if let number = self[key] as? Double { return Timestamp.epoch(number) }
        if let string = self[key] as? String { return Timestamp.parse(string) ?? Timestamp.epoch(Double(string)) }
        return nil
    }
}

nonisolated enum AgentLog {
    static func openCode(_ file: SourceFile) throws -> ParsedFile {
        guard file.size <= 32 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: file.url)
        var result = ParsedFile(cursor: FileCursor())
        guard let row = try JSONSerialization.jsonObject(with: data) as? LogObject,
            row.string("role") == "assistant"
        else { return result }
        let time = row.object("time"), u = row.object("tokens"), cache = u.object("cache")
        guard let date = time.eventTime("completed") ?? time.eventTime("created") else { return result }
        let tokens = Tokens(
            input: u.counter("input"), output: u.counter("output"), read: cache.counter("read"),
            write: cache.counter("write"), reasoning: u.counter("reasoning"))
        let name = row.string("modelID") ?? row.object("model").string("id") ?? "未知模型"
        let key = AgentDatabase.messageKey(
            id: row.string("id") ?? file.key, created: time["created"] as? Int ?? 0,
            model: name, tokens: tokens)
        let cost = row["cost"] as? Double
        result.append(
            Generation(
                id: key, date: date, model: name, tokens: tokens,
                provider: row.string("providerID") ?? row.object("model").string("providerID"), reportedUSD: cost,
                priceSource: .client(model: name, amount: cost),
                failed: row["error"] is LogObject))
        return result
    }

    static func parse(_ data: Data, agent: Agent, key: String, cursor: inout FileCursor) throws -> Generation? {
        guard let row = try JSONSerialization.jsonObject(with: data) as? LogObject else { return nil }
        let type = row.string("type")
        switch agent {
        case .dsh:
            let payload = row.object("data")
            if type == "session" {
                cursor.seedLength = row["seedLength"] as? Int
                return nil
            }
            if type == "request/header" {
                cursor.model = payload.object("header").object("config").string("model")
                return nil
            }
            guard let type, type == "assistant/message" || type == "compaction/summary",
                let date = row.eventTime("time"), let u = payload["usage"] as? LogObject
            else { return nil }
            if let seed = cursor.seedLength, let seq = row["seq"] as? Int, seq < seed { return nil }
            let message = payload.object("message"), source = message.object("source")
            let model =
                source.object("replayState").object("response").string("responseModel")
                ?? source.string("model") ?? payload.string("model") ?? cursor.model
            let out = u.counter("outputTokens"), thinking = min(out, u.counter("reasoningTokens"))
            let tokens = Tokens(
                input: u.counter("inputTokens"), output: out - thinking, read: u.counter("cacheReadTokens"),
                write: u.counter("cacheWriteTokens"), reasoning: thinking)
            // Forks copy whole calls, but redacted transcripts can reuse an ID for unrelated calls.
            let identity =
                message.string("id").map { "msg:\($0)" }
                ?? payload.string("compactionId").map { "cmp:\($0)" }
                ?? (row["seq"] as? Int).map { "seq:\($0)" } ?? key
            let route = "\(source.string("provider") ?? ""):\(model ?? "")"
            let counts = "\(tokens.input):\(tokens.output):\(tokens.read):\(tokens.write):\(tokens.reasoning)"
            let id = "\(type):\(identity):\(date.timeIntervalSince1970):\(route):\(counts)"
            return Generation(id: id, date: date, model: model, tokens: tokens, provider: source.string("provider"))
        case .kimi:
            let rawModel = row.string("model")
            let model = rawModel?.split(separator: "/").last.map(String.init)
            let concrete = model?.hasPrefix("__") == true ? nil : model
            if type == "llm.request" {
                cursor.compaction = row.string("kind") == "compaction"
                cursor.model = concrete == nil ? nil : rawModel
                return nil
            }
            let message = row.object("message"), payload = message.object("payload")
            let u: LogObject
            let date: Date
            let id: String
            if type == "usage.record" {
                let scope = row.string("usageScope")
                let wasCompaction = cursor.compaction == true
                cursor.compaction = nil
                guard scope == "turn" || (scope == "session" && wasCompaction),
                    let usage = row["usage"] as? LogObject, let stamp = row.eventTime("time")
                else { return nil }
                u = usage
                date = stamp
                id = row.string("responseId") ?? row.string("id") ?? key
            } else if message.string("type") == "StatusUpdate", let usage = payload["token_usage"] as? LogObject,
                let stamp = row.eventTime("timestamp")
            {
                u = usage
                date = stamp
                id = payload.string("message_id") ?? key
            } else {
                return nil
            }
            let tokens = Tokens(
                input: max(u.counter("inputOther"), u.counter("input_other")),
                output: u.counter("output"), read: max(u.counter("inputCacheRead"), u.counter("input_cache_read")),
                write: max(u.counter("inputCacheCreation"), u.counter("input_cache_creation")))
            return Generation(
                id: id, date: date,
                model: concrete ?? payload.string("model") ?? cursor.model?.split(separator: "/").last.map(String.init)
                    ?? "kimi-for-coding",
                tokens: tokens, rawModel: concrete == nil ? (payload.string("model") ?? cursor.model) : rawModel)
        case .zcode, .workbuddy:
            let message = row.object("message"), provider = row.object("providerData")
            if agent == .zcode, let model = row.string("model") ?? message.string("model") { cursor.model = model }
            guard let date = row.eventTime("timestamp") ?? row.eventTime("time") else { return nil }
            let raw =
                provider["rawUsage"] as? LogObject ?? message["usage"] as? LogObject
                ?? row["usage"] as? LogObject ?? row["token_usage"] as? LogObject ?? provider["usage"] as? LogObject
            guard let u = raw else { return nil }
            if agent == .workbuddy {
                guard type == "function_call" || type == "message" && row.string("role") != "user" else { return nil }
            } else if (row.string("role") ?? message.string("role")) == "user" {
                return nil
            }
            let model = provider.string("model") ?? provider.string("requestModelId") ?? cursor.model
            let id =
                provider.string("messageId") ?? provider.string("traceId") ?? message.string("id") ?? row.string("id")
                ?? key
            let input = max(
                u.counter("prompt_tokens"), u.counter("input_tokens"), u.counter("inputTokens"), u.counter("input"))
            let output = max(
                u.counter("completion_tokens"), u.counter("output_tokens"), u.counter("outputTokens"),
                u.counter("output"))
            let details = u.object("input_tokens_details")
            let read = max(
                details.counter("cached_tokens"), u.counter("cache_read_input_tokens"),
                u.counter("prompt_cache_hit_tokens"), u.counter("cached_tokens"),
                u.object("prompt_tokens_details").counter("cached_tokens"), u.counter("cacheReadInputTokens"),
                u.counter("cacheRead"))
            let write = max(
                details.counter("cache_write_tokens"), u.counter("cache_creation_input_tokens"),
                u.counter("cacheCreationInputTokens"),
                u.counter("prompt_cache_write_tokens"), u.counter("cacheWrite"))
            let reasoning = max(
                u.object("output_tokens_details").counter("reasoning_tokens"),
                u.counter("completion_thinking_tokens"), u.counter("reasoning_tokens"),
                u.object("completion_tokens_details").counter("reasoning_tokens"), u.counter("reasoningTokens"))
            let total = max(u.counter("total_tokens"), u.counter("totalTokens"), u.counter("total"))
            // Responses API input is inclusive even when total_tokens is absent.
            let inclusive = !details.isEmpty && u["input_tokens"] != nil
            let tokens = Tokens.normalizingTotals(
                input: input, output: output, read: read, write: write,
                reasoning: reasoning, total: inclusive ? input + output : total)
            let ttl = details.object("cache_write_tokens_details")
            let half = quotaNumber(ttl["ttl_30m_tokens"]).flatMap(Int.init(exactly:)) ?? -1
            let long = quotaNumber(ttl["ttl_12h_tokens"]).flatMap(Int.init(exactly:)) ?? -1
            let complete =
                validCount(half) == half && validCount(long) == long && half + long == tokens.write
                && tokens.write == details.counter("cache_write_tokens")
            return Generation(
                id: id, date: date, model: model?.lowercased(), tokens: tokens, rawModel: model,
                halfHourWrites: complete ? half : 0, twelveHourWrites: complete ? long : 0)
        default: return nil
        }
    }
}
