import Foundation
import OSLog

actor UsageIndex {
    private let home: URL
    private let folder: URL
    private var cachedDays: [DailyUsage]?
    private var zoneID: String?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Neko", category: "Index")

    init(home: URL, folder: URL) {
        self.home = home
        self.folder = folder
    }

    func importLegacyFiles() throws {
        let old = folder.deletingLastPathComponent().appending(path: LegacyMigration.legacyID)
        try LegacyMigration.copyFiles(from: old, to: folder)
    }

    func importCursor(_ url: URL) throws -> Int {
        try CursorUsage.store(url, in: folder.appending(path: "Cursor"))
    }

    private struct Work: Sendable {
        let file: SourceFile
        let cursor: FileCursor?
        let replacing: Bool
    }

    typealias Progress = @MainActor @Sendable (_ done: Int, _ total: Int, _ preview: Snapshot?) -> Void

    func refresh(excludingQuotas disabled: Set<String> = [], progress: Progress? = nil) async throws -> Snapshot {
        let start = ContinuousClock.now
        // Each file commits independently. If the scan is interrupted, the next
        // one must read those commits instead of reusing the old rollup.
        var previewDays = cachedDays
        cachedDays = nil
        let store = try UsageStore(folder: folder)
        let (files, initial) = SourceFile.discover(home: home, imports: folder.appending(path: "Cursor"))
        var sources = initial
        var entries = try store.entries()
        let keys = Set(files.map(\.key))
        let missing = entries.compactMap { key, entry in
            !keys.contains(key) && sources[entry.agent]?.accessible == true ? key : nil
        }
        try store.remove(missing)
        for key in missing { entries.removeValue(forKey: key) }
        let useCodex = !disabled.contains("codex")
        let work = files.compactMap { file -> Work? in
            let old = entries[file.key]
            if useCodex && old?.cursor.deferredQuota == true {
                return Work(file: file, cursor: nil, replacing: true)
            }
            if let old, old.inode == file.inode, old.modified == file.modified, old.size == file.size {
                return nil
            }
            let cursor = old?.resume(for: file)
            return Work(file: file, cursor: cursor, replacing: old != nil && cursor == nil)
        }
        let local = SnapshotReader.local(home: home, folder: folder, excluding: disabled)
        var quota = useCodex ? entries.values.compactMap(\.cursor.quota).max { $0.observed < $1.observed } : nil
        let zone = TimeZone.current.identifier
        if !missing.isEmpty || zoneID != zone || store.revisionsChanged { previewDays = nil }
        if previewDays == nil && !entries.isEmpty { previewDays = try store.days() }
        if !work.isEmpty, let progress {
            let preview = Snapshot(days: previewDays ?? [], sources: initial, quotas: [quota].compactMap { $0 } + local)
            await progress(0, work.count, preview)
        }

        var iterator = work.makeIterator()
        var completed = 0
        var earliestChange: Date?
        var needsFullRollup = previewDays == nil
        var lastUpdate = ContinuousClock.now
        let firstRun = entries.isEmpty
        let recent = Calendar.current.startOfDay(for: .now).addingTimeInterval(-7 * 86_400)
        try await withThrowingTaskGroup(of: (Work, ParsedFile?).self) { group in
            func enqueue(_ item: Work, into group: inout ThrowingTaskGroup<(Work, ParsedFile?), Error>) {
                group.addTask(priority: .utility) {
                    try Task.checkCancellation()
                    let result = autoreleasepool {
                        try? LogParser.parse(item.file, from: item.cursor ?? FileCursor(), collectCodexQuota: useCodex)
                    }
                    try Task.checkCancellation()
                    return (item, result)
                }
            }
            for _ in 0..<3 {
                if let next = iterator.next() { enqueue(next, into: &group) }
            }
            while let (item, result) = try await group.next() {
                if let next = iterator.next() { enqueue(next, into: &group) }
                let file = item.file
                if let result {
                    if item.replacing { needsFullRollup = true }
                    // An upsert can move a streaming reply across midnight. Read
                    // its previous day before the final response replaces it.
                    if !needsFullRollup, let first = try store.earliestAffected(by: result.events, agent: file.agent) {
                        earliestChange = min(earliestChange ?? first, first)
                    }
                    try store.store(result, file: file, replacing: item.replacing)
                    entries[file.key] = UsageStore.Entry(
                        agent: file.agent, size: file.size, inode: file.inode,
                        modified: file.modified, cursor: result.cursor
                    )
                    if useCodex, let update = result.cursor.quota, update.observed > (quota?.observed ?? .distantPast) {
                        quota = update
                    }
                } else {
                    sources[file.agent]?.failed += 1
                }
                completed += 1
                if let progress, ContinuousClock.now - lastUpdate > .milliseconds(500) {
                    var preview: Snapshot?
                    if firstRun && completed < work.count {
                        preview = Snapshot(
                            days: try store.days(since: recent), sources: sources,
                            quotas: [quota].compactMap { $0 } + local
                        )
                    }
                    await progress(completed, work.count, preview)
                    lastUpdate = .now
                }
            }
        }
        for entry in entries.values {
            sources[entry.agent]?.skippedLines += entry.cursor.skipped
            if let latest = entry.cursor.latest, latest > (sources[entry.agent]?.latest ?? .distantPast) {
                sources[entry.agent]?.latest = latest
            }
        }
        let days: [DailyUsage]
        if let previewDays, !needsFullRollup {
            if let earliestChange {
                let start = Calendar.current.startOfDay(for: earliestChange)
                days = try store.days(since: start) + previewDays.filter { $0.day < start }
            } else {
                days = previewDays
            }
        } else {
            days = try store.days()
        }
        cachedDays = days
        zoneID = zone
        if useCodex { quota = entries.values.compactMap(\.cursor.quota).max { $0.observed < $1.observed } }
        let elapsed = String(describing: ContinuousClock.now - start)
        logger.info("Read \(work.count) of \(files.count) sources in \(elapsed, privacy: .public)")
        return Snapshot(
            days: days, sources: sources, quotas: [quota].compactMap { $0 } + local, scannedAt: .now
        )
    }
}
