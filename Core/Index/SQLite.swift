import Foundation
import SQLite3

// A connection is confined to one index actor, or to a single read of one agy file.
nonisolated final class SQLite {
    struct Failure: Error {
        let code: Int32
    }

    private let handle: OpaquePointer

    init(_ url: URL, readOnly: Bool = false) throws {
        var db: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE
        // macOS routes temporary directories through /var -> /private/var.
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else {
            throw Failure(code: SQLITE_CANTOPEN)
        }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + url.lastPathComponent
        let result = sqlite3_open_v2(path, &db, flags | SQLITE_OPEN_NOFOLLOW, nil)
        guard result == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw Failure(code: result)
        }
        handle = db
        sqlite3_busy_timeout(db, 1000)
        try execute("PRAGMA trusted_schema=OFF")
        if !readOnly {
            try execute("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON")
        }
    }

    deinit { sqlite3_close_v2(handle) }

    func execute(_ sql: String) throws {
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw Failure(code: result) }
    }

    func prepare(_ sql: String) throws -> Statement {
        var pointer: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &pointer, nil)
        guard code == SQLITE_OK, let pointer else { throw Failure(code: code) }
        return Statement(pointer, connection: self)
    }

    func hasTable(_ name: String) throws -> Bool {
        let query = try prepare("SELECT 1 FROM sqlite_schema WHERE name=? AND type='table'")
        try query.bind(.text(name))
        return try query.step()
    }

    func columns(_ table: String) throws -> Set<String> {
        let query = try prepare("SELECT name FROM pragma_table_info(?)")
        try query.bind(.text(table))
        var names = Set<String>()
        while try query.step() { names.insert(query.text(0)) }
        return names
    }

    func write(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    nonisolated final class Statement {
        enum Value {
            case int(Int), number(Double), text(String), null
        }
        private let pointer: OpaquePointer
        // Finalize every statement before the connection can close.
        private let connection: SQLite
        fileprivate init(_ pointer: OpaquePointer, connection: SQLite) {
            self.pointer = pointer
            self.connection = connection
        }
        deinit { sqlite3_finalize(pointer) }

        func bind(_ values: Value...) throws {
            sqlite3_reset(pointer)
            for (offset, value) in values.enumerated() {
                let column = Int32(offset + 1)
                let code =
                    switch value {
                    case .int(let int): sqlite3_bind_int64(pointer, column, Int64(int))
                    case .number(let double): sqlite3_bind_double(pointer, column, double)
                    case .text(let text):
                        sqlite3_bind_text(
                            pointer, column, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    case .null: sqlite3_bind_null(pointer, column)
                    }
                guard code == SQLITE_OK else { throw Failure(code: code) }
            }
        }

        @discardableResult
        func step() throws -> Bool {
            let code = sqlite3_step(pointer)
            guard code == SQLITE_ROW || code == SQLITE_DONE else { throw Failure(code: code) }
            return code == SQLITE_ROW
        }

        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(pointer, column)) }
        func number(_ column: Int32) -> Double { sqlite3_column_double(pointer, column) }
        func text(_ column: Int32) -> String {
            guard let value = sqlite3_column_text(pointer, column) else { return "" }
            return String(cString: value)
        }
        func blob(_ column: Int32) -> Data {
            guard let value = sqlite3_column_blob(pointer, column) else { return Data() }
            return Data(bytes: value, count: Int(sqlite3_column_bytes(pointer, column)))
        }
    }
}
