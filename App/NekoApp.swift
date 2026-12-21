import AppKit
import SwiftUI

@main
enum Launcher {
    static var migrationWarning: String?
    static var preview: Bool {
        #if DEBUG
            ProcessInfo.processInfo.environment["NEKO_PREVIEWS"] != nil
        #else
            false
        #endif
    }
    static var measuring: Bool {
        #if DEBUG
            preview && ProcessInfo.processInfo.environment["NEKO_MEASURE"] != nil
        #else
            false
        #endif
    }
    static var migrates: Bool {
        #if DEBUG
            false
        #else
            Bundle.main.bundleIdentifier == LegacyMigration.releaseID
        #endif
    }
    static var folder: URL { URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier!) }

    static func main() {
        let args = CommandLine.arguments
        if args.dropFirst().first == "--capture-usage" {
            guard args.count >= 3 else { return }
            let passthrough = args.contains("--pass-through")
            var body = Data()
            while let data = try? FileHandle.standardInput.read(upToCount: 16_384), !data.isEmpty {
                if passthrough { try? FileHandle.standardOutput.write(contentsOf: data) }
                if body.count <= 1024 * 1024 { body.append(data) }
            }
            if body.count <= 1024 * 1024 {
                guard let display = try? Connections.saved(in: .standard),
                    !display.excludedIDs.contains(args[2])
                else { return }
                try? SnapshotReader.capture(body, client: args[2], folder: folder)
            }
            return
        }
        if migrates && !UserDefaults.standard.bool(forKey: LegacyMigration.settingsKey) {
            do {
                let old = UserDefaults.standard.persistentDomain(forName: LegacyMigration.legacyID) ?? [:]
                try LegacyMigration.migrateSettings(from: old, into: .standard)
            } catch {
                migrationWarning = "未能迁移旧账户。旧数据已保留，请检查 TokenScope 配置后重新打开 Neko。"
            }
        }
        NekoApp.main()
    }
}

struct NekoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // Layout.minHeight includes the system toolbar, whose height varies by macOS version.
    @State private var windowInsets: CGFloat = 0

    var body: some Scene {
        Window("Neko", id: "main") {
            Dashboard()
                .environment(delegate.model)
                .frame(minWidth: Layout.minWidth, minHeight: max(0, Layout.minHeight - windowInsets))
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
                } action: { insets in
                    windowInsets = insets
                }
                .onAppear { delegate.windowAppeared() }
                .onDisappear { delegate.windowDisappeared() }
        }
        .defaultSize(width: Layout.window.width, height: Layout.window.height)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            CommandGroup(after: .appInfo) {
                if delegate.model.updates.available {
                    UpdateCommands(updates: delegate.model.updates)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("打开 Neko") { delegate.show(.overview) }
                    .keyboardShortcut("0")
                Button("连接服务…") {
                    delegate.show(.limits)
                    delegate.model.connecting = true
                }.keyboardShortcut("n").disabled(delegate.model.accounts.loadFailed)
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { delegate.show(.settings) }.keyboardShortcut(",")
            }
            CommandGroup(after: .toolbar) {
                Button(delegate.model.page == .limits ? "重读本机额度" : "刷新本地用量") { delegate.model.refresh() }
                    .keyboardShortcut("r")
                    .disabled(delegate.model.isScanning)
                Button("菜单栏概览") { delegate.togglePopover() }.keyboardShortcut("m", modifiers: [.command, .shift])
                Divider()
                ForEach(Page.main) { page in
                    Button(page.title) { delegate.show(page) }
                        .keyboardShortcut(page.key)
                }
            }
        }
    }
}

private struct UpdateCommands: View {
    @Bindable var updates: MacUpdates

    var body: some View {
        Button(updates.checkTitle) { updates.check() }.disabled(!updates.canCheck)
        Toggle("自动检查更新", isOn: $updates.automatic)
    }
}

