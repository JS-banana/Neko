import CryptoKit
import Foundation

// Keep only the metering projection, never the original export (which
// can contain account, automation and conversation identifiers).
nonisolated enum CursorUsage {
    struct Record: Codable, Sendable {
        let date: Date
        let model: String
        let tokens: Tokens
        let usd: Double?

        var valid: Bool {
            (0..<4_102_444_800).contains(date.timeIntervalSince1970)
                && !model.isEmpty && model.utf8.count <= 192 && !model.contains(where: \.isNewline)
                && !model.contains("\0") && (usd ?? 0) >= 0 && tokens.reasoning == 0
                && [tokens.input, tokens.output, tokens.read, tokens.write].allSatisfy { validCount($0) == $0 }
        }

        var signature: String {
            let millis = Int64((date.timeIntervalSince1970 * 1000).rounded())
            return "\(millis):\(model):\(tokens.input):\(tokens.output):\(tokens.read):\(tokens.write)"
        }
    }

    static func read(_ file: SourceFile) throws -> ParsedFile {
        var result = ParsedFile(cursor: FileCursor())
        let rows: [Record]
        do {
            rows = try records(file)
        } catch {
            guard let csv = file.cursorCSV else { throw error }
            rows = try records(csv)
            result.cursor.cursorCSVStamp = csv.stamp
        }
        // Anonymous CSV and older imports must still match JSON. Count equal
        // records within an export, then match each occurrence across exports.
        for (key, matches) in Dictionary(grouping: rows.indices, by: { rows[$0].signature }) {
            // Stable pairing even if two exports order equal counts differently.
            let ordered = matches.count == 1 ? matches : matches.sorted { (rows[$0].usd ?? -1) > (rows[$1].usd ?? -1) }
            for (ordinal, index) in ordered.enumerated() {
                let row = rows[index]
                result.append(
                    Generation(
                        id: "\(key):\(ordinal)", date: row.date, model: row.model, tokens: row.tokens,
                        reportedUSD: row.usd,
                        priceSource: row.usd == 0 ? .free : .reported))
            }
        }
        return result
    }

    static func store(_ url: URL, in folder: URL, migrating: Bool = false) throws -> Int {
        let formats = migrating ? ["scopeusage"] : ["csv", "json"]
        guard let file = SourceFile(url, agent: .cursor), formats.contains(url.pathExtension.lowercased())
        else { throw CocoaError(.fileReadUnsupportedScheme) }
        let rows = try records(file)
        guard !rows.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(rows)
        guard data.count <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = folder.appending(path: name + ".scopeusage")
        if FileManager.default.fileExists(atPath: destination.path) {
            guard let existing = SourceFile(destination, agent: .cursor), existing.size == data.count,
                try Data(contentsOf: destination, options: .mappedIfSafe) == data
            else { throw CocoaError(.fileWriteFileExists) }
        } else {
            try data.write(to: destination, options: .atomic)
        }
        return rows.count
    }

    private static func records(_ file: SourceFile) throws -> [Record] {
        guard file.size <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
        let invalid = CocoaError(.fileReadCorruptFile)
        let ext = file.url.pathExtension.lowercased()
        if ext == "scopeusage" {
            let rows = try JSONDecoder().decode([Record].self, from: data)
            guard rows.allSatisfy(\.valid) else { throw invalid }
            return rows
        }
        var result: [Record] = []
        func number(_ raw: Any?) -> Double? {
            let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
            let v = (raw as? Double) ?? s.flatMap(Double.init)
            guard let v, v.isFinite, v >= 0 else { return nil }
            return v
        }
        func counter(_ raw: Any?) throws -> Int {
            if raw == nil || raw is NSNull || (raw as? String) == "" { return 0 }
            guard let n = number(raw), let i = Int(exactly: n), validCount(i) == i else { throw invalid }
            return i
        }
        var snapshots: [String: Int] = [:]
        func append(_ date: Date?, _ model: String?, _ tokens: Tokens, _ usd: Double?, eventID: String? = nil) throws {
            guard tokens.total > 0 else { return }
            guard let date, let model else { throw invalid }
            let row = Record(date: date, model: model, tokens: tokens, usd: usd)
            guard row.valid else { throw invalid }
            if let id = eventID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
                if let index = snapshots[id] {
                    let old = result[index]
                    if (tokens.total, usd ?? -1) > (old.tokens.total, old.usd ?? -1) {
                        result[index] = row
                    }
                    return
                }
                snapshots[id] = result.count
            }
            result.append(row)
        }
        if ext == "json" {
            let document = try JSONSerialization.jsonObject(with: data)
            guard let rows = (document as? LogObject)?["usageEventsDisplay"] as? [LogObject] ?? document as? [LogObject]
            else { throw invalid }
            for row in rows {
                let u = row.object("tokenUsage")
                let tokens = try Tokens(
                    input: counter(u["inputTokens"]), output: counter(u["outputTokens"]),
                    read: counter(u["cacheReadTokens"]), write: counter(u["cacheWriteTokens"]))
                let cents = number(u["totalCents"]) ?? number(row["chargedCents"]).flatMap { $0 > 0 ? $0 : nil }
                try append(
                    row.eventTime("timestamp"), row.string("model"), tokens, cents.map { $0 / 100 },
                    eventID: row.string("usageEventId"))
            }
            return result
        }
        guard let text = String(data: data, encoding: .utf8) else { throw invalid }
        var lines = text.split(whereSeparator: \.isNewline).makeIterator()
        guard let header = lines.next() else { throw invalid }
        let fields = try csvFields(header.drop(while: { $0 == "\u{FEFF}" })).map { $0.lowercased() }
        guard fields.contains("date"), fields.contains("model"), fields.contains("output tokens"),
            fields.contains("input (w/o cache write)") || fields.contains("input tokens")
        else { throw invalid }
        while let line = lines.next() {
            let values = try csvFields(line)
            guard values.count == fields.count else { throw invalid }
            func field(_ name: String) -> String? {
                guard let index = fields.firstIndex(of: name), values.indices.contains(index) else { return nil }
                return values[index]
            }
            let input = try counter(field("input (w/o cache write)") ?? field("input tokens"))
            let output = try counter(field("output tokens"))
            let read = try counter(field("cache read") ?? field("cache read tokens"))
            var write = try counter(field("input (w/ cache write)") ?? field("cache write tokens"))
            if let raw = field("total tokens"), !raw.isEmpty {
                let total = try counter(raw)
                // Both independent and cache-inclusive input columns exist.
                if total == write + output + read, write >= input { write -= input }
                guard total == input + output + read + write else { throw invalid }
            }
            let rawDate = field("date") ?? ""
            let stamp = Timestamp.parse(rawDate) ?? Timestamp.parse(rawDate + "Z")
            try append(
                stamp, field("model"),
                Tokens(input: input, output: output, read: read, write: write),
                number(field("cost")))
        }
        return result
    }

    private static func csvFields(_ row: Substring) throws -> [String] {
        var fields: [String] = [], value = ""
        var quoted = false
        var index = row.startIndex
        while index < row.endIndex {
            let c = row[index]
            row.formIndex(after: &index)
            if c == "\"" {
                if quoted, index < row.endIndex, row[index] == "\"" {
                    value.append(c); row.formIndex(after: &index)
                } else {
                    quoted.toggle()
                }
            } else if c == "," && !quoted {
                fields.append(value.trimmingCharacters(in: .whitespaces))
                value = ""
            } else {
                value.append(c)
            }
        }
        guard !quoted else { throw CocoaError(.fileReadCorruptFile) }
        fields.append(value.trimmingCharacters(in: .whitespaces))
        return fields
    }
}
