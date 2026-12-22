import Foundation
import OSLog

actor UsageIndex {
    private let home: URL
    private let folder: URL
    private(set) var recentLogs: [SourceFile] = []
    private var cachedDays: [DailyUsage]?
    private var zoneID: String?
    private var checkpoint:
        (
            entries: [String: UsageStore.Entry], initial: [Agent: SourceStatus], excluded: Set<String>,
            failed: [String: Agent]
        )?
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

    func refresh(excludingQuotas disabled: Set<String> = [], changes: UsageChanges? = nil, progress: Progress? = nil)
        async throws -> Snapshot
    {
        let start = ContinuousClock.now
        // Each file commits independently. If the scan is interrupted, the next
        // one must read those commits instead of reusing the old rollup.
        var previewDays = cachedDays
        cachedDays = nil
        let store = try UsageStore(folder: folder)
        let zone = TimeZone.current.identifier
        var scope: Set<Agent>?
        var direct: [SourceFile] = []
        var entries: [String: UsageStore.Entry]
        var initial: [Agent: SourceStatus]
        var failed: [String: Agent] = [:]
        if let changes, !changes.full, let cached = checkpoint, !store.revisionsChanged,
            zone == zoneID, disabled == cached.excluded, previewDays != nil
        {
            entries = cached.entries
            initial = cached.initial
            failed = cached.failed
            var clients = changes.rescan
            for (url, agent) in changes.files where !clients.contains(agent) {
                // Only fast-path files previously accepted by the normal discovery rules.
                if let file = SourceFile(url, agent: agent), let old = entries[file.key],
                    old.agent == agent, old.inode == file.inode
                {
                    direct.append(file)
                } else {
                    clients.insert(agent)
                }
            }
            scope = clients
            direct.removeAll { clients.contains($0.agent) }
        } else {
            entries = try store.entries()
            initial = [:]
        }
        checkpoint = nil
        var files = direct
        if scope?.isEmpty != true {
            let discovered = SourceFile.discover(home: home, imports: folder.appending(path: "Cursor"), only: scope)
            files += discovered.files
            for (agent, status) in discovered.status where scope?.contains(agent) != false {
                initial[agent] = status
            }
        }
        var sources = initial
        // A damaged JSON cache can outlive the CSV that supplied its indexed rows.
        let keys = Set(
            files.compactMap { file -> String? in
                if file.agent == .cursor, entries[file.key]?.cursor.cursorCSVStamp != nil, file.cursorCSV == nil {
                    return nil
                }
                return file.key
            })
        // Keep only a bounded set of active logs for writers that keep a descriptor open.
        let retained = recentLogs.filter { scope?.contains($0.agent) == false && !keys.contains($0.key) }
        let candidates = retained + files.filter(\.appendable)
        recentLogs = Dictionary(grouping: candidates, by: \.agent).values.flatMap {
            $0.sorted { $0.modified > $1.modified }.prefix(4)
        }
        let missing = entries.compactMap { key, entry in
            scope?.contains(entry.agent) != false && !keys.contains(key) && sources[entry.agent]?.accessible == true
                ? key : nil
        }
        try store.remove(missing)
        for key in missing { entries.removeValue(forKey: key) }
        if let scope {
            failed = failed.filter { key, agent in
                !scope.contains(agent) || keys.contains(key) || sources[agent]?.accessible != true
            }
        }
        let useCodex = !disabled.contains("codex")
        let work = files.compactMap { file -> Work? in
            let old = entries[file.key]
            if failed.removeValue(forKey: file.key) != nil || (useCodex && old?.cursor.deferredQuota == true) {
                return Work(file: file, cursor: nil, replacing: old != nil)
            }
            if let old, old.inode == file.inode, old.modified == file.modified, old.size == file.size,
                old.cursor.cursorCSVStamp == nil || old.cursor.cursorCSVStamp == file.cursorCSV?.stamp
            {
                return nil
            }
            let cursor = old?.resume(for: file)
            return Work(file: file, cursor: cursor, replacing: old != nil && cursor == nil)
        }
        let local = SnapshotReader.local(home: home, folder: folder, excluding: disabled)
        var quota = useCodex ? entries.values.compactMap(\.cursor.quota).max { $0.observed < $1.observed } : nil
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
                    do {
                        let result = try autoreleasepool {
                            try LogParser.parse(
                                item.file, from: item.cursor ?? FileCursor(), collectCodexQuota: useCodex)
                        }
                        try Task.checkCancellation()
                        return (item, result)
                    } catch let failure as SQLite.Failure where failure.canRetryRead && item.file.agent == .agy {
                        try await Task.sleep(for: .milliseconds(250))
                        guard let file = SourceFile(item.file.url, agent: .agy), file.size > 0 else {
                            return (item, nil)
                        }
                        let retry = Work(file: file, cursor: nil, replacing: item.replacing)
                        let result = autoreleasepool { try? AgyDatabase.read(file) }
                        try Task.checkCancellation()
                        return (retry, result)
                    } catch {
                        try Task.checkCancellation()
                        return (item, nil)
                    }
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
                    failed[file.key] = file.agent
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
        for agent in failed.values { sources[agent]?.failed += 1 }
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
        checkpoint = (entries, initial, disabled, failed)
        zoneID = zone
        if useCodex { quota = entries.values.compactMap(\.cursor.quota).max { $0.observed < $1.observed } }
        let elapsed = String(describing: ContinuousClock.now - start)
        logger.info("Read \(work.count) of \(files.count) sources in \(elapsed, privacy: .public)")
        return Snapshot(
            days: days, sources: sources, quotas: [quota].compactMap { $0 } + local, scannedAt: .now
        )
    }
}
