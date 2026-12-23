import Darwin
import Foundation

nonisolated struct SourceFile: Sendable {
    let url: URL
    let agent: Agent
    let key: String
    let size: Int
    let inode: Int
    let modified: Double
    var appendable: Bool { url.pathExtension == "jsonl" }

    init?(_ url: URL, agent: Agent) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        self.url = url
        self.agent = agent
        self.key = fingerprint(url.path)
        self.size = Int(info.st_size)
        self.inode = Int(truncatingIfNeeded: info.st_ino)
        var latest = info.st_mtimespec
        if ["db", "sqlite"].contains(url.pathExtension) {
            var wal = stat()
            if lstat(url.path + "-wal", &wal) == 0, wal.st_size > 0 {
                let change = wal.st_mtimespec
                if (change.tv_sec, change.tv_nsec) > (latest.tv_sec, latest.tv_nsec) { latest = change }
            }
        }
        self.modified = Double(latest.tv_sec) + Double(latest.tv_nsec) / 1e9
    }

    static let logDirectories = [
        (Agent.claude, ".claude/projects"), (.codex, ".codex/sessions"), (.codex, ".codex/archived_sessions"),
        (.pi, ".pi/agent/sessions"), (.dsh, ".dsh/sessions"), (.kimi, ".kimi-code/sessions"),
        (.kimi, ".kimi/sessions"),
        (.workbuddy, ".workbuddy/projects"), (.workbuddy, ".workbuddy-ai/projects"),
        (.gemini, ".gemini/tmp"),
    ]

    static func accepts(_ url: URL, for agent: Agent) -> Bool {
        let name = url.lastPathComponent
        switch agent {
        case .gemini:
            guard url.deletingLastPathComponent().lastPathComponent == "chats",
                url.pathExtension == "json" || url.pathExtension == "jsonl"
            else { return false }
            return name.hasPrefix("session-") || UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
        case .dsh:
            let base = name.hasSuffix(".zstd") ? String(name.dropLast(5)) : name
            if base == "session.jsonl" { return true }
            let parts = base.split(separator: ".", omittingEmptySubsequences: false)
            return parts.count == 3 && parts[0] == "session" && parts[2] == "jsonl"
                && parts[1].first == "v" && parts[1].count > 1 && parts[1].dropFirst().allSatisfy(\.isNumber)
        case .kimi: return name == "wire.jsonl"
        case .codex: return name.hasSuffix(".jsonl") || name.hasSuffix(".jsonl.zst")
        default: return name.hasSuffix(".jsonl")
        }
    }

    static func isCursorCache(_ name: String) -> Bool {
        name.hasPrefix("usage.") && (name.hasSuffix(".csv") || name.hasSuffix(".json"))
    }

    var cursorCSV: SourceFile? {
        guard agent == .cursor, url.pathExtension == "json" else { return nil }
        return SourceFile(url.deletingPathExtension().appendingPathExtension("csv"), agent: .cursor)
    }

    var stamp: String { "\(inode):\(size):\(modified)" }

    static func discover(home: URL, imports: URL? = nil, only: Set<Agent>? = nil) -> (
        files: [SourceFile], status: [Agent: SourceStatus]
    ) {
        func wanted(_ agent: Agent) -> Bool { only?.contains(agent) ?? true }
        var files: [SourceFile] = []
        var status = Dictionary(uniqueKeysWithValues: Agent.allCases.map { ($0, SourceStatus()) })
        let fm = FileManager.default
        func collect(_ agent: Agent, _ dir: URL, recursive: Bool = false, where accept: (URL) -> Bool) {
            guard wanted(agent) else { return }
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isFolder) else { return }
            if !isFolder.boolValue {
                if accept(dir), let file = SourceFile(dir, agent: agent) {
                    files.append(file)
                } else {
                    status[agent]?.accessible = false
                }
                return
            }
            var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            if !recursive { options.insert(.skipsSubdirectoryDescendants) }
            guard
                let walk = fm.enumerator(
                    at: dir, includingPropertiesForKeys: [], options: options,
                    errorHandler: { _, _ in
                        status[agent]?.accessible = false; return true
                    })
            else {
                status[agent]?.accessible = false
                return
            }
            for case let url as URL in walk where accept(url) {
                if let file = SourceFile(url, agent: agent) { files.append(file) }
            }
        }
        for (agent, folder) in logDirectories where wanted(agent) {
            let root = home.appending(path: folder)
            guard agent == .gemini else {
                collect(agent, root, recursive: true) { accepts($0, for: agent) }
                continue
            }
            // Only the per-project chats directories contain Gemini CLI sessions.
            guard fm.fileExists(atPath: root.path) else { continue }
            do {
                for project in try fm.contentsOfDirectory(
                    at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: .skipsHiddenFiles)
                {
                    let attributes = try project.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { continue }
                    let chats = project.appending(path: "chats")
                    guard fm.fileExists(atPath: chats.path),
                        try chats.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
                    else { continue }
                    collect(agent, chats) { accepts($0, for: agent) }
                }
            } catch { status[agent]?.accessible = false }
        }

        let zcode = home.appending(path: ".zcode/cli/db/db.sqlite")
        if fm.fileExists(atPath: zcode.path) {
            collect(.zcode, zcode) { $0.pathExtension == "sqlite" }
        } else {
            collect(.zcode, home.appending(path: ".zcode/projects"), recursive: true) { $0.pathExtension == "jsonl" }
        }
        let opencode = home.appending(path: ".local/share/opencode")
        collect(.opencode, opencode) { url in
            let name = url.lastPathComponent
            return name == "opencode.db" || (name.hasPrefix("opencode-") && name.hasSuffix(".db"))
        }
        // Migrated installations keep thousands of old JSON files. Read the
        // database IDs first so that only genuine orphans require a file scan.
        let legacy = opencode.appending(path: "storage/message")
        if wanted(.opencode), fm.fileExists(atPath: legacy.path) {
            var migrated = Set<String>()
            do {
                for file in files where file.agent == .opencode {
                    let db = try SQLite(file.url, readOnly: true)
                    for table in ["message", "session_message"] where try db.hasTable(table) {
                        let ids = try db.prepare("SELECT id FROM \(table)")
                        while try ids.step() { migrated.insert(ids.text(0)) }
                    }
                }
                collect(.opencode, legacy, recursive: true) {
                    $0.pathExtension == "json" && !migrated.contains($0.deletingPathExtension().lastPathComponent)
                }
            } catch { status[.opencode]?.accessible = false }
        }
        let hermes = home.appending(path: ".hermes")
        collect(.hermes, hermes.appending(path: "state.db")) { $0.lastPathComponent == "state.db" }
        let profiles = hermes.appending(path: "profiles")
        if wanted(.hermes), fm.fileExists(atPath: profiles.path) {
            do {
                for profile in try fm.contentsOfDirectory(
                    at: profiles, includingPropertiesForKeys: [.isSymbolicLinkKey], options: .skipsHiddenFiles)
                {
                    guard try profile.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                        continue
                    }
                    collect(.hermes, profile.appending(path: "state.db")) { $0.lastPathComponent == "state.db" }
                }
            } catch { status[.hermes]?.accessible = false }
        }
        let cursor = home.appending(path: ".config/tokens/cursor-cache")
        let start = files.count
        collect(.cursor, cursor) { isCursorCache($0.lastPathComponent) }
        let json = Set(
            files[start...].compactMap { $0.url.pathExtension == "json" ? $0.url.deletingPathExtension() : nil })
        if !json.isEmpty {
            files[start...].removeAll { $0.url.pathExtension == "csv" && json.contains($0.url.deletingPathExtension()) }
        }
        if let imports { collect(.cursor, imports) { $0.pathExtension == "scopeusage" } }
        let agy = home.appending(path: ".gemini/antigravity-cli")
        var databases: Set<String> = []
        for folder in ["conversations", "brain"] where wanted(.agy) {
            let dir = agy.appending(path: folder)
            guard fm.fileExists(atPath: dir.path) else { continue }
            do {
                for url in try fm.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: [], options: .skipsHiddenFiles)
                {
                    if folder == "conversations" {
                        guard url.pathExtension == "db", let db = SourceFile(url, agent: .agy), db.size > 0 else {
                            continue
                        }
                        databases.insert(url.deletingPathExtension().lastPathComponent)
                        files.append(db)
                    } else if !databases.contains(url.lastPathComponent),
                        let log = SourceFile(
                            url.appending(path: ".system_generated/logs/transcript.jsonl"), agent: .agy)
                    {
                        files.append(log)
                    }
                }
            } catch {
                status[.agy]?.accessible = false
            }
        }
        for file in files { status[file.agent]?.files += 1 }
        return (files.sorted { $0.modified > $1.modified }, status)
    }
}
