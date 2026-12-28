import AppKit
import Network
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
                migrationWarning = L10n.text("未能迁移旧账户。旧数据已保留，请检查 TokenScope 配置后重新打开 Neko。")
            }
        }
        NekoApp.main()
    }
}

struct NekoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    // Layout.minHeight includes the system toolbar, whose height varies by macOS version.
    @State private var windowInsets: CGFloat = 0

    var body: some Scene {
        let _ = (delegate.model.openWindow = openWindow)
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
                Button("打开 Neko") { delegate.show(delegate.model.page) }
                    .keyboardShortcut("0")
                Button("连接服务…") {
                    delegate.show(.limits)
                    delegate.model.connecting = true
                }.keyboardShortcut("n").disabled(delegate.model.accounts.loadFailed)
            }
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { delegate.show(.settings) }.keyboardShortcut(",")
            }
            CommandGroup(after: .pasteboard) {
                if let session = delegate.model.shareStudioRequest {
                    Button("复制文字摘要") { session.copyText() }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                }
            }
            CommandGroup(after: .toolbar) {
                Button("分享小票…") {
                    delegate.show(.overview)
                    delegate.model.openShare()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!delegate.model.canShare)
                Button("导出 CSV…") {
                    delegate.show(.overview)
                    delegate.model.csvExportRequested = true
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!delegate.model.canExportCSV)
                Divider()
                Button(delegate.model.refreshTitle) {
                    delegate.model.refreshPage()
                }
                .keyboardShortcut("r")
                .disabled(delegate.model.isRefreshing || delegate.model.sharing)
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
            if preferences.menuMode != oldValue.menuMode
                || preferences.menuAccountID != oldValue.menuAccountID
                || preferences.iconOnly != oldValue.iconOnly
            {
                updateClock()
            }
            if let data = try? JSONEncoder().encode(preferences) {
                UserDefaults.standard.set(data, forKey: MonitorPreferences.key)
            }
        }
    }
    var showSystemSettings = false
    var showUsageSources = false
    var compactedBySystem = false
    let sharePreferences = SharePreferences()
    var sharePrintRequest: ShareSession?
    var shareStudioRequest: ShareSession?
    var shareSuccessToken = 0
    var csvExportRequested = false
    var sharing: Bool { sharePrintRequest != nil || shareStudioRequest != nil }
    var canUseReport: Bool { snapshot.scannedAt != nil && !isScanning && scanError == nil }
    var canShare: Bool {
        canUseReport && !sharing && !showSystemSettings && !showUsageSources && !connecting && !csvExportRequested
    }
    var canExportCSV: Bool { canShare && !report.rows.isEmpty }

    func openShare(todayFromMenu: Bool = false) {
        guard canShare else { return }
        page = .overview
        let source = ShareSource(snapshot: snapshot, selection: todayFromMenu ? UsageSelection() : selection, now: .now)
        let session = ShareSession(source: source, preferences: sharePreferences) { [weak self] in
            self?.shareSuccessToken += 1
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Layout.previewReducedMotion
        if reduced || sharePreferences.skipPrintAnimation {
            shareStudioRequest = session
        } else {
            sharePrintRequest = session
        }
    }

    func presentReceipt(_ session: ShareSession) {
        guard page == .overview, sharePrintRequest === session else { return }
        sharePrintRequest = nil
        shareStudioRequest = session
    }

    var todayRows: [DailyUsage] {
        let calendar = Calendar.current
        return snapshot.days.filter { calendar.isDate($0.day, inSameDayAs: now) }
    }
    var todayReady: Bool {
        snapshot.scannedAt != nil && scanError == nil && !snapshot.incomplete
    }
    var effectiveMenuAccountID: String? {
        preferences.iconOnly ? nil : preferences.activeMenuAccountID
    }
    var menuHeadline: StatusHeadline {
        switch preferences.menuMode {
        case .account:
            guard let id = preferences.menuAccountID,
                let row = connections.first(where: { $0.id == id })
            else { return .none }
            return row.menuHeadline(at: now, showIcon: preferences.showMenuIcon)
        case .off: return .none
        case .tokens, .cost:
            guard snapshot.scannedAt != nil else { return .none }
            let usage = todayRows.totalUsage
            guard usage.requests > 0 || todayReady else { return .none }
            let value = preferences.menuMode == .tokens ? Format.tokens(usage.tokens.total) : Format.cost(usage)
            let text = Format.menuToday(value)
            let measured = ceil(text.size(withAttributes: [.font: StatusArtwork.primaryFont]).width)
            return .text(text, width: max(preferences.menuMode.fallbackWidth, measured))
        }
    }
    var menuAlertActive: Bool {
        if let id = effectiveMenuAccountID,
            let row = connections.first(where: { $0.id == id }),
            row.statusQuota(at: now) != nil,
            row.menuWindows(at: now).contains(where: { $0.remaining < 15 })
        {
            return true
        }
        if preferences.enabled, let pressure = monitor.statusSample?.pressure, pressure != .normal {
            return true
        }
        return scanError != nil
    }
    var waitingForMenuData: Bool {
        if isScanning && snapshot.scannedAt == nil { return true }
        guard !preferences.iconOnly else { return false }
        switch preferences.menuMode {
        case .account:
            guard let id = preferences.menuAccountID else { return false }
            return accounts.loading.contains(id) && menuHeadline.isEmpty
        case .tokens, .cost:
            return isScanning && menuHeadline.isEmpty
        case .off:
            return false
        }
    }
    var interval = (UserDefaults.standard.object(forKey: "intervalMinutes") as? Int) ?? -1 {
        didSet {
            guard !Launcher.preview else { return }
            UserDefaults.standard.set(interval, forKey: "intervalMinutes")
            if interval != -1 || suspended { schedule() }
            if interval != 0 { refresh() }
        }
    }
    var watchingFailed = false
    static let defaultQuotaInterval = 3
    var quotaInterval =
        (UserDefaults.standard.object(forKey: "quotaIntervalMinutes") as? Int) ?? AppModel.defaultQuotaInterval
    {
        didSet {
            guard !Launcher.preview else { return }
            UserDefaults.standard.set(quotaInterval, forKey: "quotaIntervalMinutes")
            scheduleQuotas()
        }
    }
    var language = Launcher.preview ? AppLanguage.system : AppLanguage.current() {
        didSet {
            guard !Launcher.preview, language != oldValue else { return }
            language.apply()
        }
    }
    var quotaFrequency: String {
        quotaInterval == 0
            ? L10n.text("仅手动查询")
            : L10n.text("常驻额度每 \(quotaInterval) 分钟，其他额度按需查询")
    }

    var page: Page = .overview {
        didSet { if page != oldValue { limitsVisibilityChanged() } }
    }
    var selection = UsageSelection()
    var menuMetric = Metric.tokens
    var connecting = false
    var selectedAccount: String?
    var report: Report {
        selection.report(in: snapshot.days, now: now, rateCardRevision: snapshot.rateCardRevision)
    }
    var availableClients: [Agent] {
        let present = Set(snapshot.days.map(\.agent))
        return Agent.allCases.filter { present.contains($0) || $0 == selection.client }
    }
    let accounts = Accounts(bundleID: Bundle.main.bundleIdentifier!, defaults: Launcher.preview ? nil : .standard)
    var connections: [Connection] {
        guard !accounts.loadFailed else { return [] }
        return accounts.display.rows(local: snapshot.quotas, active: accounts.latest, saved: accounts.saved, now: now)
    }

    var snapshot = Snapshot()
    var pricingCatalog: PricingCatalog?
    var isSyncingPricing = false
    private var isRepricing = false
    var pricingSyncError: String?
    var isScanning = false
    var scanProgress: Double?
    var scanError: String?
    var manualRefreshToken = 0
    var migrationWarning = Launcher.migrationWarning
    var lastScan: Duration?
    var now = Date()
    @ObservationIgnored var openWindow: OpenWindowAction?
    @ObservationIgnored private let index: UsageIndex
    @ObservationIgnored private var refreshTask: Task<Bool, Never>?
    @ObservationIgnored private var pricingSyncTask: Task<Void, Never>?
    @ObservationIgnored private var pendingPricing: (PricingCatalog, Snapshot?)?
    @ObservationIgnored private var pendingCacheRestore: UsageIndex.CacheRestore?
    private var manualRefreshTask: Task<Void, Never>?
    var isRefreshing: Bool { isScanning || isRepricing || manualRefreshTask != nil }
    @ObservationIgnored private var usageTimeZone = TimeZone.current
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watcher: UsageWatcher?
    @ObservationIgnored private var pendingChanges = UsageChanges()
    @ObservationIgnored private var batch: Task<Void, Never>?
    @ObservationIgnored private var displayTimer: Timer?
    @ObservationIgnored private var quotaTimer: Timer?
    @ObservationIgnored private var quotaPath: NWPathMonitor?
    @ObservationIgnored private var online = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var panelOpened: Date?
    @ObservationIgnored private var limitsOpened: Date?
    private var suspended: Bool { accounts.suspended }
    var occluded = false {
        didSet { if occluded != oldValue { updateClock() } }
    }
    var showsReadings: Bool { windowVisible && (!occluded || Launcher.preview) }
    var windowVisible = false {
        didSet { if windowVisible != oldValue { limitsVisibilityChanged() } }
    }
    var popoverVisible = false {
        didSet {
            if popoverVisible != oldValue {
                panelOpened = popoverVisible && !suspended ? .now : nil
                updateClock()
            }
        }
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        index = UsageIndex(home: home, folder: Launcher.folder)
        if !Launcher.preview, let cached = PricingCatalog.load(from: index.pricingCacheURL) {
            pricingCatalog = cached
            RateCard.activeCatalog = cached
        }
    }

    private func limitsVisibilityChanged() {
        // Uncovering a window after unlock isn't an explicit visit.
        limitsOpened = windowVisible && page == .limits && !suspended ? .now : nil
        updateClock()
    }

    // Display deadlines only update time. A changed time zone requires local regrouping,
    // including when periodic scanning is off. Never export a mixture of local midnights.
    func updateClock() {
        now = .now
        guard !Launcher.preview, !suspended else { return }
        let zone = TimeZone.current
        if usageTimeZone != zone {
            selection.changeTimeZone(from: usageTimeZone, to: zone)
            usageTimeZone = zone
            snapshot.days = []
            snapshot.scannedAt = nil
            refresh()
        }
        scheduleQuotas()
        displayTimer?.invalidate()
        guard let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end else { return }
        let visible = (showsReadings && page == .limits) || popoverVisible
        let menuAccountID = effectiveMenuAccountID
        var next = midnight
        for row in connections where visible || row.feedsMenu(accountID: menuAccountID) {
            if let change = row.quota?.nextChange(after: now) { next = min(next, change) }
        }
        if visible { next = min(next, Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60 + 1) * 60)) }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClock() }
        }
        RunLoop.main.add(timer, forMode: .common)
        displayTimer = timer
    }

    func start() {
        started = true
        if interval > 0 { schedule() }
        refresh()
        syncPricingCatalog(force: false)
        updateClock()
        updates.startIfEnabled()
    }

    private func activatePricing(_ catalog: PricingCatalog, snapshot repriced: Snapshot?) {
        RateCard.activeCatalog = catalog
        pricingCatalog = catalog
        if let repriced { snapshot = repriced }
        pricingSyncError = nil
    }

    func syncPricingCatalog(force: Bool = false) {
        guard !Launcher.preview, !suspended, pricingSyncTask == nil else { return }
        if let recovery = pendingCacheRestore {
            do {
                try recovery.restore()
                pendingCacheRestore = nil
                pricingSyncError = nil
            } catch {
                return
            }
        }
        if !force, let cached = pricingCatalog,
            Date.now.timeIntervalSince(cached.fetchedAt) < PricingCatalog.refreshInterval
        {
            return
        }
        isSyncingPricing = true
        pricingSyncTask = Task {
            var retry = false
            defer {
                isSyncingPricing = false
                pricingSyncTask = nil
                isRepricing = false
                flushPendingChanges()
                // A fast unlock may have happened before the cancelled request unwound.
                if retry { syncPricingCatalog(force: force) }
            }
            do {
                let fetched = try await PricingCatalog.fetch(replacing: pricingCatalog)
                try Task.checkCancellation()
                guard !suspended else { return }
                // Do not switch the catalog while parsers are quoting incoming events.
                // New log notifications wait until the SQLite rollup has finished.
                var repriced: Snapshot?
                if pricingCatalog?.revision != fetched.revision {
                    while let scan = refreshTask {
                        _ = await scan.value
                        try Task.checkCancellation()
                    }
                    isRepricing = true
                    let zone = usageTimeZone
                    repriced = try await index.reprice(snapshot, using: fetched)
                    // A time zone change already queued a full regrouping.
                    if zone != usageTimeZone { repriced = nil }
                    // A lock can arrive after both writes committed, before we
                    // get the main actor back. Publish on resume even in manual mode.
                    if suspended {
                        pendingPricing = (fetched, repriced)
                        return
                    }
                } else {
                    try fetched.save(to: index.pricingCacheURL)
                }
                activatePricing(fetched, snapshot: repriced)
            } catch let reason as PricingCatalog.Rejection {
                if !Task.isCancelled && !suspended {
                    pricingSyncError = L10n.text("\(reason.message)，继续使用上次的价格。")
                }
                retry = Task.isCancelled && !suspended
            } catch let recovery as UsageIndex.CacheRestore {
                pendingCacheRestore = recovery
                pricingSyncError = L10n.text("价目缓存恢复失败，请检查磁盘空间和文件权限后重试。")
                retry = Task.isCancelled && !suspended
            } catch {
                if Task.isCancelled {
                    retry = !suspended
                } else if !suspended {
                    pricingSyncError = L10n.text("价目表更新失败，继续使用上次的价格。")
                }
            }
        }
    }

    var refreshTitle: String {
        if popoverVisible { return L10n.text("刷新本机用量和弹层额度") }
        return page == .limits ? L10n.text("刷新额度") : L10n.text("刷新本机用量")
    }

    func refreshPage() {
        guard !Launcher.preview, !suspended, !isRefreshing else { return }
        let rows =
            popoverVisible || page == .limits
            ? connections.filter { $0.canRefresh && (!popoverVisible || $0.wantsPopoverQuota) } : []
        if !popoverVisible && page == .overview {
            let stale = pricingCatalog.map { Date.now.timeIntervalSince($0.fetchedAt) > 300 } ?? true
            syncPricingCatalog(force: stale)
        }
        refresh()
        guard let scan = refreshTask else { return }
        manualRefreshTask = Task {
            defer { manualRefreshTask = nil }
            let accepted = await accounts.refresh(rows)
            if !rows.isEmpty { updateClock() }
            let scanned = await scan.value
            if accepted && scanned && !Task.isCancelled && !suspended {
                manualRefreshToken += 1
            }
        }
    }

    func authorizeAndQuery(_ id: String) {
        guard !accounts.loadFailed, let row = connections.first(where: { $0.id == id }),
            row.canQuery, !row.paused
        else { return }
        accounts.display[id].queryApproved = true
        if row.local != nil { accounts.display.connect(id) }
        queryNow(id)
    }

    func queryNow(_ id: String) {
        Task {
            guard let row = connections.first(where: { $0.id == id }) else { return }
            await accounts.query(row, mode: .refresh)
            updateClock()
        }
    }

    private func quotaDeadline(_ row: Connection) -> Date? {
        accounts.deadline(
            row, minutes: quotaInterval, menuAccountID: effectiveMenuAccountID,
            panelOpened: panelOpened, limitsOpened: showsReadings ? limitsOpened : nil)
    }

    private func scheduleQuotas() {
        quotaTimer?.invalidate()
        quotaTimer = nil
        guard started, !Launcher.preview, !suspended, quotaInterval > 0,
            let deadline = connections.compactMap({ quotaDeadline($0) }).min(), deadline < .distantFuture
        else {
            quotaPath?.cancel()
            quotaPath = nil
            online = false
            return
        }
        if quotaPath == nil {
            let monitor = NWPathMonitor()
            quotaPath = monitor
            monitor.pathUpdateHandler = { [weak self, weak monitor] path in
                let reachable = path.status == .satisfied
                Task { @MainActor in
                    guard let self, let monitor, self.quotaPath === monitor else { return }
                    self.online = reachable
                    self.scheduleQuotas()
                }
            }
            monitor.start(queue: .global(qos: .utility))
        }
        guard online else { return }
        let timer = Timer(fire: max(deadline, Date.now), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.queryDueAccounts() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        quotaTimer = timer
    }

    private func queryDueAccounts() {
        guard !suspended, online, quotaInterval > 0 else { return }
        for row in connections {
            guard let due = quotaDeadline(row), due <= Date.now else { continue }
            Task {
                guard !suspended, online, let current = connections.first(where: { $0.id == row.id }),
                    let next = quotaDeadline(current), next <= Date.now
                else { return }
                await accounts.query(current, mode: .scheduled)
                updateClock()
            }
        }
    }

    func powerChanged(asleep: Bool) {
        guard suspended != asleep else { return }
        accounts.setSuspended(asleep)
        panelOpened = nil
        limitsOpened = nil
        guard started, !Launcher.preview else { return }
        if interval != -1 || asleep { schedule() }
        if asleep {
            pricingSyncTask?.cancel()
            manualRefreshTask?.cancel()
            displayTimer?.invalidate()
            scheduleQuotas()
        } else {
            if let (catalog, repriced) = pendingPricing {
                pendingPricing = nil
                activatePricing(catalog, snapshot: repriced)
            }
            // updateClock already starts a regrouping scan if the time zone changed.
            let regrouping = usageTimeZone != TimeZone.current
            updateClock()
            if !regrouping && (interval != 0 || snapshot.scannedAt == nil) { refresh() }
            syncPricingCatalog(force: false)
        }
    }

    func importCursor(_ url: URL) async throws -> Int {
        let count = try await index.importCursor(url)
        if isRepricing { await pricingSyncTask?.value }
        _ = await refreshTask?.value
        refresh()
        _ = await refreshTask?.value
        return count
    }

    private func schedule() {
        timer?.invalidate()
        watcher = nil
        batch?.cancel()
        batch = nil
        pendingChanges = UsageChanges()
        watchingFailed = false
        guard !suspended, interval == -1 || interval > 0 else { return }
        if interval == -1 {
            // Establish the app-specific watch root before the first index is built.
            try? FileManager.default.createDirectory(
                at: Launcher.folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let locations = UsageLocations(
                home: FileManager.default.homeDirectoryForCurrentUser, folder: Launcher.folder)
            watcher = UsageWatcher(locations: locations) { [weak self] changes in
                Task { @MainActor in self?.enqueue(changes) }
            }
            watchingFailed = watcher == nil
        }
        let minutes = interval == -1 ? (watchingFailed ? 5 : 30) : interval
        let timer = Timer(timeInterval: Double(minutes) * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 8
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // A fixed window starting at the first write bounds the delay even for a busy client.
    private func enqueue(_ changes: UsageChanges) {
        guard !suspended, interval == -1 else { return }
        pendingChanges.merge(changes)
        guard batch == nil else { return }
        batch = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self else { return }
            self.batch = nil
            self.flushPendingChanges()
        }
    }

    private func flushPendingChanges() {
        guard !suspended, !isScanning, !isRepricing, batch == nil, !pendingChanges.isEmpty else { return }
        refresh(changes: pendingChanges)
    }

    func refresh(changes: UsageChanges = UsageChanges(full: true)) {
        guard !Launcher.preview, !suspended else { return }
        if isScanning || isRepricing {
            pendingChanges.merge(changes)
            return
        }
        batch?.cancel()
        batch = nil
        pendingChanges = UsageChanges()
        if changes.full && interval == -1 { schedule() }
        isScanning = true
        now = Date()
        let start = ContinuousClock.now
        refreshTask = Task {
            defer {
                isScanning = false
                scanProgress = nil
                refreshTask = nil
                flushPendingChanges()
            }
            do {
                if Launcher.migrates && !UserDefaults.standard.bool(forKey: LegacyMigration.filesKey) {
                    do {
                        try await index.importLegacyFiles()
                        UserDefaults.standard.set(true, forKey: LegacyMigration.filesKey)
                        migrationWarning = Launcher.migrationWarning
                    } catch {
                        let count = (error as? LegacyMigration.Incomplete)?.count ?? 1
                        migrationWarning = L10n.text("\(count) 项旧数据未能迁移，原件已保留。请检查文件格式和权限后刷新。")
                    }
                }
                // Reconcile changes made while reading files. Coalesce repeated changes
                // and finish the new pass before enabling export or confirming an import.
                var pass: UsageChanges? = changes
                while !suspended {
                    let zone = usageTimeZone
                    let excluded = accounts.excludedIDs
                    let next = try await index.refresh(excludingQuotas: excluded, changes: pass) {
                        [self] done, total, preview in
                        guard zone == usageTimeZone else { return }
                        scanProgress = Double(done) / Double(total)
                        if let preview, snapshot.scannedAt == nil { snapshot = preview }
                    }
                    if suspended { return false }
                    if watcher != nil {
                        let logs = await index.recentLogs
                        watcher?.follow(logs)
                    }
                    if usageTimeZone != TimeZone.current { updateClock() }
                    guard zone == usageTimeZone, excluded == accounts.excludedIDs else {
                        scanProgress = nil
                        pass = nil
                        continue
                    }
                    snapshot = next
                    scanError = nil
                    lastScan = ContinuousClock.now - start
                    updateClock()
                    return true
                }
            } catch {
                scanError = L10n.text("无法更新本机索引，请检查磁盘空间和文件权限后重试。")
            }
            return false
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = AppModel()
    private(set) var item: NSStatusItem?
    private var currentLayout = StatusLayout(MonitorPreferences(iconOnly: true))
    private var headline: StatusHeadline = .none
    private var artwork: StatusArtwork?
    private let cat = CatAnimator()
    private var lastRefreshToken = 0
    private var lastShareSuccessToken = 0
    private var loading = false
    private var systemAsleep = false
    private var screenAsleep = false
    // These distributed notifications and the optional lock key are macOS
    // conventions, not authorization signals. Never consume their payloads.
    static let locked = Notification.Name("com.apple.screenIsLocked")
    static let unlocked = Notification.Name("com.apple.screenIsUnlocked")
    private var screenLocked = false
    private var inactiveSession = false
    private var asleep: Bool { systemAsleep || screenAsleep || screenLocked || inactiveSession }
    private var availableWidth = CGFloat.infinity
    private var pendingLayout: Task<Void, Never>?
    private var openingWindow = false
    private var pendingShow: Task<Void, Never>?
    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == "main" }
    }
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
        if let button = item.button {
            let tracking = NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil)
            button.addTrackingArea(tracking)
        }
        cat.onChange = { [weak self] _ in self?.renderStatus() }
        self.item = item
        popover.behavior = .transient
        popover.delegate = self
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            workspace.addObserver(self, selector: #selector(powerChanged), name: name, object: nil)
        }
        for name in [Self.locked, Self.unlocked] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(powerChanged), name: name, object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        if !Launcher.preview, let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            screenLocked = session["CGSSessionScreenIsLocked"] as? Bool == true
            inactiveSession = session[kCGSessionOnConsoleKey] as? Bool == false
            if asleep { model.powerChanged(asleep: true) }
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
        if !Launcher.preview {
            ShareTempFiles.cleanupDefaultStaleTransfers()
        }
        model.start()
    }

    // Foundation can post the midnight notification from a background queue.
    @objc private nonisolated func clockChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.model.updateClock() }
    }

    @objc func mouseEntered(with event: NSEvent) {
        cat.hoverEntered()
    }

    func popoverWillShow(_ notification: Notification) {
        model.popoverVisible = true
        cat.setPopoverOpen(true)
    }
    func popoverWillClose(_ notification: Notification) {
        model.popoverVisible = false
        cat.setPopoverOpen(false)
    }
    func popoverDidClose(_ notification: Notification) {
        model.popoverVisible = false
        cat.setPopoverOpen(false)
        if !popover.isShown { popover.contentViewController = nil }
    }

    private func bringToFront(_ window: NSWindow, moveToActiveSpace: Bool) {
        var restoreBehavior: NSWindow.CollectionBehavior?
        if moveToActiveSpace && !Launcher.preview && !window.isOnActiveSpace
            && !window.collectionBehavior.contains(.canJoinAllSpaces)
        {
            restoreBehavior = window.collectionBehavior
            window.collectionBehavior.insert(.moveToActiveSpace)
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if let restoreBehavior {
            Task { @MainActor [weak window] in
                try? await Task.sleep(for: .milliseconds(150))
                window?.collectionBehavior = restoreBehavior
            }
        }
    }

    func windowAppeared() {
        openingWindow = false
        model.windowVisible = true
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            guard let window = mainWindow else { return }
            model.occluded = !window.occlusionState.contains(.visible)
            configureSampling()
            if Launcher.preview {
                NSApp.activate()
            } else {
                bringToFront(window, moveToActiveSpace: !window.isOnActiveSpace)
            }
        }
    }

    func windowDisappeared() {
        pendingShow?.cancel()
        pendingShow = nil
        openingWindow = false
        model.windowVisible = false
        model.sharePrintRequest = nil
        model.shareStudioRequest = nil
        if !model.preferences.showInDock { NSApp.setActivationPolicy(.accessory) }
    }

    @objc func powerChanged(_ notification: Notification) {
        let wasAsleep = asleep
        switch notification.name {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification: systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: screenAsleep = true
        case NSWorkspace.screensDidWakeNotification: screenAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: inactiveSession = true
        case NSWorkspace.sessionDidBecomeActiveNotification: inactiveSession = false
        case Self.locked: screenLocked = true
        case Self.unlocked: screenLocked = false
        default: return
        }
        // Display wake is not a user unlock. Catch a lock that occurred during sleep.
        if wasAsleep && !asleep && notification.name != Self.unlocked && !Launcher.preview,
            let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        {
            screenLocked = session["CGSSessionScreenIsLocked"] as? Bool == true
        }
        guard wasAsleep != asleep else { return }
        model.powerChanged(asleep: asleep)
        cat.setAsleep(asleep)
        if asleep {
            pendingLayout?.cancel()
            model.monitor.configure(nil)
            if popover.isShown { popover.close() }
            renderStatus()
        } else {
            availableWidth = .infinity
            layoutStatus()
            requestLayout()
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
                headline: model.menuHeadline, preferences: model.preferences, visible: model.windowVisible,
                model.page, model.popoverVisible,
                loading: model.waitingForMenuData,
                alert: model.menuAlertActive,
                refreshToken: model.manualRefreshToken,
                shareToken: model.shareSuccessToken
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDisplay() }
        }
        let previousHeadline = headline
        headline = state.headline
        loading = state.loading
        cat.setLoading(loading && !asleep)
        cat.setAlert(state.alert)
        if !previousHeadline.isEmpty && !state.headline.isEmpty && previousHeadline != state.headline {
            cat.readingUpdated()
        }
        if state.refreshToken != lastRefreshToken {
            lastRefreshToken = state.refreshToken
            cat.refreshSucceeded()
        }
        if state.shareToken != lastShareSuccessToken {
            lastShareSuccessToken = state.shareToken
            cat.refreshSucceeded()
        }
        let policy: NSApplication.ActivationPolicy =
            state.preferences.showInDock || state.visible || openingWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        layoutStatus()
    }

    @objc private func requestLayout() {
        pendingLayout?.cancel()
        scheduleLayout(after: .milliseconds(400))
    }

    private func scheduleLayout(after delay: Duration) {
        // Synthetic screenshots and performance comparisons need a stable width.
        guard !asleep, !Launcher.preview || ProcessInfo.processInfo.environment["NEKO_MEASURE"] == "quick" else {
            return
        }
        pendingLayout = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, !self.asleep else { return }
            self.pendingLayout = nil
            if let window = self.item?.button?.window {
                self.availableWidth = StatusLayout.availableWidth(
                    frame: window.frame, topRight: window.screen?.auxiliaryTopRightArea)
            } else {
                self.availableWidth = .infinity
            }
            self.layoutStatus()
        }
    }

    private func layoutStatus() {
        guard item != nil else { return }
        let proposed = StatusLayout(
            model.preferences, available: availableWidth,
            headline: headline)
        let reduced = proposed != StatusLayout(model.preferences, headline: headline)
        if model.compactedBySystem != reduced { model.compactedBySystem = reduced }
        // AppKit can restore space without posting a move notification.
        if reduced && pendingLayout == nil { scheduleLayout(after: .seconds(5)) }
        currentLayout = proposed
        configureSampling()
        renderStatus()
    }

    private func configureSampling() {
        guard !Launcher.preview || Launcher.measuring else { return }
        model.monitor.configure(
            model.preferences.demand(
                detail: model.showsReadings && model.page == .system,
                popover: model.popoverVisible,
                asleep: asleep))
    }

    private func renderStatus() {
        guard let item, let button = item.button else { return }
        let next = StatusArtwork(
            layout: currentLayout, headline: headline, sample: model.monitor.statusSample,
            hasShownNetwork: model.monitor.hasShownNetwork, pose: cat.pose, loading: loading && !asleep)
        guard artwork != next else { return }
        if artwork?.layout.width != next.layout.width {
            item.length = next.layout.width + StatusLayout.padding
        }
        let changed =
            artwork?.headline != next.headline || artwork?.lines != next.lines || artwork?.loading != next.loading
        artwork = next
        let image = next.image(reusing: button.image)
        if button.image !== image { button.image = image } else { button.needsDisplay = true }
        if changed { button.setAccessibilityLabel(next.description) }
    }

    @objc func togglePopover() {
        guard !asleep, let button = item?.button else { return }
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
        let content = MenuPanel(
            maxHeight: min(850, height - 36),
            show: { [weak self] page in
                self?.show(page)
            },
            shareToday: { [weak self] in self?.shareToday() }
        )
        let host = NSHostingController(rootView: content.environment(model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
    }

    func shareToday() {
        guard model.canShare else { return }
        show(.overview)
        model.openShare(todayFromMenu: true)
    }

    func show(_ page: Page) {
        pendingShow?.cancel()
        model.page = page
        openingWindow = true
        let wasAccessory = NSApp.activationPolicy() != .regular
        if wasAccessory {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        if popover.isShown {
            popover.animates = false
            popover.close()
        }
        if let existing = mainWindow, existing.isVisible || existing.isMiniaturized {
            bringToFront(existing, moveToActiveSpace: true)
        } else {
            model.openWindow?(id: "main")
        }
        pendingShow = Task { @MainActor [weak self] in
            let delay: Duration = wasAccessory ? .milliseconds(60) : .milliseconds(20)
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            if let window = self.mainWindow {
                if !window.isVisible && !window.isMiniaturized {
                    self.model.openWindow?(id: "main")
                    try? await Task.sleep(for: .milliseconds(40))
                    guard !Task.isCancelled else { return }
                }
                self.bringToFront(window, moveToActiveSpace: true)
            } else {
                self.model.openWindow?(id: "main")
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                if let window = self.mainWindow {
                    self.bringToFront(window, moveToActiveSpace: true)
                }
            }
            self.openingWindow = false
            self.pendingShow = nil
            let hasVisibleWindow = self.model.windowVisible || self.mainWindow?.isVisible == true
            let policy: NSApplication.ActivationPolicy =
                self.model.preferences.showInDock || hasVisibleWindow ? .regular : .accessory
            if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { show(model.page) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        #if DEBUG
            ShareClipboard.testBoard?.releaseGlobally()
        #endif
        cat.stop()
        pendingLayout?.cancel()
        pendingShow?.cancel()
        model.powerChanged(asleep: true)
        model.monitor.configure(nil)
        model.updates.stop()
    }
}