@Observable
final class AppModel {
    let updates = MacUpdates()
    let monitor = SystemMonitor(
        totalMemory: Launcher.preview && !Launcher.measuring
            ? 36 * 1_073_741_824 : ProcessInfo.processInfo.physicalMemory)
    var preferences = Launcher.preview ? MonitorPreferences() : MonitorPreferences.load(.standard) {
        didSet {
            guard !Launcher.preview, preferences != oldValue else { return }
            if let data = try? JSONEncoder().encode(preferences) {
                UserDefaults.standard.set(data, forKey: MonitorPreferences.key)
            }
        }
    }
    var showSystemSettings = false
    var compactedBySystem = false
    var today: Usage {
        snapshot.days.filter { Calendar.current.isDate($0.day, inSameDayAs: now) }.totalUsage
    }
    var menuText: String {
        switch preferences.menuMode {
        case .week:
            guard let weekly = codexWeek else { return "周待更新" }
            return "周 " + Format.percent(weekly.remaining / 100)
        case .off: return ""
        case .tokens, .cost:
            guard snapshot.scannedAt != nil else { return scanError == nil ? "读取中" : "读取失败" }
            let usage = today
            if usage.requests == 0 && (scanError != nil || snapshot.incomplete) { return "待核对" }
            return preferences.menuMode == .tokens ? Format.tokens(usage.tokens.total) : Format.cost(usage)
        case .limits:
            let lowest = connections.compactMap { row -> (Agent?, Double)? in
                guard let quota = row.statusQuota(at: now),
                    let value = quota.activeWindows(at: now).map(\.remaining).min()
                else { return nil }
                return (row.agent, value)
            }.min { $0.1 < $1.1 }
            guard let lowest else { return "待更新" }
            let prefix =
                switch lowest.0 {
                case .claude: "Claude "
                case .codex: "Codex "
                case .agy: "agy "
                default: ""
                }
            return prefix + Format.percent(lowest.1 / 100)
        }
    }
    var interval =
        UserDefaults.standard.object(forKey: "intervalMinutes") == nil
        ? 1 : UserDefaults.standard.integer(forKey: "intervalMinutes")
    {
        didSet {
            UserDefaults.standard.set(interval, forKey: "intervalMinutes")
            schedule()
        }
    }
    var page: Page = .overview {
        didSet { if page != oldValue { updateClock() } }
    }
    var selection = UsageSelection()
    var connecting = false
    var selectedAccount: String?
    var report: Report { selection.report(in: snapshot.days, now: now) }
    var availableClients: [Agent] {
        let present = Set(snapshot.days.map(\.agent))
        return Agent.allCases.filter { present.contains($0) || $0 == selection.client }
    }
    let accounts = Accounts(bundleID: Bundle.main.bundleIdentifier!, defaults: Launcher.preview ? nil : .standard)
    var connections: [Connection] {
        guard !accounts.loadFailed else { return [] }
        return accounts.display.rows(local: snapshot.quotas, active: accounts.latest, saved: accounts.saved, now: now)
    }
    var codexWeek: Quota.Window? {
        connections.first { $0.id == "codex" }?.statusQuota(at: now)?.codexWeek(at: now)
    }

    var snapshot = Snapshot()
    var isScanning = false
    var scanProgress: Double?
    var scanError: String?
    var migrationWarning = Launcher.migrationWarning
    var lastScan: Duration?
    var now = Date()
    @ObservationIgnored var openWindow: OpenWindowAction?
    @ObservationIgnored private let index: UsageIndex
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var usageTimeZone = TimeZone.current
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var displayTimer: Timer?
    var occluded = false
    var showsReadings: Bool { windowVisible && (!occluded || Launcher.preview) }
    var windowVisible = false {
        didSet { if windowVisible != oldValue { updateClock() } }
    }
    var popoverVisible = false {
        didSet { if popoverVisible != oldValue { updateClock() } }
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        index = UsageIndex(home: home, folder: Launcher.folder)
    }

