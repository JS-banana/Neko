import Foundation

// Project only model, time, identity and usage. None of the SQL below
// retrieves message bodies, workspace paths, billing endpoints or account IDs.
nonisolated enum AgentDatabase {
    static func read(_ file: SourceFile) throws -> ParsedFile {
        let db = try SQLite(file.url, readOnly: true)
        try db.execute("BEGIN")
        var result = ParsedFile(cursor: FileCursor())
        if file.agent == .hermes {
            try hermes(db, profile: file.key, into: &result)
            return result
        }
        let zcode = file.agent == .zcode
        let hasUsage = zcode ? try db.hasTable("model_usage") : false
        var covered = Set<String>()
        if hasUsage {
            let columns = try db.columns("model_usage")
            let provider = columns.contains("provider_total_tokens") ? "provider_total_tokens" : "NULL"
            let total =
                columns.contains("computed_total_tokens")
                ? "COALESCE(NULLIF(computed_total_tokens,0),\(provider))" : provider
            let query = try db.prepare(
                """
                SELECT id, model_id, COALESCE(NULLIF(completed_at,0),started_at),
                    input_tokens,output_tokens,cache_read_input_tokens,cache_creation_input_tokens,
                    reasoning_tokens,\(total),\(columns.contains("status") ? "status" : "NULL"),
                    \(columns.contains("assistant_message_id") ? "assistant_message_id" : "NULL")
                FROM model_usage
                """)
            while try query.step() {
                try Task.checkCancellation()
                let tokens = Tokens.normalizingTotals(
                    input: query.int(3), output: query.int(4), read: query.int(5),
                    write: query.int(6), reasoning: query.int(7), total: query.int(8))
                let failed = query.text(9) == "error"
                guard tokens.total > 0 || failed else { continue }
                guard let date = Timestamp.epoch(query.number(2)) else { result.cursor.skipped += 1; continue }
                if !query.text(10).isEmpty { covered.insert(query.text(10)) }
                result.append(
                    Generation(
                        id: "request:" + query.text(0), date: date, model: query.text(1).lowercased(),
                        tokens: tokens, rawModel: query.text(1), failed: failed))
            }
        }

        // OpenCode v2 moved the role to a column and kept the old rows.
        // ZCode's earlier messages have the same JSON layout, but include
        // cache hits and reasoning in the input/output totals.
        var hasMessages = false
        for table in (zcode ? ["message"] : ["session_message", "message"]) where try db.hasTable(table) {
            hasMessages = true
            let modern = table == "session_message"
            let role = modern ? "type" : "json_extract(data,'$.role')"
            let query = try db.prepare(
                """
                SELECT id,COALESCE(json_extract(data,'$.time.created'),time_created),
                    COALESCE(json_extract(data,'$.time.completed'),json_extract(data,'$.time.created'),time_created),
                    COALESCE(json_extract(data,'$.model.id'),json_extract(data,'$.modelID'),json_extract(data,'$.modelId')),
                    json_extract(data,'$.tokens.input'),json_extract(data,'$.tokens.output'),
                    json_extract(data,'$.tokens.cache.read'),json_extract(data,'$.tokens.cache.write'),
                    json_extract(data,'$.tokens.reasoning'),json_extract(data,'$.tokens.total'),
                    json_extract(data,'$.cost'),json_type(data,'$.error')='object',
                    COALESCE(json_extract(data,'$.model.providerID'),json_extract(data,'$.providerID'))
                FROM \(table)
                WHERE CASE WHEN json_valid(data) THEN \(role) IN ('assistant','compaction') ELSE 0 END
                """)
            while try query.step() {
                try Task.checkCancellation()
                let id = query.text(0)
                guard !covered.contains(id) else { continue }
                let tokens =
                    zcode
                    ? Tokens.normalizingTotals(
                        input: query.int(4), output: query.int(5), read: query.int(6),
                        write: query.int(7), reasoning: query.int(8), total: query.int(9))
                    : Tokens(
                        input: validCount(query.int(4)), output: validCount(query.int(5)),
                        read: validCount(query.int(6)),
                        write: validCount(query.int(7)), reasoning: validCount(query.int(8)))
                let failed = query.int(11) == 1
                guard tokens.total > 0 || failed else { continue }
                guard let date = Timestamp.epoch(query.number(2)) else { result.cursor.skipped += 1; continue }
                covered.insert(id)
                let model = zcode ? query.text(3).lowercased() : query.text(3)
                let key = messageKey(id: id, created: query.int(1), model: model, tokens: tokens)
                let source = PriceSource.client(model: model, amount: query.number(10))
                result.append(
                    Generation(
                        id: key, date: date, model: model, tokens: tokens, rawModel: query.text(3),
                        provider: query.text(12), reportedUSD: query.number(10),
                        priceSource: source, failed: failed))
            }
        }
        if !hasMessages && !hasUsage { throw CocoaError(.fileReadCorruptFile) }
        return result
    }

    // On fork, OpenCode rewrites message IDs but preserves the exact original
    // millisecond timestamp and counters. Never merge coarse timestamps by size.
    static func messageKey(id: String, created: Int, model: String, tokens: Tokens) -> String {
        guard created > 10_000_000_000, tokens.total > 0 else { return "message:" + id }
        return "\(created):\(model):\(tokens.input):\(tokens.output):\(tokens.read):\(tokens.write):\(tokens.reasoning)"
    }

    private static func hermes(_ db: SQLite, profile: String, into result: inout ParsedFile) throws {
        let sessions = try db.columns("sessions")
        guard sessions.contains("started_at") else { throw CocoaError(.fileReadCorruptFile) }
        var itemized = Set<String>()
        let fallback = ["last_activity_at", "ended_at", "started_at"].filter { sessions.contains($0) }
            .map { "NULLIF(s.\($0),0)" }.joined(separator: ",")
        for table in ["session_model_usage", "sessions"] where try db.hasTable(table) {
            let detail = table == "session_model_usage"
            let columns = try db.columns(table)
            let source = detail ? "session_model_usage u JOIN sessions s ON s.id=u.session_id" : "sessions s"
            let prefix = detail ? "u." : "s."
            let last = detail && columns.contains("last_seen") ? "NULLIF(u.last_seen,0)," : ""
            let fields = [
                "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "reasoning_tokens",
                "actual_cost_usd", "estimated_cost_usd", "billing_provider",
            ].map { columns.contains($0) ? prefix + $0 : "0" }.joined(separator: ",")
            let query = try db.prepare(
                """
                SELECT s.id,\(prefix)model,COALESCE(\(last)\(fallback),0),\(fields)
                FROM \(source)
                """)
            while try query.step() {
                try Task.checkCancellation()
                let session = query.text(0)
                if !detail && itemized.contains(session) { continue }
                // Hermes CanonicalUsage already includes reasoning in output.
                // The counters cover a session, not a single bounded request.
                guard (3...7).allSatisfy({ (0...1_000_000_000_000).contains(query.int(Int32($0))) })
                else { result.cursor.skipped += 1; continue }
                let output = query.int(4), thought = min(query.int(7), output)
                let tokens = Tokens(
                    input: query.int(3), output: output - thought, read: query.int(5),
                    write: query.int(6), reasoning: thought)
                guard tokens.total > 0 else { continue }
                guard let date = Timestamp.epoch(query.number(2)) else { result.cursor.skipped += 1; continue }
                if detail { itemized.insert(session) }
                let actual = query.number(8)
                // Session totals lack per-call context lengths. Do not invent
                // requests or price a whole session as one long-context call.
                let model = query.text(1)
                let key = "\(profile):\(session):\(model):\(result.events.count)"
                result.append(
                    Generation(
                        id: key, date: date, model: model, tokens: tokens,
                        provider: query.text(10), reportedUSD: actual > 0 ? actual : query.number(9),
                        priceSource: actual > 0 ? .reported : .clientEstimate,
                        aggregate: true))
            }
        }
    }
}
