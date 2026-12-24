import Foundation

nonisolated struct FileCursor: Codable, Sendable {
    var offset = 0
    var model: String?
    var provider: String?
    var cumulative: CodexCounts?
    struct Response: Codable, Sendable {
        let tokens: Tokens
        let includesTotal: Bool
        let inherited: Bool
    }
    var pendingResponse: Response?
    var awaitingTurn = false
    var seedLength: Int?
    var compaction: Bool?
    var session: String?
    var forkStart: Date?
    var quota: Quota?
    var deferredQuota: Bool?
    var cursorCSVStamp: String?
    var skipped = 0
    var latest: Date?
}

nonisolated struct ParsedFile: Sendable {
    var cursor: FileCursor
    var events: [Generation] = []

    mutating func append(_ event: Generation?) {
        guard let event else { return }
        events.append(event)
        if event.tokens.total > 0 && event.date > (cursor.latest ?? .distantPast) { cursor.latest = event.date }
    }
}

nonisolated struct CodexCounts: Codable, Equatable, Sendable {
    let input_tokens: Int?
    let cached_input_tokens: Int?
    let cache_read_input_tokens: Int?
    let cache_write_input_tokens: Int?
    let output_tokens: Int?
    let reasoning_output_tokens: Int?
    let total_tokens: Int?

    // The two names describe the same counter. Resolve each snapshot before taking the delta.
    private var cacheRead: Int { max(cached_input_tokens ?? 0, cache_read_input_tokens ?? 0) }

    // Some thread snapshots report the inclusive input/output totals but
    // omit their sum. Keep the cumulative counters independent of the per-call cap.
    var threadTotal: Int? {
        if let total_tokens, total_tokens > 0 { return total_tokens }
        guard let input_tokens, let output_tokens, input_tokens >= 0, output_tokens >= 0,
            input_tokens <= Int.max - output_tokens
        else { return nil }
        return input_tokens + output_tokens
    }

    func tokens(since prior: Self?, includeReasoning: Bool) -> Tokens {
        func delta(_ current: Int?, _ previous: Int?) -> Int {
            validCount(max(0, current ?? 0) - max(0, previous ?? 0))
        }
        let input = delta(input_tokens, prior?.input_tokens)
        let read = min(input, delta(cacheRead, prior?.cacheRead))
        let write = min(input - read, delta(cache_write_input_tokens, prior?.cache_write_input_tokens))
        let output = delta(output_tokens, prior?.output_tokens)
        let reasoning = delta(reasoning_output_tokens, prior?.reasoning_output_tokens)
        let separate = !includeReasoning && delta(total_tokens, prior?.total_tokens) == input + output + reasoning
        return Tokens(
            input: input - read - write, output: separate ? output : max(0, output - reasoning),
            read: read, write: write, reasoning: separate ? reasoning : min(output, reasoning)
        )
    }
}

// Optional metadata must never invalidate a usage row.
private nonisolated struct LoggedProvider: Decodable {
    let id: String?
    init(from decoder: Decoder) {
        id = Generation.knownProvider(try? String(from: decoder))
    }
}

private nonisolated struct CodexRow: Decodable {
    struct Payload: Decodable {
        // A change to the quota schema must not discard an otherwise valid usage event.
        struct Limits: Decodable {
            let value: CodexLimits?
            init(from decoder: Decoder) { value = try? CodexLimits(from: decoder) }
        }
        struct Info: Decodable {
            let last_token_usage: CodexCounts?
            let total_token_usage: CodexCounts?
            let last_usage_includes_reasoning: Bool?
            let model: String?
        }
        let type: String?
        let id: String?
        let forked_from_id: String?
        let thread_id, thread_source, response_id: String?
        let model_provider: LoggedProvider?
        let usage, thread_token_usage: CodexCounts?
        let model: String?
        let info: Info?
        let rate_limits: Limits?
    }
    let timestamp: String
    let type: String
    let payload: Payload
}

