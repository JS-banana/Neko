import Foundation
import SQLite3

nonisolated enum AgyDatabase {
    // gen_metadata.#1.#4 is ModelUsageStats. Field 1 selects a model, not input.
    // The joined step has the wall-clock time when the generation lacks one.
    static func read(_ file: SourceFile) throws -> ParsedFile {
        do {
            return try read(file, from: SQLite(file.url, readOnly: true))
        } catch let error as SQLite.Failure where error.code == SQLITE_CANTOPEN {
            return try read(file, from: SQLite(checkpointedWAL: file))
        }
    }

    private static func read(_ file: SourceFile, from db: SQLite) throws -> ParsedFile {
        try db.execute("BEGIN")
        let rows = try db.prepare("SELECT idx, data FROM gen_metadata ORDER BY idx")
        var byResponse: [Data: Date] = [:]
        var byIndex: [Int: Date] = [:]
        var checkpoints: [(Date, Fields)] = []
        if let steps = try? db.prepare(
            "SELECT metadata,step_type FROM steps WHERE step_type IN (15,23) AND metadata IS NOT NULL"
        ) {
            while try steps.step() {
                let step = Fields(steps.blob(0))
                guard let date = step.child(1).date else { continue }
                let usage = step.child(9)
                if steps.int(1) == 23, usage.bytes[11]?.isEmpty == false {
                    checkpoints.append((date, usage))
                }
                if let key = usage.bytes[11] { byResponse[key] = date }
                if let index = step.child(20).integers[3] { byIndex[index] = date }
            }
        }
        var created: Date?
        if let meta = try? db.prepare("SELECT data FROM trajectory_metadata_blob LIMIT 1"), try meta.step() {
            created = Fields(meta.blob(0)).child(2).date
        }

        var result = ParsedFile(cursor: FileCursor())
        var models: [Data: String] = [:]
        var namesByNumber: [Int: Set<String>] = [:]
        var generated: Set<Data> = []
        while try rows.step() {
            try Task.checkCancellation()
            let index = rows.int(0)
            let model = Fields(rows.blob(1)).child(1)
            let usage = model.child(4)
            let response = usage.bytes[11]
            let label = model.bytes[21]
            let reported = model.bytes[19].flatMap { String(data: $0, encoding: .utf8) }
            if let label, let reported { models[label] = reported }
            let name = reported ?? label.flatMap { models[$0] }
            if let number = usage.integers[1], let name, !name.isEmpty {
                namesByNumber[number, default: []].insert(name)
            }
            guard
                let timestamp = model.child(9).child(4).date
                    ?? response.flatMap({ byResponse[$0] }) ?? byIndex[index] ?? created
            else {
                result.cursor.skipped += 1
                continue
            }
            let tokens = usage.tokens
            if let response, tokens.total > 0 { generated.insert(response) }
            let key = response.flatMap { $0.isEmpty ? nil : $0.base64EncodedString() } ?? "\(file.key):\(index)"
            result.append(Generation(id: key, date: timestamp, model: name, tokens: tokens))
        }
        // CHECKPOINT calls can exist only in steps. Resolve their model
        // number within this database, never from a different client version.
        for (date, usage) in checkpoints {
            guard let response = usage.bytes[11], !generated.contains(response) else { continue }
            let names = usage.integers[1].flatMap { namesByNumber[$0] }
            let name = names?.count == 1 ? names?.first : nil
            result.append(Generation(id: response.base64EncodedString(), date: date, model: name, tokens: usage.tokens))
        }
        return result
    }

    // The provider does not publish a schema. Decode only varints and bytes
    // at the requested levels; skip fixed-width fields and opaque messages.
    private struct Fields {
        var integers: [Int: Int] = [:]
        var bytes: [Int: Data] = [:]
        var date: Date? { integers[1].flatMap { Timestamp.epoch(Double($0)) } }
        func child(_ field: Int) -> Fields { Fields(bytes[field] ?? Data()) }

        var tokens: Tokens {
            let reasoning = validCount(integers[9])
            return Tokens(
                input: validCount(integers[2]),
                output: integers[10].map { validCount($0) } ?? max(0, validCount(integers[3]) - reasoning),
                read: validCount(integers[5]), write: validCount(integers[4]), reasoning: reasoning
            )
        }

        init(_ data: Data) {
            var i = data.startIndex
            func varint() -> UInt64? {
                var value: UInt64 = 0
                for shift in stride(from: 0, through: 63, by: 7) {
                    guard i < data.endIndex else { return nil }
                    let byte = data[i]
                    i += 1
                    value |= UInt64(byte & 0x7f) << shift
                    if byte < 0x80 { return value }
                }
                return nil
            }
            while i < data.endIndex {
                guard let tag = varint(), tag >= 8 else { return }
                let key = Int(tag >> 3)
                switch tag & 7 {
                case 0:
                    guard let value = varint() else { return }
                    integers[key] = Int(exactly: value)
                case 1: i += 8
                case 2:
                    guard let length = varint(), length <= UInt64(data.endIndex - i) else { return }
                    let end = i + Int(length)
                    bytes[key] = data[i..<end]
                    i = end
                case 5: i += 4
                default: return
                }
            }
        }
    }
}
