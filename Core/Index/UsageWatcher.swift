import CoreServices
import Foundation

// A partial pass may only reconcile deletions for clients it actually enumerated.
nonisolated struct UsageChanges: Sendable {
    var files: [URL: Agent] = [:]
    var rescan: Set<Agent> = []
    var snapshots = false
    var full = false

    var isEmpty: Bool { !full && !snapshots && files.isEmpty && rescan.isEmpty }

    mutating func merge(_ next: Self) {
        if full { return }
        if next.full || files.count + next.files.count > 512 {
            self = Self(full: true)
            return
        }
        snapshots = snapshots || next.snapshots
        rescan.formUnion(next.rescan)
        files.merge(next.files) { _, new in new }
    }
}

nonisolated struct UsageLocations: Sendable {
    private let logs: [(Agent, String)]
    private let databases: [(Agent, String)]
    private let snapshots: Set<String>
    private let hudConfig: String
    private let aliases: [(String, String)]
    let roots: Set<String>

    init(home: URL, folder: URL) {
        let home = home.resolvingSymlinksInPath()
        let folder = folder.resolvingSymlinksInPath()
        logs = SourceFile.logDirectories.map { ($0.0, home.appending(path: $0.1).path) }
        databases =
            [
                (.agy, ".gemini/antigravity-cli"), (.opencode, ".local/share/opencode"),
                (.hermes, ".hermes"), (.zcode, ".zcode"), (.cursor, ".config/tokens/cursor-cache"),
            ].map { (agent: Agent, directory: String) in (agent, home.appending(path: directory).path) }
            + [(.cursor, folder.appending(path: "Cursor").path)]
        hudConfig = home.appending(path: ".claude/plugins/claude-hud/config.json").path
        let paths =
            [
                folder.appending(path: "claude-limits.json"), folder.appending(path: "agy-limits.json"),
                home.appending(path: ".claude/tokenscope-usage.json"),
                home.appending(path: ".claude/plugins/claude-hud/heartbeat.json"),
            ]
            + SnapshotReader.hudFiles(home: home).map { $0.0 }
        snapshots = Set(paths.map(\.path))
        var folders = (logs + databases).map { $0.1 }
        folders += paths.map { $0.deletingLastPathComponent().path }
        // Do not subscribe to the whole home directory for an absent client.
        var existing: Set<String> = []
        for path in folders {
            var dir = URL(filePath: path)
            while dir.path != home.path && dir.path != "/" {
                if FileManager.default.fileExists(atPath: dir.path) {
                    existing.insert(dir.path)
                    break
                }
                if dir.path == folder.path { break }
                dir.deleteLastPathComponent()
            }
        }
        roots = existing.filter { candidate in
            !existing.contains { candidate.hasPrefix($0 + "/") }
        }
        // FSEvents reports physical paths (e.g. /private/var). Resolve the root
        // once, since a removed or renamed file may no longer be resolvable.
        aliases = roots.compactMap { root in
            guard let buffer = realpath(root, nil) else { return nil }
            defer { free(buffer) }
            let physical = String(cString: buffer)
            return physical == root ? nil : (physical, root)
        }
    }

    func record(_ rawPath: String, flags: FSEventStreamEventFlags, in changes: inout UsageChanges) {
        var path = rawPath
        if let (physical, root) = aliases.first(where: { rawPath == $0.0 || rawPath.hasPrefix($0.0 + "/") }) {
            path = root + rawPath.dropFirst(physical.count)
        }
        let lost =
            kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged
            | kFSEventStreamEventFlagEventIdsWrapped
        if flags & UInt32(lost) != 0 || path == hudConfig {
            changes.full = true
            return
        }
        if snapshots.contains(path) { changes.snapshots = true; return }
        let directory = flags & UInt32(kFSEventStreamEventFlagItemIsDir) != 0
        let structural = flags & UInt32(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemRemoved) != 0
        for (agent, root) in logs where path == root || path.hasPrefix(root + "/") {
            let url = URL(filePath: path)
            if directory || path == root || (structural && SourceFile.accepts(url, for: agent)) {
                changes.rescan.insert(agent)
            } else if SourceFile.accepts(url, for: agent) {
                changes.files[url] = agent
            }
            return
        }
        for (agent, root) in databases where path == root || path.hasPrefix(root + "/") {
            let relative = String(path.dropFirst(root.count + 1))
            let file = relative.hasSuffix("-wal") ? String(relative.dropLast(4)) : relative
            switch agent {
            case .opencode:
                guard
                    (file.hasPrefix("opencode") && file.hasSuffix(".db"))
                        || (file.hasPrefix("storage/message/") && file.hasSuffix(".json")) || (directory && structural)
                else { return }
            case .zcode:
                guard
                    file == "cli/db/db.sqlite" || (file.hasPrefix("projects/") && file.hasSuffix(".jsonl"))
                        || (directory && structural)
                else { return }
            case .hermes:
                guard
                    file == "state.db" || (file.hasPrefix("profiles/") && file.hasSuffix("/state.db"))
                        || (directory && structural)
                else { return }
            case .cursor:
                guard
                    file.hasSuffix(".scopeusage")
                        || (file.hasPrefix("usage.") && (file.hasSuffix(".csv") || file.hasSuffix(".json")))
                        || (directory && structural)
                else { return }
            case .agy:
                guard
                    (file.hasPrefix("conversations/") && file.hasSuffix(".db"))
                        || (file.hasPrefix("brain/") && file.hasSuffix("/.system_generated/logs/transcript.jsonl"))
                        || (directory && structural)
                else { return }
            default: return
            }
            changes.rescan.insert(agent)
            return
        }
    }
}

