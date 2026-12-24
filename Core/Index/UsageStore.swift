import Foundation

// Everything in this store can be rebuilt from the logs. There are no raw
// session IDs, file paths, messages, API keys, or account identities here.
nonisolated final class UsageStore {
    static let filename = "usage-v5.sqlite"

    struct Entry {
        let agent: Agent
        let size: Int
        let inode: Int
        let modified: Double
        let cursor: FileCursor

        func resume(for file: SourceFile) -> FileCursor? {
            // Gemini CLI can revise a previous message ID anywhere in the session.
            guard agent != .gemini else { return nil }
            guard file.appendable, inode == file.inode, file.size > size, file.modified >= modified else { return nil }
            return cursor
        }
    }

    private let db: SQLite
    private let catalog: PricingCatalog?
    private let saveFile: SQLite.Statement
    private let saveEvent: SQLite.Statement
    private var committedRules: [RateCard.Rule: Int] = [:]
    private let removeFile: SQLite.Statement
    let revisionsChanged: Bool
    let rateCardRevision: String

    init(
        folder: URL, catalog: PricingCatalog? = RateCard.activeCatalog,
        onReprice: ((UsageStore) throws -> Void)? = nil
    ) throws {
        self.catalog = catalog
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        // Leave the older indexes untouched for rollback.
        let url = folder.appending(path: Self.filename)
        db = try SQLite(url)
        try db.execute(
            """
            CREATE TABLE IF NOT EXISTS revisions (parser INTEGER NOT NULL, rate_card TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS files (
                id TEXT PRIMARY KEY, agent TEXT NOT NULL, size INTEGER, inode INTEGER,
                modified REAL, cursor TEXT NOT NULL
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS price_rules (
                id INTEGER PRIMARY KEY, rule TEXT NOT NULL UNIQUE
            );
            CREATE TABLE IF NOT EXISTS events (
                file TEXT REFERENCES files(id) ON DELETE CASCADE, event TEXT, agent TEXT, model TEXT,
                time INTEGER, input INTEGER, output INTEGER, read INTEGER, write INTEGER, reasoning INTEGER,
                cost REAL,price_source INTEGER,aggregate_record INTEGER,surcharge REAL,cache_cost REAL,
                cache_savings REAL,hour_writes INTEGER NOT NULL,
                raw_model TEXT,provider TEXT,write_5m INTEGER NOT NULL,write_30m INTEGER NOT NULL,
                write_12h INTEGER NOT NULL,rule_id INTEGER REFERENCES price_rules(id),PRIMARY KEY (file, event)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS events_time ON events(time);
            CREATE INDEX IF NOT EXISTS event_identity ON events(agent,event,time);
            """)
        removeFile = try db.prepare("DELETE FROM files WHERE id=?")
        saveFile = try db.prepare(
            """
            INSERT INTO files VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
                size=excluded.size, inode=excluded.inode, modified=excluded.modified, cursor=excluded.cursor
            """)
        saveEvent = try db.prepare(
            """
            INSERT INTO events VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(file,event) DO UPDATE SET model=excluded.model, time=excluded.time,
                input=excluded.input, output=excluded.output,hour_writes=excluded.hour_writes,
                read=excluded.read, write=excluded.write, reasoning=excluded.reasoning, cost=excluded.cost,
                price_source=excluded.price_source,aggregate_record=excluded.aggregate_record,
                surcharge=excluded.surcharge,cache_cost=excluded.cache_cost,cache_savings=excluded.cache_savings,
                raw_model=excluded.raw_model,provider=excluded.provider,write_5m=excluded.write_5m,
                write_30m=excluded.write_30m,write_12h=excluded.write_12h,rule_id=excluded.rule_id
            WHERE (excluded.output+excluded.reasoning, excluded.input+excluded.read+excluded.write, excluded.cost IS NOT NULL, excluded.price_source<>0,
                       excluded.write_5m+excluded.hour_writes+excluded.write_30m+excluded.write_12h)
                > (events.output+events.reasoning, events.input+events.read+events.write, events.cost IS NOT NULL, events.price_source<>0,
                   events.write_5m+events.hour_writes+events.write_30m+events.write_12h)
            """)

        rateCardRevision = RateCard.revision(for: catalog)
        let versions = try db.prepare("SELECT parser,rate_card FROM revisions WHERE rowid=1")
        let parserMatches = try versions.step() && versions.int(0) == LogParser.revision
        // Only a real scan can rebuild obsolete cursors and their events.
        if onReprice != nil && !parserMatches { throw CocoaError(.fileReadCorruptFile) }
        revisionsChanged = !parserMatches || versions.text(1) != rateCardRevision
        if revisionsChanged {
            try db.write {
                if parserMatches {
                    try reprice(url, activating: onReprice != nil)
                } else {
                    // Old cursors can no longer be decoded or resumed. Original
                    // logs and manual Cursor imports live outside this cache.
                    try db.execute("DELETE FROM files")
                }
                try db.execute(
                    "DELETE FROM price_rules WHERE id NOT IN (SELECT rule_id FROM events WHERE rule_id IS NOT NULL)")
                try db.execute("PRAGMA user_version=5")
                let save = try db.prepare("INSERT OR REPLACE INTO revisions(rowid,parser,rate_card) VALUES(1,?,?)")
                try Task.checkCancellation()
                try save.bind(.int(LogParser.revision), .text(rateCardRevision))
                try save.step()
                try onReprice?(self)
            }
        } else {
            try onReprice?(self)
        }
    }

    // Publish new IDs only after COMMIT. A rollback can invalidate all IDs
    // inserted while reading a file, even when this store retries the next file.
    private func ruleID(_ rule: RateCard.Rule?, ids: inout [RateCard.Rule: Int]) throws -> SQLite.Statement.Value {
        guard let rule else { return .null }
        if let id = ids[rule] { return .int(id) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let value = SQLite.Statement.Value.text(String(decoding: try encoder.encode(rule), as: UTF8.self))
        let save = try db.prepare("INSERT OR IGNORE INTO price_rules(rule) VALUES(?)")
        try save.bind(value)
        try save.step()
        let find = try db.prepare("SELECT id FROM price_rules WHERE rule=?")
        try find.bind(value)
        guard try find.step() else { throw CocoaError(.fileReadCorruptFile) }
        let id = find.int(0)
        ids[rule] = id
        return .int(id)
    }

    private func reprice(_ url: URL, activating: Bool) throws {
        var ids: [RateCard.Rule: Int] = [:]
        // Read the pre-update WAL snapshot through a second connection. Keep
        // logged prices intact and refresh only their matching breakdowns.
        let rows = try SQLite(url, readOnly: true).prepare(
            """
            SELECT file,event,model,time,input,output,read,write,reasoning,hour_writes,price_source,cost,write_12h,rule_id IS NOT NULL AND cost IS NOT NULL
            FROM events WHERE aggregate_record=0 AND price_source<>\(PriceSource.free.rawValue)
                AND input+output+read+write+reasoning>0
            """)
        let update = try db.prepare(
            """
            UPDATE events SET cost=?1,surcharge=?2,cache_cost=?3,cache_savings=?4,rule_id=?7
            WHERE file=?5 AND event=?6 AND (cost,surcharge,cache_cost,cache_savings,rule_id) IS NOT (?1,?2,?3,?4,?7)
            """)
        while try rows.step() {
            try Task.checkCancellation()
            let logged = rows.int(10) == PriceSource.rateCard.rawValue ? nil : rows.number(11)
            let tokens = Tokens(
                input: rows.int(4), output: rows.int(5), read: rows.int(6), write: rows.int(7), reasoning: rows.int(8))
            let (rule, quote) = RateCard.assess(
                rows.text(2), at: Date(timeIntervalSince1970: rows.number(3)), tokens: tokens,
                hourWrites: rows.int(9), twelveHourWrites: rows.int(12), matching: logged, catalog: catalog)
            // v1 feeds can still pass structural validation but make a
            // previously matched rate unusable (e.g. conflicting 12h writes).
            if activating, logged == nil, rows.int(13) != 0, quote == nil {
                throw PricingCatalog.Rejection.rules
            }
            try update.bind(
                (logged ?? quote?.cost).map(SQLite.Statement.Value.number) ?? .null,
                quote?.surcharge.map(SQLite.Statement.Value.number) ?? .null,
                quote.map { .number($0.cacheCost) } ?? .null,
                quote.map { .number($0.cacheSavings) } ?? .null,
                .text(rows.text(0)), .text(rows.text(1)), try ruleID(rule, ids: &ids))
            try update.step()
        }
    }

    func entries() throws -> [String: Entry] {
        let query = try db.prepare("SELECT id,agent,size,inode,modified,cursor FROM files")
        var result: [String: Entry] = [:]
        let decoder = JSONDecoder()
        while try query.step() {
            guard let agent = Agent(rawValue: query.text(1)) else { continue }
            let cursor = try decoder.decode(FileCursor.self, from: Data(query.text(5).utf8))
            result[query.text(0)] = Entry(
                agent: agent, size: query.int(2), inode: query.int(3),
                modified: query.number(4), cursor: cursor
            )
        }
        return result
    }

    func remove(_ keys: [String]) throws {
        guard !keys.isEmpty else { return }
        try db.write {
            for key in keys {
                try removeFile.bind(.text(key))
                try removeFile.step()
            }
        }
    }

    func store(_ parsed: ParsedFile, file: SourceFile, replacing: Bool) throws {
        let cursor = String(decoding: try JSONEncoder().encode(parsed.cursor), as: UTF8.self)
        var ids = committedRules
        try db.write {
            if replacing {
                try removeFile.bind(.text(file.key))
                try removeFile.step()
            }
            try saveFile.bind(
                .text(file.key), .text(file.agent.rawValue), .int(file.size),
                .int(file.inode), .number(file.modified), .text(cursor)
            )
            try saveFile.step()
            for event in parsed.events {
                let t = event.tokens
                try saveEvent.bind(
                    .text(file.key), .text(event.key), .text(file.agent.rawValue), .text(event.model),
                    .int(Int(event.date.timeIntervalSince1970)), .int(t.input), .int(t.output),
                    .int(t.read), .int(t.write), .int(t.reasoning),
                    event.cost.map(SQLite.Statement.Value.number) ?? .null, .int(event.source.rawValue),
                    .int(event.aggregate ? 1 : 0), event.surcharge.map(SQLite.Statement.Value.number) ?? .null,
                    event.cacheCost.map(SQLite.Statement.Value.number) ?? .null,
                    event.cacheSavings.map(SQLite.Statement.Value.number) ?? .null, .int(event.hourWrites),
                    event.rawModel.map(SQLite.Statement.Value.text) ?? .null,
                    event.provider.map(SQLite.Statement.Value.text) ?? .null, .int(event.fiveMinuteWrites),
                    .int(event.halfHourWrites), .int(event.twelveHourWrites), try ruleID(event.rule, ids: &ids)
                )
                try saveEvent.step()
            }
        }
        committedRules = ids
    }

    // A stronger copy can move the winning event to an earlier or later day.
    // Include every prior copy before the upsert changes its timestamp.
    func affectedTimes(by events: [Generation], agent: Agent, replacing file: String?) throws -> DateInterval? {
        guard !events.isEmpty || file != nil else { return nil }
        var first = Int.max
        var last = Int.min
        func include(_ time: Int) {
            first = min(first, time)
            last = max(last, time)
        }
        if let file {
            // A rewrite may drop a message entirely and reveal a copy on another day.
            let old = try db.prepare(
                """
                SELECT copy.time FROM events AS original JOIN events AS copy
                    ON copy.agent=original.agent AND copy.event=original.event
                WHERE original.file=?
                """)
            try old.bind(.text(file))
            while try old.step() { include(old.int(0)) }
        }
        let query = try db.prepare("SELECT time FROM events WHERE agent=? AND event=?")
        for event in events {
            include(Int(event.date.timeIntervalSince1970))
            try query.bind(.text(agent.rawValue), .text(event.key))
            while try query.step() { include(query.int(0)) }
        }
        guard first <= last else { return nil }
        return DateInterval(
            start: Date(timeIntervalSince1970: Double(first)), end: Date(timeIntervalSince1970: Double(last)))
    }

    // Compare against *all* copies, even during a partial rollup. Prefer
    // complete responses, then known prices and the original timestamp.
    func days(in range: Range<Date>? = nil) throws -> [DailyUsage] {
        let query = try db.prepare(
            """
            SELECT unixepoch(time,'unixepoch','localtime','start of day','utc') AS day, agent, model,
                SUM(input), SUM(output), SUM(read), SUM(write), SUM(reasoning),
                SUM(has_usage), SUM(cost), SUM(has_usage) - COUNT(cost), COUNT(*) - SUM(has_usage),
                SUM(aggregate_record), SUM(price_source = \(PriceSource.reported.rawValue)),
                SUM(price_source = \(PriceSource.clientEstimate.rawValue)), SUM(price_source = \(PriceSource.free.rawValue)),
                COUNT(cache_cost), COUNT(surcharge), SUM(surcharge), SUM(cache_cost), SUM(cache_savings),
                SUM(write_12h), SUM(write-write_5m-hour_writes-write_30m-write_12h)
            FROM (
                SELECT time,agent,model,input,output,read,write,reasoning,cost,price_source,aggregate_record,
                    surcharge,cache_cost,cache_savings,write_5m,hour_writes,write_30m,write_12h,(input+output+read+write+reasoning>0) AS has_usage
                FROM events AS e
                WHERE \(range == nil ? "" : "e.time >= ? AND e.time < ? AND ")NOT EXISTS (
                    SELECT 1 FROM events AS other
                    WHERE other.agent=e.agent AND other.event=e.event AND other.file<>e.file
                    AND (other.output+other.reasoning,other.input+other.read+other.write,
                         other.cost IS NOT NULL,other.price_source<>0,
                         other.write_5m+other.hour_writes+other.write_30m+other.write_12h,-other.time,other.file)
                      > (e.output+e.reasoning,e.input+e.read+e.write,e.cost IS NOT NULL,e.price_source<>0,
                         e.write_5m+e.hour_writes+e.write_30m+e.write_12h,-e.time,e.file)
                )
            ) GROUP BY day,agent,model ORDER BY day DESC,agent,model
            """)
        if let range {
            try query.bind(
                .int(Int(range.lowerBound.timeIntervalSince1970)), .int(Int(range.upperBound.timeIntervalSince1970)))
        }
        var result: [DailyUsage] = []
        while try query.step() {
            guard let agent = Agent(rawValue: query.text(1)) else { continue }
            let tokens = Tokens(
                input: query.int(3), output: query.int(4), read: query.int(5),
                write: query.int(6), reasoning: query.int(7)
            )
            result.append(
                DailyUsage(
                    day: Date(timeIntervalSince1970: query.number(0)), agent: agent, model: query.text(2),
                    usage: Usage(
                        tokens: tokens, requests: query.int(8), cost: query.number(9), unpriced: query.int(10),
                        failures: query.int(11), aggregates: query.int(12),
                        pricing: Pricing(
                            reported: query.int(13), clientEstimated: query.int(14), free: query.int(15),
                            explained: query.int(16), longRequests: query.int(17), surcharge: query.number(18),
                            cacheCost: query.number(19), cacheSavings: query.number(20),
                            twelveHourWrites: query.int(21), unknownWrites: query.int(22))
                    )
                ))
        }
        return result
    }
}
