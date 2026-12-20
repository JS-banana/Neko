import Foundation

// The status-line command, previews and update rehearsals never enter this path.
// Preferences must be available before AppModel initializes. File I/O runs with the index.
nonisolated enum LegacyMigration {
    static let legacyID = "app.tokenscope.mac"
    static let releaseID = "io.github.js-banana.neko"
    static let settingsKey = "migration.settings.v1"
    static let filesKey = "migration.files.v1"

    static func migrateSettings(from old: [String: Any], into defaults: UserDefaults) throws {
        guard !defaults.bool(forKey: settingsKey) else { return }
        for key in ["menuMode", "intervalMinutes", "SUEnableAutomaticChecks", "SUAutomaticallyUpdate"]
        where defaults.object(forKey: key) == nil {
            if let value = old[key] { defaults.set(value, forKey: key) }
        }
        if let data = old["accounts.v1"] {
            guard let data = data as? Data else { throw CocoaError(.fileReadCorruptFile) }
            var current = try APIAccount.saved(in: defaults)
            let previous = try JSONDecoder().decode([APIAccount].self, from: data)
            var ids = Set(current.map(\.id))
            for var account in previous where ids.insert(account.id).inserted {
                guard UUID(uuidString: account.id) != nil, account.url != nil else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                account.needsLegacyKey = true
                current.append(account)
            }
            defaults.set(try JSONEncoder().encode(current), forKey: "accounts.v1")
        }
        defaults.set(true, forKey: settingsKey)
    }

    struct Incomplete: Error {
        let count: Int
    }

    static func copyFiles(from old: URL, to folder: URL) throws {
        let fm = FileManager.default
        func directoryExists(_ url: URL) throws -> Bool {
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                return true
            } catch CocoaError.fileReadNoSuchFile {
                return false
            }
        }
        guard try directoryExists(old) else { return }
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        if try !directoryExists(folder) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: permissions)
        }

        var failures = 0
        let cursor = old.appending(path: "Cursor")
        do {
            if try directoryExists(cursor) {
                let imports = folder.appending(path: "Cursor")
                _ = try directoryExists(imports)
                for file in try fm.contentsOfDirectory(at: cursor, includingPropertiesForKeys: nil)
                where file.pathExtension == "scopeusage" {
                    // Re-encode the validated projection with the same content-derived filename as a manual import.
                    do { _ = try CursorUsage.store(file, in: imports, migrating: true) } catch { failures += 1 }
                }
            }
        } catch { failures += 1 }
        for id in ["claude", "agy"] {
            do {
                let name = id + "-limits.json"
                let source = old.appending(path: name)
                let destination = folder.appending(path: name)
                guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: destination.path) else { continue }
                guard let file = SourceFile(source, agent: id == "agy" ? .agy : .claude), file.size <= 128 * 1024 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let quota = try JSONDecoder().decode(Quota.self, from: Data(contentsOf: source))
                guard quota.id == id, quota.hasData else { throw CocoaError(.fileReadCorruptFile) }
                // A callback may write a newer file concurrently. Publish only if the name is still free.
                let staged = folder.appending(path: "." + UUID().uuidString)
                defer { try? fm.removeItem(at: staged) }
                try JSONEncoder().encode(quota).write(to: staged, options: .withoutOverwriting)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
                do {
                    try fm.linkItem(at: staged, to: destination)
                } catch CocoaError.fileWriteFileExists {
                    continue
                }
            } catch { failures += 1 }
        }
        if failures > 0 { throw Incomplete(count: failures) }
    }
}