nonisolated final class UsageWatcher {
    private final class Handler {
        let locations: UsageLocations
        let changed: @Sendable (UsageChanges) -> Void
        init(_ locations: UsageLocations, _ changed: @escaping @Sendable (UsageChanges) -> Void) {
            self.locations = locations
            self.changed = changed
        }
    }
    private let stream: FSEventStreamRef
    private let changed: @Sendable (UsageChanges) -> Void
    private var active: [URL: (inode: Int, source: DispatchSourceFileSystemObject)] = [:]

    init?(locations: UsageLocations, changed: @escaping @Sendable (UsageChanges) -> Void) {
        guard !locations.roots.isEmpty else { return nil }
        let handler = Handler(locations, changed)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<Handler>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                if let info { Unmanaged<Handler>.fromOpaque(info).release() }
            }, copyDescription: nil)
        let options =
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
            | kFSEventStreamCreateFlagUseCFTypes
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            let names = Unmanaged<NSArray>.fromOpaque(paths).takeUnretainedValue()
            var edits = UsageChanges()
            for i in 0..<count {
                if let path = names[i] as? String { handler.locations.record(path, flags: flags[i], in: &edits) }
                if edits.full || edits.files.count > 512 { edits = UsageChanges(full: true); break }
            }
            if !edits.isEmpty { handler.changed(edits) }
        }
        let created = withExtendedLifetime(handler) {
            FSEventStreamCreate(
                nil, callback, &context, Array(locations.roots) as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, UInt32(options))
        }
        guard let created else { return nil }
        FSEventStreamSetDispatchQueue(created, DispatchQueue(label: "Neko.usage-changes", qos: .utility))
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return nil
        }
        stream = created
        self.changed = changed
    }

    // FSEvents may only report a write on close. Watch recently active logs
    // for in-place writes as well, without polling or retaining file contents.
    func follow(_ logs: [SourceFile]) {
        let keep = Set(logs.map(\.url))
        for url in active.keys where !keep.contains(url) {
            active.removeValue(forKey: url)?.source.cancel()
        }
        for log in logs where active[log.url]?.inode != log.inode {
            active.removeValue(forKey: log.url)?.source.cancel()
            let fd = open(log.url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .revoke],
                queue: .global(qos: .utility))
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [changed] in
                changed(UsageChanges(files: [log.url: log.agent]))
            }
            active[log.url] = (log.inode, source)
            source.activate()
        }
    }

    deinit {
        for item in active.values { item.source.cancel() }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
