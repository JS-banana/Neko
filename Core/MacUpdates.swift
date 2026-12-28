import Foundation
import Observation

// Adapted from Let's Do (MIT). The host never links Sparkle or accepts a
// command containing a path, a URL or executable code from the helper.
@MainActor @Observable
final class MacUpdates {
    private static let checksKey = "SUEnableAutomaticChecks"
    private static let installKey = "SUAutomaticallyUpdate"
    private static let checkedKey = "updates.lastSuccessfulCheck"
    private let defaults: UserDefaults
    private let executable: URL
    let available: Bool

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    private(set) var updateAvailable = false
    private(set) var canCheck = true
    private(set) var lastCheck: Date?
    private(set) var error: String?
    var automatic: Bool {
        didSet {
            guard automatic != oldValue else { return }
            defaults.set(automatic, forKey: Self.checksKey)
            if automatic || process?.isRunning == true { send(automatic ? "Y" : "N") }
        }
    }
    // Sparkle can also change this preference from its own update alert.
    // Apply the acknowledgement without echoing it back to the child.
    private var installationEnabled: Bool
    var install: Bool {
        get { installationEnabled }
        set {
            guard installationEnabled != newValue else { return }
            installationEnabled = newValue
            defaults.set(newValue, forKey: Self.installKey)
            if automatic { send(newValue ? "I" : "M") }
        }
    }

    init(
        defaults: UserDefaults = .standard,
        executable: URL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Update.app/Contents/MacOS/Update")
    ) {
        self.defaults = defaults
        self.executable = executable
        available = FileManager.default.isExecutableFile(atPath: executable.path)
        automatic = defaults.object(forKey: Self.checksKey) == nil || defaults.bool(forKey: Self.checksKey)
        installationEnabled =
            defaults.object(forKey: Self.installKey) == nil
            ? Bundle.main.object(forInfoDictionaryKey: Self.installKey) as? Bool ?? false
            : defaults.bool(forKey: Self.installKey)
        lastCheck = defaults.object(forKey: Self.checkedKey) as? Date
    }

    var checkTitle: String {
        if !canCheck { return L10n.text("正在检查…") }
        return updateAvailable ? L10n.text("查看新版本…") : L10n.text("检查更新…")
    }

    func startIfEnabled() {
        guard available, automatic, process?.isRunning != true else { return }
        do { try launch() } catch { unavailable() }
    }

    func check() {
        guard available, canCheck else { return }
        error = nil
        send("C")
    }

    func stop() {
        try? input?.close()
        input = nil
    }

    private func unavailable() {
        canCheck = true
        updateAvailable = false
        error = L10n.text("无法启动更新助手。请重新打开应用或检查安装包是否完整。")
    }

    private func send(_ command: String) {
        guard available else { return }
        do {
            if process?.isRunning != true { try launch() }
            try input?.write(contentsOf: Data(command.utf8))
        } catch {
            stop()
            unavailable()
        }
    }

    private func launch() throws {
        let child = Process()
        let languageArgs = ["-AppleLanguages", "(\(L10n.language))"]
        child.executableURL = executable
        child.arguments = languageArgs
        #if arch(x86_64)
            // A translated host can pass Rosetta's architecture preference to the
            // constrained updater. Start the helper's signed native slice instead.
            var translated: Int32 = 0
            var size = MemoryLayout.size(ofValue: translated)
            if sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0, translated == 1 {
                child.executableURL = URL(filePath: "/usr/bin/arch")
                child.arguments = ["-arm64", executable.path] + languageArgs
            }
        #endif
        let commands = Pipe(), events = Pipe()
        guard fcntl(commands.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        child.standardInput = commands
        child.standardOutput = events
        child.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.input = nil
                self.process = nil
                self.canCheck = true
                self.updateAvailable = false
                if finished.terminationStatus != 0 { self.unavailable() }
            }
        }
        try child.run()
        process = child
        input = commands.fileHandleForWriting
        Task { [weak self] in
            do {
                for try await byte in events.fileHandleForReading.bytes {
                    guard let self, self.process === child else { return }
                    self.receive(byte)
                }
            } catch {
                guard let self, self.process === child else { return }
                self.stop()
                self.unavailable()
            }
        }
    }

    func receive(_ event: UInt8) {
        switch event {
        case UInt8(ascii: "B"): canCheck = false
        case UInt8(ascii: "R"): canCheck = true
        case UInt8(ascii: "A"): updateAvailable = true
        case UInt8(ascii: "D"): updateAvailable = false
        case UInt8(ascii: "I"): installationEnabled = true
        case UInt8(ascii: "M"): installationEnabled = false
        case UInt8(ascii: "L"):
            lastCheck = Date.now
            defaults.set(lastCheck, forKey: Self.checkedKey)
            error = nil
        case UInt8(ascii: "F"):
            error = L10n.text("暂时无法获取或验证更新。请检查网络，或稍后再试。")
        case UInt8(ascii: "X"):
            error = L10n.text("更新未能下载或安装。请检查网络、磁盘空间和应用所在目录的写入权限。")
        default: break
        }
    }
}
