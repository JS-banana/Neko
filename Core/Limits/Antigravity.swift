import Foundation

nonisolated enum Antigravity {
    static func parse(_ document: [String: Any], observed: Date, source: String) throws -> Quota {
        if let status = document["status"] as? String, status != "SUCCESS" { throw QuotaError.cliFailed }
        var quota = Quota(id: "agy", title: "Antigravity CLI", source: source, observed: observed)

        let data = document.object("command").object("data")
        let plan =
            data.string("planName") ?? data.string("plan") ?? document.string("planName") ?? document.string("plan")
        quota.plan = plan.map { String($0.prefix(64)) }

        func number(_ raw: Any?) -> Double? {
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                value.doubleValue.isFinite
            else { return nil }
            return value.doubleValue
        }

        func add(_ item: [String: Any], group: String, id: String) {
            guard item["disabled"] as? Bool != true else { return }
            let period = item["window"] as? String ?? id
            let window: String
            if period.hasSuffix("weekly") {
                window = "每周"
            } else if period.hasSuffix("5h") {
                window = "5 小时"
            } else {
                window = (item["name"] as? String) ?? id
            }
            let name = String((group.isEmpty ? window : group + " · " + window).prefix(80))
            var reset = Timestamp.parse(item["reset_time"] as? String ?? item["resetTime"] as? String)
            if reset == nil, let raw = item["reset_in_seconds"], !(raw is NSNull) {
                guard let seconds = number(raw), seconds >= 0,
                    seconds < 4_102_444_800 - observed.timeIntervalSince1970
                else { return }
                reset = observed.addingTimeInterval(seconds)
            }
            if let fraction = number(item["remaining_fraction"] ?? item["remainingFraction"]),
                (0...1).contains(fraction),
                let reading = Quota.Window(
                    name: name, used: (1 - fraction) * 100, reset: reset, scope: String(id.prefix(96))),
                !quota.windows.contains(where: { $0.id == reading.id })
            {
                quota.windows.append(reading)
            } else if let amount = number(item["remaining_amount"] ?? item["remainingAmount"]),
                amount.isFinite, amount >= 0
            {
                if quota.allowances == nil { quota.allowances = [] }
                quota.allowances?.append(.init(name: name, remaining: amount, reset: reset))
            }
        }

        if let local = document["quota"] as? [String: [String: Any]] {
            for id in local.keys.sorted().prefix(24) {
                let name = id.hasPrefix("gemini-") ? "Gemini" : id.hasPrefix("3p-") ? "Claude / GPT" : ""
                if let item = local[id] { add(item, group: name, id: id) }
            }
        } else {
            if let command = document["command"] as? [String: Any], command["name"] as? String != "usage" {
                throw QuotaError.cliFailed
            }
            let command = document["command"] as? [String: Any]
            let data = command?["data"] as? [String: Any] ?? document
            guard let groups = data["groups"] as? [[String: Any]] else { throw QuotaError.cliFailed }
            for group in groups.prefix(12) {
                let buckets = group["buckets"] as? [[String: Any]] ?? []
                for item in buckets.prefix(10) {
                    let id = item["id"] as? String ?? ""
                    let label = group["name"] as? String ?? ""
                    let name = id.hasPrefix("gemini-") ? "Gemini" : id.hasPrefix("3p-") ? "Claude / GPT" : label
                    add(item, group: name, id: id)
                }
            }
        }
        guard quota.hasData else { throw QuotaError.cliFailed }
        return quota
    }

    static func executable(home: URL) -> URL? {
        [
            home.appending(path: ".local/bin/agy"), URL(filePath: "/opt/homebrew/bin/agy"),
            URL(filePath: "/usr/local/bin/agy"),
        ].first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func supportedVersion(_ text: String) -> Bool {
        for word in text.split(whereSeparator: { !$0.isNumber && $0 != "." }) {
            let fields = word.split(separator: ".").compactMap { Int($0) }
            if fields.count == 3 { return (fields[0], fields[1], fields[2]) >= (1, 5, 22) }
        }
        return false
    }

    // Called exclusively by the dedicated button. The CLI owns authentication.
    // Do not use "-p /usage", local RPC, or direct Google API fallbacks.
    @concurrent static func query() async throws -> Quota {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        guard let binary = executable(home: home) else { throw QuotaError.cliMissing }
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }

        func run(_ args: [String]) throws -> Data {
            let channel = Pipe()
            let process = Process()
            process.executableURL = binary
            process.arguments = args
            process.currentDirectoryURL = folder
            process.environment = [
                "HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "AGY_CLI_DISABLE_AUTO_UPDATE": "true", "BROWSER": "/usr/bin/false",
                "TERM": "dumb", "NO_COLOR": "1",
            ]
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardOutput = channel
            try process.run()
            let timeout = DispatchWorkItem {
                if process.isRunning { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
            defer {
                timeout.cancel()
                try? channel.fileHandleForReading.close()
                if process.isRunning { process.terminate() }
            }
            var data = Data()
            while let chunk = try channel.fileHandleForReading.read(upToCount: 8192), !chunk.isEmpty {
                guard data.count + chunk.count <= 1024 * 1024 else { throw QuotaError.cliFailed }
                data.append(chunk)
            }
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw QuotaError.cliFailed }
            return data
        }

        let version = try run(["--version"])
        guard supportedVersion(String(decoding: version, as: UTF8.self)) else { throw QuotaError.cliMissing }
        let data = try run(["usage", "--json"])
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw QuotaError.cliFailed
        }
        return try parse(json, observed: .now, source: "agy usage")
    }
}