private nonisolated struct MessageRow: Decodable {
    struct Message: Decodable {
        struct Counts: Decodable {
            struct OutputDetail: Decodable { let thinking_tokens: Int? }
            struct Cache: Decodable { let ephemeral_5m_input_tokens, ephemeral_1h_input_tokens: Int? }
            struct Cost: Decodable { let total: Double?; let totalFromProvider: Bool? }
            let input_tokens, output_tokens, cache_read_input_tokens, cache_creation_input_tokens: Int?
            let output_tokens_details: OutputDetail?
            let cache_creation: Cache?
            let input, output, cacheRead, cacheWrite, reasoning, totalTokens: Int?
            let cost: Cost?
        }
        let role: String?
        let id: String?
        let responseId, responseModel, model, stopReason: String?
        let provider: LoggedProvider?
        let usage: Counts?
    }
    let type: String
    let message: Message?
    let id, uuid, requestId, timestamp: String?
    let costUSD: Double?
}

private nonisolated struct AgyRow: Decodable {
    let created_at, model: String?
    let step_index, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, thinking_tokens: Int?
}

nonisolated func validCount(_ value: Int?) -> Int {
    guard let value, (0...1_000_000_000).contains(value) else { return 0 }
    return value
}

nonisolated enum LogParser {
    static let revision = 7

    static func parse(_ file: SourceFile, from initial: FileCursor, collectCodexQuota: Bool = true) throws -> ParsedFile
    {
        switch file.agent {
        case .agy where file.url.pathExtension == "db": return try AgyDatabase.read(file)
        case .opencode where file.url.pathExtension == "json": return try AgentLog.openCode(file)
        case .opencode, .hermes: return try AgentDatabase.read(file)
        case .zcode where file.url.pathExtension == "sqlite": return try AgentDatabase.read(file)
        case .cursor: return try CursorUsage.read(file)
        case .gemini: throw CocoaError(.fileReadUnsupportedScheme)  // Routed to the scan's GeminiUsage actor.
        default: break
        }
        let decoder = JSONDecoder()
        var result = ParsedFile(cursor: initial)
        var decodedTail = false
        let stats = try LogStream.read(file.url, offset: initial.offset, length: file.size) { bytes, offset, closed in
            switch file.agent {
            case .codex:
                guard
                    bytes.containsASCII(#""token_count""#, within: 256)
                        || bytes.containsASCII(#""token_usage_record""#, within: 128)
                        || bytes.containsASCII(#""turn_context""#, within: 128)
                        || bytes.containsASCII(#""session_meta""#, within: 128)
                        || (result.cursor.awaitingTurn && bytes.containsASCII(#""task_started""#, within: 256))
                else { return }
            case .claude, .pi:
                guard bytes.containsASCII(#""usage""#) && bytes.containsASCII(#""assistant""#) else { return }
            case .agy:
                guard bytes.containsASCII(#""input_tokens""#) || bytes.containsASCII(#""output_tokens""#) else {
                    return
                }
            case .dsh:
                guard
                    bytes.containsASCII(#""assistant/message""#, within: 192)
                        || bytes.containsASCII(#""compaction/summary""#, within: 192)
                        || bytes.containsASCII(#""request/header""#, within: 192)
                        || bytes.containsASCII(#""session""#, within: 192)
                else { return }
            case .kimi:
                guard
                    bytes.containsASCII(#""llm.request""#, within: 256)
                        || bytes.containsASCII(#""usage.record""#, within: 256)
                        || bytes.containsASCII(#""StatusUpdate""#, within: 512)
                else { return }
            case .workbuddy, .zcode:
                guard
                    bytes.containsASCII(#""usage""#) || bytes.containsASCII(#""rawUsage""#)
                        || bytes.containsASCII(#""token_usage""#)
                else { return }
            case .opencode, .cursor, .hermes, .gemini: return
            }
            let line = Data(
                bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes.baseAddress!), count: bytes.count,
                deallocator: .none)
            // A complete final object can update the cursor even without emitting an event.
            // Resume past it unless decoding fails and we need the rest of the line.
            if !closed { decodedTail = true }
            do {
                switch file.agent {
                case .dsh, .kimi, .workbuddy, .zcode:
                    let event = try AgentLog.parse(
                        line, agent: file.agent, key: "\(file.key):\(offset)", cursor: &result.cursor)
                    result.append(event)
                case .opencode, .cursor, .hermes, .gemini: return
                case .codex:
                    let row = try decoder.decode(CodexRow.self, from: line)
                    let payload = row.payload
                    guard let date = Timestamp.parse(row.timestamp) else { return }
                    if row.type == "session_meta" {
                        // A fork can contain a second, copied parent header.
                        guard result.cursor.session == nil else { return }
                        result.cursor.provider = payload.model_provider?.id
                        if let id = payload.id { result.cursor.session = fingerprint(id) }
                        if payload.forked_from_id != nil { result.cursor.forkStart = date }
                        result.cursor.awaitingTurn = payload.thread_source == "guardian_review"
                        return
                    }
                    if row.type == "turn_context" {
                        result.cursor.model = payload.model ?? result.cursor.model
                        return
                    }
                    if row.type == "event_msg", payload.type == "task_started" {
                        result.cursor.awaitingTurn = false
                        return
                    }
                    let inherited = date < (result.cursor.forkStart ?? .distantPast)
                    if row.type == "token_usage_record" {
                        guard let id = payload.response_id, !id.isEmpty, let usage = payload.usage else {
                            return
                        }
                        let tokens = usage.tokens(since: nil, includeReasoning: true)
                        guard tokens.total > 0 else { return }
                        let foreign =
                            payload.thread_id.map {
                                result.cursor.session != nil && fingerprint($0) != result.cursor.session
                            } ?? false
                        result.cursor.pendingResponse = FileCursor.Response(
                            tokens: tokens, includesTotal: payload.thread_token_usage != nil,
                            inherited: inherited || foreign)
                        guard !inherited && !foreign else { return }
                        // Compaction can leave the thread total unchanged. A response
                        // is authoritative even if the file ends before the next snapshot.
                        result.cursor.awaitingTurn = false
                        if let total = payload.thread_token_usage { result.cursor.cumulative = total }
                        result.append(
                            Generation(
                                id: "response:" + id, date: date, model: payload.model ?? result.cursor.model,
                                tokens: tokens, provider: result.cursor.provider
                            ))
                        return
                    }
                    guard row.type == "event_msg", payload.type == "token_count" else { return }
                    if !collectCodexQuota, payload.rate_limits?.value != nil { result.cursor.deferredQuota = true }
                    if collectCodexQuota, !inherited, result.cursor.pendingResponse?.inherited != true,
                        let quota = payload.rate_limits?.value?.quota(at: date),
                        date >= (result.cursor.quota?.observed ?? .distantPast)
                    {
                        result.cursor.quota = quota
                    }
                    guard let info = payload.info else { return }
                    let previous = result.cursor.cumulative
                    let total = info.total_token_usage
                    let pending = result.cursor.pendingResponse
                    result.cursor.pendingResponse = nil
                    if let total {
                        guard previous != total else { return }
                        if let count = total.threadTotal, count == previous?.threadTotal { return }
                        result.cursor.cumulative = total
                    }
                    guard !inherited, let raw = info.last_token_usage ?? total else { return }
                    // A resumed approval thread starts with the previous review's
                    // last snapshot. Keep its baseline but do not count it as new.
                    if result.cursor.awaitingTurn, let last = info.last_token_usage?.total_tokens,
                        let sum = total?.total_tokens, sum > last
                    {
                        return
                    }
                    let tokens = raw.tokens(
                        since: info.last_token_usage == nil ? previous : nil,
                        includeReasoning: info.last_usage_includes_reasoning ?? true
                    )
                    if let pending, pending.tokens.prompt == tokens.prompt, pending.tokens.generated == tokens.generated
                    {
                        // The snapshot can omit cache or reasoning details. Only a
                        // strictly advancing thread total proves another equal call.
                        guard !pending.inherited, pending.includesTotal,
                            let current = total?.threadTotal, let baseline = previous?.threadTotal, current > baseline
                        else { return }
                    }
                    let session = result.cursor.session ?? file.key
                    let key = "\(session):\(row.timestamp):\(total?.total_tokens ?? offset)"
                    result.append(
                        Generation(
                            id: key, date: date, model: info.model ?? payload.model ?? result.cursor.model,
                            tokens: tokens, provider: result.cursor.provider
                        ))
                case .claude, .pi:
                    let row = try decoder.decode(MessageRow.self, from: line)
                    guard let message = row.message, message.role == "assistant",
                        let u = message.usage, let date = Timestamp.parse(row.timestamp)
                    else { return }
                    if file.agent == .claude {
                        guard row.type == "assistant", message.model != "<synthetic>" else { return }
                        let output = validCount(u.output_tokens)
                        let reasoning = min(output, validCount(u.output_tokens_details?.thinking_tokens))
                        let tokens = Tokens(
                            input: validCount(u.input_tokens), output: output - reasoning,
                            read: validCount(u.cache_read_input_tokens),
                            write: validCount(u.cache_creation_input_tokens),
                            reasoning: reasoning
                        )
                        let id =
                            message.id.map { $0 + ":" + (row.requestId ?? "") }
                            ?? row.uuid ?? "\(file.key):\(offset)"
                        result.append(
                            Generation(
                                id: id, date: date, model: message.model, tokens: tokens,
                                fiveMinuteWrites: validCount(u.cache_creation?.ephemeral_5m_input_tokens),
                                hourWrites: validCount(u.cache_creation?.ephemeral_1h_input_tokens),
                                reportedUSD: row.costUSD
                            ))
                    } else {
                        guard row.type == "message" else { return }
                        let output = validCount(u.output), thinking = validCount(u.reasoning)
                        var tokens = Tokens(
                            input: validCount(u.input), output: output, read: validCount(u.cacheRead),
                            write: validCount(u.cacheWrite)
                        )
                        let separate = u.totalTokens == tokens.total + thinking
                        tokens.reasoning = separate ? thinking : min(output, thinking)
                        if !separate { tokens.output -= tokens.reasoning }
                        // Pi copies entries verbatim into a branch. Some backends
                        // omit response IDs, others reuse one for multiple calls.
                        let key: String
                        if let id = row.id, !id.isEmpty, let stamp = row.timestamp {
                            key = "entry:\(id):\(stamp)"
                        } else if let response = message.responseId, !response.isEmpty {
                            key = "response:" + response
                        } else {
                            key = "\(file.key):\(offset)"
                        }
                        // A free route can resolve to the same response model
                        // as the paid endpoint. Preserve its original label.
                        let source = PriceSource.client(
                            model: message.model ?? message.responseModel, amount: u.cost?.total,
                            fromProvider: u.cost?.totalFromProvider == true)
                        let name =
                            source == .free
                            ? message.model ?? message.responseModel : message.responseModel ?? message.model
                        result.append(
                            Generation(
                                id: key, date: date, model: name,
                                tokens: tokens, rawModel: message.model, provider: message.provider?.id,
                                reportedUSD: u.cost?.total, priceSource: source,
                                failed: message.stopReason == "error"
                            ))
                    }
                case .agy:
                    let row = try decoder.decode(AgyRow.self, from: line)
                    guard let date = Timestamp.parse(row.created_at) else { return }
                    let output = validCount(row.output_tokens)
                    let thinking = min(output, validCount(row.thinking_tokens))
                    result.append(
                        Generation(
                            id: "\(file.key):\(row.step_index ?? offset)", date: date, model: row.model,
                            tokens: Tokens(
                                input: validCount(row.input_tokens), output: output - thinking,
                                read: validCount(row.cache_read_tokens), write: validCount(row.cache_write_tokens),
                                reasoning: thinking
                            )
                        ))
                }
            } catch {
                if closed {
                    result.cursor.skipped += 1
                } else {
                    decodedTail = false
                }
            }
        }
        result.cursor.offset = decodedTail ? file.size : stats.offset
        result.cursor.skipped += stats.oversized
        return result
    }
}
