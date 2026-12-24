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
            failed: [String: Agent], sources: [Agent: SourceStatus], codexQuota: Quota?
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

    nonisolated var pricingCacheURL: URL { folder.appending(path: "pricing-catalog.json") }

    // A failed COMMIT can leave the disk too full to restore the old file.
    // Keep the exact bytes for a local retry, independent of the download TTL.
    nonisolated struct CacheRestore: Error {
        let url: URL
        let previous: Data?

        func restore() throws {
            if let previous {
                try previous.write(to: url, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    // Finish the rollup and replace the catalog before SQLite commits. If COMMIT
    // fails, put the original bytes back. A crash between the two writes is
    // reconciled from the catalog when the startup scan opens the index.
    func reprice(_ snapshot: Snapshot, using catalog: PricingCatalog) throws -> Snapshot {
        try Task.checkCancellation()
        let url = pricingCacheURL
        let previous = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        var result = snapshot
        var replaced = false
        do {
            _ = try UsageStore(folder: folder, catalog: catalog) { store in
                result.days = try store.days()
                result.rateCardRevision = store.rateCardRevision
                try Task.checkCancellation()
                try catalog.save(to: url)
                replaced = true
                try Task.checkCancellation()
            }
        } catch {
            if replaced {
                let recovery = CacheRestore(url: url, previous: previous)
                do { try recovery.restore() } catch { throw recovery }
            }
            throw error
        }
        cachedDays = result.days
        return result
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
        if store.revisionsChanged || zone != zoneID || disabled != checkpoint?.excluded || previewDays == nil {
            checkpoint = nil
        }
        if let changes, !changes.full, let cached = checkpoint {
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
            // A full pass still enumerates and stats every source. Reuse the
            // committed cursors instead of decoding their JSON a second time.
            entries = try checkpoint?.entries ?? store.entries()
            initial = [:]
        }
        let directOnly = scope?.isEmpty == true
        var files = direct
        if !directOnly {
            checkpoint = nil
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
        if !directOnly {
            let missing = entries.compactMap { key, entry in
                scope?.contains(entry.agent) != false && !keys.contains(key) && sources[entry.agent]?.accessible == true
                    ? key : nil
            }
            if !missing.isEmpty {
                previewDays = nil
                try store.remove(missing)
                for key in missing { entries.removeValue(forKey: key) }
            }
            if let scope {
                failed = failed.filter { key, agent in
                    !scope.contains(agent) || keys.contains(key) || sources[agent]?.accessible != true
                }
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
        // Duplicate file notifications and snapshot-only updates leave all indexed sources intact.
        if directOnly, work.isEmpty, let cached = checkpoint, let previewDays {
            cachedDays = previewDays
            return Snapshot(
                days: previewDays, sources: cached.sources,
                quotas: [cached.codexQuota].compactMap { $0 } + local, scannedAt: .now,
                rateCardRevision: store.rateCardRevision)
        }
        var previewQuota: Quota?
        if !work.isEmpty, progress != nil, useCodex {
            previewQuota =
                directOnly
                ? checkpoint?.codexQuota
                : entries.values.lazy.compactMap(\.cursor.quota).max { $0.observed < $1.observed }
        }
        checkpoint = nil
        if zoneID != zone || store.revisionsChanged { previewDays = nil }
        if previewDays == nil && !entries.isEmpty { previewDays = try store.days() }
        if !work.isEmpty, let progress {
            let preview = Snapshot(
                days: previewDays ?? [], sources: initial, quotas: [previewQuota].compactMap { $0 } + local,
                rateCardRevision: store.rateCardRevision)
            await progress(0, work.count, preview)
        }

        var iterator = work.makeIterator()
        var completed = 0
        var affected: DateInterval?
        var needsFullRollup = previewDays == nil
        var lastUpdate = ContinuousClock.now
        let firstRun = entries.isEmpty
        let calendar = Calendar.current
        let recent = calendar.startOfDay(for: .now).addingTimeInterval(-7 * 86_400)
        let gemini = GeminiUsage()
        try await withThrowingTaskGroup(of: (Work, ParsedFile?).self) { group in
            func enqueue(_ item: Work, into group: inout ThrowingTaskGroup<(Work, ParsedFile?), Error>) {
                group.addTask(priority: .utility) {
                    try Task.checkCancellation()
                    do {
                        let result: ParsedFile
                        if item.file.agent == .gemini {
                            result = try await gemini.read(item.file)
                        } else {
                            result = try autoreleasepool {
                                try LogParser.parse(
                                    item.file, from: item.cursor ?? FileCursor(), collectCodexQuota: useCodex)
                            }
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
                    if item.replacing && ![Agent.gemini, .zcode, .hermes].contains(file.agent) {
                        needsFullRollup = true
                    }
                    if !needsFullRollup,
                        let times = try store.affectedTimes(
                            by: result.events, agent: file.agent, replacing: item.replacing ? file.key : nil)
                    {
                        let prior = affected ?? times
                        affected = DateInterval(start: min(prior.start, times.start), end: max(prior.end, times.end))
                    }
                    try store.store(result, file: file, replacing: item.replacing)
                    entries[file.key] = UsageStore.Entry(
                        agent: file.agent, size: file.size, inode: file.inode,
                        modified: file.modified, cursor: result.cursor
                    )
                    if firstRun, useCodex, let update = result.cursor.quota,
                        update.observed > (previewQuota?.observed ?? .distantPast)
                    {
                        previewQuota = update
                    }
                } else {
                    failed[file.key] = file.agent
                }
                completed += 1
                if let progress, ContinuousClock.now - lastUpdate > .milliseconds(500) {
                    var preview: Snapshot?
                    if firstRun && completed < work.count {
                        preview = Snapshot(
                            days: try store.days(in: recent ..< .distantFuture), sources: sources,
                            quotas: [previewQuota].compactMap { $0 } + local, rateCardRevision: store.rateCardRevision
                        )
                    }
                    await progress(completed, work.count, preview)
                    lastUpdate = .now
                }
            }
        }
        for agent in failed.values { sources[agent]?.failed += 1 }
        var quota: Quota?
        for entry in entries.values {
            if useCodex, let update = entry.cursor.quota, update.observed > (quota?.observed ?? .distantPast) {
                quota = update
            }
            sources[entry.agent]?.skippedLines += entry.cursor.skipped
            if let latest = entry.cursor.latest, latest > (sources[entry.agent]?.latest ?? .distantPast) {
                sources[entry.agent]?.latest = latest
            }
        }
        let days: [DailyUsage]
        if let previewDays, !needsFullRollup, affected == nil {
            days = previewDays
        } else if let previewDays, !needsFullRollup, let affected,
            let end = calendar.dateInterval(of: .day, for: affected.end)?.end
        {
            let start = calendar.startOfDay(for: affected.start)
            let refreshed = try store.days(in: start..<end)
            days = previewDays.prefix { $0.day >= end } + refreshed + previewDays.filter { $0.day < start }
        } else {
            days = try store.days()
        }
        cachedDays = days
        checkpoint = (entries, initial, disabled, failed, sources, quota)
        zoneID = zone
        let elapsed = String(describing: ContinuousClock.now - start)
        logger.info("Read \(work.count) of \(files.count) sources in \(elapsed, privacy: .public)")
        return Snapshot(
            days: days, sources: sources, quotas: [quota].compactMap { $0 } + local, scannedAt: .now,
            rateCardRevision: store.rateCardRevision
        )
    }
}