    // Display deadlines only update time. A changed time zone requires local regrouping,
    // including when periodic scanning is off. Never export a mixture of local midnights.
    func updateClock() {
        now = .now
        guard !Launcher.preview else { return }
        let zone = TimeZone.current
        if usageTimeZone != zone {
            selection.changeTimeZone(from: usageTimeZone, to: zone)
            usageTimeZone = zone
            snapshot.days = []
            snapshot.scannedAt = nil
            refresh()
        }
        displayTimer?.invalidate()
        guard let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end else { return }
        var next = connections.compactMap { $0.quota?.nextChange(after: now) }.min() ?? midnight
        next = min(next, midnight)
        if (windowVisible && page == .limits) || popoverVisible {
            next = min(next, Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60 + 1) * 60))
        }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClock() }
        }
        RunLoop.main.add(timer, forMode: .common)
        displayTimer = timer
    }

    func start() {
        updateClock()
        refresh()
        schedule()
        updates.startIfEnabled()
    }

    func importCursor(_ url: URL) async throws -> Int {
        let count = try await index.importCursor(url)
        await refreshTask?.value
        refresh()
        await refreshTask?.value
        return count
    }

    private func schedule() {
        timer?.invalidate()
        guard interval > 0 else { return }
        let timer = Timer(timeInterval: TimeInterval(interval) * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 8
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        guard !Launcher.preview, !isScanning else { return }
        isScanning = true
        scanError = nil
        now = Date()
        let start = ContinuousClock.now
        refreshTask = Task {
            defer {
                isScanning = false
                scanProgress = nil
                refreshTask = nil
            }
            do {
                if Launcher.migrates && !UserDefaults.standard.bool(forKey: LegacyMigration.filesKey) {
                    do {
                        try await index.importLegacyFiles()
                        UserDefaults.standard.set(true, forKey: LegacyMigration.filesKey)
                        migrationWarning = Launcher.migrationWarning
                    } catch {
                        let count = (error as? LegacyMigration.Incomplete)?.count ?? 1
                        migrationWarning = "\(count) 项旧数据未能迁移，原件已保留。请检查文件格式和权限后刷新。"
                    }
                }
                // Reconcile changes made while reading files. Coalesce repeated changes
                // and finish the new pass before enabling export or confirming an import.
                while true {
                    let zone = usageTimeZone
                    let excluded = accounts.excludedIDs
                    let next = try await index.refresh(excludingQuotas: excluded) { [self] done, total, preview in
                        guard zone == usageTimeZone else { return }
                        scanProgress = Double(done) / Double(total)
                        if let preview, snapshot.scannedAt == nil { snapshot = preview }
                    }
                    if usageTimeZone != TimeZone.current { updateClock() }
                    guard zone == usageTimeZone, excluded == accounts.excludedIDs else {
                        scanProgress = nil
                        continue
                    }
                    snapshot = next
                    lastScan = ContinuousClock.now - start
                    updateClock()
                    break
                }
            } catch {
                scanError = "无法更新本地索引，请检查磁盘空间和文件权限后重试。"
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = AppModel()
    private(set) var item: NSStatusItem?
    private var currentLayout = StatusLayout(MonitorPreferences(iconOnly: true))
    private var headline = ""
    private var artwork: StatusArtwork?
    private var blinking: Task<Void, Never>?
    private var blink: CGFloat = 0
    private var systemAsleep = false
    private var screenAsleep = false
    private var asleep: Bool { systemAsleep || screenAsleep }
    private var pendingLayout: Task<Void, Never>?
    let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: StatusLayout.cat + StatusLayout.padding)
        item.button?.image = NSImage(resource: .nekoCat)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.imagePosition = .imageOnly
        item.button?.imageScaling = .scaleNone
        item.button?.toolTip = "Neko"
        item.button?.setAccessibilityLabel("Neko")
        self.item = item
        popover.behavior = .transient
        popover.delegate = self
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
        ] {
            workspace.addObserver(self, selector: #selector(powerChanged), name: name, object: nil)
        }
        let notifications = NotificationCenter.default
        notifications.addObserver(
            self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification,
            object: nil)
        notifications.addObserver(
            self, selector: #selector(requestLayout), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        if let window = item.button?.window {
            for name in [
                NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification, NSWindow.didResizeNotification,
            ] {
                notifications.addObserver(self, selector: #selector(requestLayout), name: name, object: window)
            }
        }
        model.monitor.onSample = { [weak self] in self?.renderStatus() }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            notifications.addObserver(self, selector: #selector(clockChanged(_:)), name: name, object: nil)
        }
        observeDisplay()
        requestLayout()
        #if DEBUG
            if let output = ProcessInfo.processInfo.environment["NEKO_PREVIEWS"] {
                Task { await AppPreviews.render(in: output, delegate: self) }
                return
            }
        #endif
        model.start()
    }

    // Foundation can post the midnight notification from a background queue.
    @objc private nonisolated func clockChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.model.updateClock() }
    }

    func popoverWillShow(_ notification: Notification) { model.popoverVisible = true }
    func popoverWillClose(_ notification: Notification) { model.popoverVisible = false }
    func popoverDidClose(_ notification: Notification) {
        model.popoverVisible = false
        if !popover.isShown { popover.contentViewController = nil }
    }

    func windowAppeared() {
        model.windowVisible = true
        Task { @MainActor in
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return }
            model.occluded = !window.occlusionState.contains(.visible)
            configureSampling()
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func windowDisappeared() {
        model.windowVisible = false
        if !model.preferences.showInDock { NSApp.setActivationPolicy(.accessory) }
    }

    @objc func powerChanged(_ notification: Notification) {
        let wasAsleep = asleep
        switch notification.name {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification: systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: screenAsleep = true
        case NSWorkspace.screensDidWakeNotification: screenAsleep = false
        default: return
        }
        guard wasAsleep != asleep else { return }
        if asleep {
            blinking?.cancel()
            blink = 0
            model.monitor.configure(nil)
            if popover.isShown { popover.close() }
            renderStatus()
        } else {
            model.updateClock()
            layoutStatus()
        }
    }

    @objc private func visibilityChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.identifier?.rawValue == "main" else { return }
        model.occluded = !window.occlusionState.contains(.visible)
        configureSampling()
    }

    private func observeDisplay() {
        let state = withObservationTracking {
            (
                model.menuText, model.preferences, model.windowVisible, model.page, model.popoverVisible,
                model.showSystemSettings, model.selectedAccount
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDisplay() }
        }
        headline = state.0
        let policy: NSApplication.ActivationPolicy = state.1.showInDock || state.2 ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        layoutStatus()
    }

    @objc private func requestLayout() {
        pendingLayout?.cancel()
        pendingLayout = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            if !Task.isCancelled { self?.layoutStatus() }
        }
    }

    private func layoutStatus() {
        guard let item else { return }
        var available = CGFloat.infinity
        if let window = item.button?.window, let screen = window.screen ?? NSScreen.main {
            let frame = window.frame
            let limit = screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX
            if frame.width > 0 && frame.maxX > screen.frame.minX {
                available = frame.maxX - limit - 6
                if frame.maxX > screen.frame.maxX + 1 { available = StatusLayout.cat + StatusLayout.padding }
            }
        }
        // Keep the full reference layout in replays and performance comparisons,
        // even if other apps occupy most of the menu bar on this Mac.
        let proposed = StatusLayout(model.preferences, available: Launcher.preview ? .infinity : available)
        let reduced = proposed != StatusLayout(model.preferences)
        if model.compactedBySystem != reduced { model.compactedBySystem = reduced }
        if proposed != currentLayout {
            currentLayout = proposed
            item.length = proposed.width + StatusLayout.padding
        }
        configureSampling()
        renderStatus()
    }

    private func configureSampling() {
        guard !Launcher.preview || Launcher.measuring else { return }
        let visible = model.showsReadings
        let preview =
            visible
            && (model.page == .settings || model.showSystemSettings
                || (model.page == .limits && model.selectedAccount == "codex"))
        model.monitor.configure(
            model.preferences.demand(
                detail: visible && model.page == .system,
                popover: model.popoverVisible, visibleBar: preview ? model.preferences.bar : currentLayout.metrics,
                asleep: asleep))
    }

    private func renderStatus() {
        guard let button = item?.button else { return }
        let next = StatusArtwork(
            layout: currentLayout, headline: headline, sample: model.monitor.statusSample, blink: blink)
        guard artwork != next else { return }
        artwork = next
        let image = next.image(reusing: button.image)
        if button.image !== image { button.image = image } else { button.needsDisplay = true }
        if blink == 0 { button.setAccessibilityLabel(next.description) }
    }

    private func blinkOnce() {
        blinking?.cancel()
        blink = 0
        guard !asleep, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !Layout.previewReducedMotion else {
            renderStatus()
            return
        }
        blinking = Task { [weak self] in
            let start = ContinuousClock.now
            for (i, value) in [0.16, 0.44, 0.78, 1.0, 1, 0.85, 0.56, 0.30, 0.12, 0.04, 0].enumerated() {
                try? await Task.sleep(until: start + Layout.blink * i / 10, clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.blink = value
                self?.renderStatus()
            }
        }
    }

    @objc func togglePopover() {
        guard let button = item?.button else { return }
        blinkOnce()
        popover.animates =
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !Layout.previewReducedMotion
            && button.window?.occlusionState.contains(.visible) == true
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        model.updateClock()
        if !Launcher.preview && model.interval > 0
            && model.now.timeIntervalSince(model.snapshot.scannedAt ?? .distantPast) > 30
        {
            model.refresh()
        }
        let height = button.window?.screen?.visibleFrame.height ?? 760
        let content = MenuPanel(maxHeight: min(850, height - 36)) { [weak self] page in
            self?.show(page)
        }
        let host = NSHostingController(rootView: content.environment(model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
    }

    func show(_ page: Page) {
        if popover.isShown { popover.performClose(nil) }
        model.page = page
        NSApp.setActivationPolicy(.regular)
        model.openWindow?(id: "main")
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { show(model.page) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        blinking?.cancel()
        pendingLayout?.cancel()
        model.monitor.configure(nil)
        model.updates.stop()
    }
}
