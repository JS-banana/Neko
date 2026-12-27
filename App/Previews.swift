#if DEBUG
    import AppKit
    import ScreenCaptureKit
    import SwiftUI

    // Renders the running app with synthetic data for documentation and visual review.
    // This launch path never starts the indexer or looks up a credential.
    @MainActor
    enum AppPreviews {
        static func render(in path: String, delegate: AppDelegate) async {
            let directory = URL(filePath: path, directoryHint: .isDirectory).resolvingSymlinksInPath()
            let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            let model = delegate.model
            let now = Date.now
            model.interval = -1
            model.quotaInterval = AppModel.defaultQuotaInterval
            model.now = now
            model.snapshot = fixture(now)
            if !Launcher.measuring { model.monitor.preview((0...60).map { systemSample($0) }) }
            let wallet = APIAccount(provider: .deepSeek, name: "DeepSeek")
            model.accounts.preview(
                wallet,
                value: Quota(
                    id: wallet.id, title: wallet.name,
                    source: "api.deepseek.com",
                    balances: [.init(currency: "CNY", total: 128, toppedUp: 108, granted: 20)],
                    observed: now.addingTimeInterval(-600)))
            model.accounts.display["codex"].queryApproved = true
            guard path == "interactive" || directory.path.hasPrefix(temporary.path + "/") else { exit(64) }
            await settle()
            guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) ?? NSApp.mainWindow,
                let content = window.contentView?.superview
            else { exit(65) }
            // Keep interactive previews accessible to pointer input in Stage Manager too.
            window.collectionBehavior.subtract([.primary, .auxiliary])
            window.collectionBehavior.insert(.canJoinAllApplications)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            NSApp.activate()
            if path == "interactive" { return }
            if let mode = ProcessInfo.processInfo.environment["NEKO_MEASURE"] {
                do { try await measure(delegate, window: window, mode: mode) } catch {
                    print("Measurement failed: \(error.localizedDescription)"); exit(67)
                }
                NSApp.terminate(nil)
                return
            }
            if let mode = ProcessInfo.processInfo.environment["NEKO_MOTION"] {
                guard ["standard", "reduced"].contains(mode) else { exit(64) }
                window.setContentSize(Layout.window)
                NSApp.appearance = NSAppearance(named: .aqua)
                do {
                    try await recordMotion(delegate, window: window, directory: directory, mode: mode)
                } catch {
                    print("Recording failed: \(error.localizedDescription)")
                    exit(66)
                }
                NSApp.terminate(nil)
                return
            }
            // Keep still captures open across focus changes. Motion replays above
            // exercise the normal transient popover and its dismissal.
            delegate.popover.behavior = .applicationDefined
            let frame = window.frame
            let minimum = CGSize(width: Layout.minWidth, height: Layout.minHeight)
            for dark in [false, true] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                delegate.popover.appearance = NSApp.appearance
                let theme = dark ? "dark" : "light"
                window.setContentSize(Layout.window)
                for (page, name) in [
                    (Page.overview, "overview"), (.limits, "limits"), (.system, "system"), (.settings, "settings"),
                ] {
                    model.page = page
                    await settle()
                    guard window.frame.size == Layout.window else {
                        print("Unexpected default frame on \(page): \(window.frame.size)")
                        exit(68)
                    }
                    await capture(content, window: window, at: directory.appending(path: "\(name)-\(theme).png"))
                }
                model.page = .system
                model.monitor.preview([systemSample(60, pressure: .warning)])
                await settle()
                await capture(content, window: window, at: directory.appending(path: "pressure-\(theme).png"))
                model.monitor.preview([systemSample(60)])
                model.page = .limits
                model.selectedAccount = "codex"
                await settle()
                await capture(content, window: window, at: directory.appending(path: "detail-\(theme).png"))
                model.accounts.display.quotaStyle = .ring
                await settle()
                await capture(content, window: window, at: directory.appending(path: "ring-\(theme).png"))
                model.accounts.display.quotaStyle = .bars
                model.accounts.display.setEnabled(false, for: "codex")
                await settle()
                guard model.menuHeadline.isEmpty,
                    model.connections.first(where: { $0.id == "codex" })?.canRefresh == false,
                    model.todayRows.contains(where: { $0.agent == .codex })
                else { exit(68) }
                await capture(content, window: window, at: directory.appending(path: "paused-\(theme).png"))
                model.accounts.display.setEnabled(true, for: "codex")
                let saved = model.snapshot.quotas
                let options = model.accounts.display["agy"]
                model.accounts.display.connect("agy")
                model.snapshot.quotas.removeAll { $0.id == "agy" }
                model.selectedAccount = "agy"
                await settle()
                await capture(content, window: window, at: directory.appending(path: "agy-before-\(theme).png"))
                model.accounts.display["agy"].queryApproved = true
                model.preferences.setMenuAccount("agy")
                model.snapshot.quotas = saved
                await settle()
                await capture(content, window: window, at: directory.appending(path: "agy-after-\(theme).png"))
                model.preferences.setMenuAccount("codex")
                model.accounts.display["agy"] = options
                model.selectedAccount = nil
                await settle()
                model.connecting = true
                await settle()
                guard let sheet = window.attachedSheet, let picker = sheet.contentView else { exit(68) }
                await capture(picker, window: sheet, at: directory.appending(path: "connect-\(theme).png"))
                model.connecting = false
                await settle()
                model.page = .system
                model.showSystemSettings = true
                await settle()
                guard let settings = window.attachedSheet, let controls = settings.contentView else { exit(68) }
                await capture(controls, window: settings, at: directory.appending(path: "monitor-\(theme).png"))
                model.showSystemSettings = false
                await settle()
                model.page = .overview
                let originalSource = model.snapshot.sources[.agy]
                model.snapshot.sources[.agy]?.failed = 2
                await settle()
                await capture(content, window: window, at: directory.appending(path: "scan-issue-\(theme).png"))
                model.showUsageSources = true
                await settle()
                guard let sources = window.attachedSheet, let list = sources.contentView else { exit(68) }
                await capture(list, window: sources, at: directory.appending(path: "sources-\(theme).png"))
                model.showUsageSources = false
                model.snapshot.sources[.agy] = originalSource
                await settle()
                model.selection.openActivityDay(
                    Calendar.current.date(byAdding: .day, value: -4, to: model.report.today)!)
                await settle()
                model.selection.back()
                await settle()
                await capture(content, window: window, at: directory.appending(path: "activity-\(theme).png"))
                model.selection.selectPeriod(.month)
                model.selection.metric = .cost
                await settle()
                await capture(content, window: window, at: directory.appending(path: "cost-\(theme).png"))
                model.selection.selectPeriod(.all)
                await settle()
                await capture(content, window: window, at: directory.appending(path: "all-\(theme).png"))
                await sharePreviews(model, window: window, content: content, directory: directory, theme: theme)
                model.selection = UsageSelection()
                window.setContentSize(minimum)
                let start = Calendar.current.date(byAdding: .day, value: -43, to: model.report.today)!
                let end = Calendar.current.date(byAdding: .day, value: 10, to: start)!
                model.selection.selectPeriod(.custom(start...end))
                await settle()
                guard model.report.selection == start...end, !model.report.rows.isEmpty else { exit(68) }
                await capture(content, window: window, at: directory.appending(path: "custom-dates-\(theme).png"))
                model.selection.client = .agy
                model.sharePreferences.skipPrintAnimation = true
                model.openShare()
                await settle()
                guard window.attachedSheet != nil,
                    window.frame.size == minimum, model.shareStudioRequest?.source.report.selection == start...end
                else { exit(68) }
                await capture(content, window: window, at: directory.appending(path: "share-narrow-\(theme).png"))
                model.shareStudioRequest = nil
                model.sharePreferences.skipPrintAnimation = false
                model.selection = UsageSelection()
                await settle()
                model.snapshot.sources[.agy]?.failed = 2
                await settle()
                await capture(content, window: window, at: directory.appending(path: "narrow-scan-issue-\(theme).png"))
                model.snapshot.sources[.agy] = originalSource
                for page in Page.allCases {
                    model.page = page
                    await settle()
                    let name = String(describing: page)
                    guard window.frame.size == minimum, window.minSize == minimum else {
                        print("Unexpected \(name) frame \(window.frame.size), minimum \(window.minSize)")
                        exit(68)
                    }
                    print("\(name) window \(window.frame.size), content \(window.contentLayoutRect.size)")
                    await capture(content, window: window, at: directory.appending(path: "narrow-\(name)-\(theme).png"))
                }
                model.page = .limits
                model.selectedAccount = "codex"
                await settle()
                await capture(content, window: window, at: directory.appending(path: "narrow-detail-\(theme).png"))
                model.selectedAccount = nil
                model.snapshot.scannedAt = Date.now
                delegate.togglePopover()
                await settle()
                guard let view = delegate.popover.contentViewController?.view, delegate.popover.isShown else {
                    exit(68)
                }
                for code in ["pro", "promax"] {
                    model.snapshot.quotas[0].plan = code
                    await settle()
                    await capture(
                        view, window: view.window, at: directory.appending(path: "menu-\(code)-\(theme).png"))
                }
                model.snapshot.quotas[0].plan = "prolite"
                await settle()
                await capture(view, window: view.window, at: directory.appending(path: "menu-\(theme).png"))
                print("Popover visible at \(view.frame.size)")
                for (level, name) in [(MemoryPressure.warning, "warning"), (.critical, "critical")] {
                    model.monitor.preview([systemSample(60, pressure: level)])
                    await settle()
                    await capture(
                        view, window: view.window, at: directory.appending(path: "menu-\(name)-\(theme).png"))
                }
                model.monitor.preview([systemSample(60)])
                let original = model.snapshot.quotas[1].windows
                model.snapshot.quotas[1].windows[0] = Quota.Window(
                    name: "5 小时", used: 100, reset: original[0].reset)!
                await settle()
                await capture(view, window: view.window, at: directory.appending(path: "menu-zero-\(theme).png"))
                model.snapshot.quotas[1].windows = original
                delegate.popover.close()
                await settle()
                if let button = delegate.item?.button {
                    await capture(button, window: button.window, at: directory.appending(path: "status-\(theme).png"))
                }
                let full = model.snapshot
                model.accounts.display.setEnabled(false, for: wallet.id)
                let preferences = model.preferences
                model.preferences.enabled = false
                model.snapshot = Snapshot()
                model.isScanning = true
                await settle()
                guard model.menuHeadline.isEmpty, model.waitingForMenuData,
                    delegate.item?.length == StatusLayout.cat + StatusLayout.padding
                else { exit(68) }
                model.isScanning = false
                model.snapshot.scannedAt = now
                delegate.togglePopover()
                await settle()
                guard let panel = delegate.popover.contentViewController?.view, delegate.popover.isShown,
                    panel.frame.height > 54, !model.waitingForMenuData
                else {
                    print(
                        "Expected today with zero usage: shown=\(delegate.popover.isShown), height=\(delegate.popover.contentViewController?.view.frame.height ?? 0), loading=\(model.waitingForMenuData)"
                    )
                    exit(68)
                }
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-empty-\(theme).png"))
                let zeroHeight = panel.frame.height
                model.snapshot.days = full.days.filter { $0.agent == .claude }
                model.snapshot.quotas = [full.quotas[0]]
                model.preferences = preferences
                await settle()
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-compact-\(theme).png"))
                model.preferences.enabled = false
                model.snapshot.quotas = []
                model.snapshot.days = full.days
                await settle()
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-week-\(theme).png"))
                model.menuMetric = .cost
                await settle()
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-cost-\(theme).png"))
                for offset in [-6, 0] {
                    let date = Calendar.current.date(byAdding: .day, value: offset, to: model.report.today)!
                    let peak = DailyUsage(
                        day: date, agent: .pi, model: "example",
                        usage: Usage(tokens: Tokens(input: 1000), requests: 1, cost: 1234567.89))
                    model.snapshot.days = full.days + [peak]
                    await settle()
                    let edge = offset == 0 ? "last" : "first"
                    await capture(
                        panel, window: panel.window, at: directory.appending(path: "menu-\(edge)-\(theme).png"))
                }
                model.menuMetric = .tokens
                model.snapshot.days = []
                model.snapshot.quotas = full.quotas
                await settle()
                guard !model.menuHeadline.isEmpty, panel.frame.height > zeroHeight else { exit(68) }
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-quota-\(theme).png"))
                model.snapshot.quotas = []
                model.preferences.setMenuMode(.cost)
                model.snapshot.days = [
                    DailyUsage(
                        day: Calendar.current.startOfDay(for: now), agent: .pi, model: "no-price",
                        usage: Usage(tokens: Tokens(input: 1200, output: 500), requests: 1, unpriced: 1))
                ]
                await settle()
                guard model.menuHeadline.description == Format.menuToday("—") else { exit(68) }
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-tokens-\(theme).png"))
                model.menuMetric = .cost
                await settle()
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-unpriced-\(theme).png"))
                model.snapshot.days = [
                    DailyUsage(
                        day: Calendar.current.startOfDay(for: now), agent: .pi, model: "free",
                        usage: Usage(tokens: Tokens(input: 1700), requests: 1, pricing: Pricing(free: 1)))
                ]
                guard model.menuHeadline.description == Format.menuToday(Format.dollars(0)) else { exit(68) }
                await settle()
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-free-\(theme).png"))
                model.menuMetric = .tokens
                model.preferences.setMenuMode(.tokens)
                guard model.menuHeadline.description == Format.menuToday(Format.tokens(1700)) else { exit(68) }
                model.snapshot.days = []
                await settle()
                guard model.menuHeadline.description == Format.menuToday("0"), panel.frame.height == zeroHeight else {
                    exit(68)
                }
                model.preferences.setMenuMode(.cost)
                guard model.menuHeadline.description == Format.menuToday(Format.dollars(0)) else { exit(68) }
                model.snapshot.sources[.codex] = SourceStatus(accessible: false)
                guard model.menuHeadline.isEmpty else { exit(68) }
                model.snapshot.sources = [:]
                model.preferences = preferences
                model.preferences.panel = [.network]
                model.monitor.preview([systemSample(60)])
                await settle()
                guard panel.frame.height > 54, let item = delegate.item, let button = item.button,
                    item.length == StatusLayout(preferences, headline: StatusHeadline.none).width + StatusLayout.padding
                else { print("Network reading did not recover"); exit(68) }
                await capture(
                    button, window: button.window, at: directory.appending(path: "status-network-\(theme).png"))
                await capture(panel, window: panel.window, at: directory.appending(path: "menu-network-\(theme).png"))
                let width = item.length
                let height = panel.frame.height
                for (name, point) in [
                    ("switching", SystemSample(time: 60, networkName: "Ethernet")),
                    ("offline", SystemSample(time: 60, offline: true)),
                    ("recovered", systemSample(60)),
                ] {
                    model.monitor.preview([point])
                    await settle()
                    print("Network \(name): width=\(item.length), panel=\(panel.frame.height)")
                    guard item.length == width, panel.frame.height == height else { exit(68) }
                    await capture(
                        button, window: button.window, at: directory.appending(path: "status-\(name)-\(theme).png"))
                    await capture(
                        panel, window: panel.window, at: directory.appending(path: "menu-\(name)-\(theme).png"))
                }
                delegate.popover.close()
                model.preferences = preferences
                model.snapshot = full
                model.accounts.display.setEnabled(true, for: wallet.id)
                await settle()
            }
            model.page = .overview
            let original = model.snapshot
            let day = Calendar.current.startOfDay(for: now)
            let example = String(repeating: "example-model-name-", count: 8)
            model.selection.byModel = true
            model.snapshot.days = [
                DailyUsage(
                    day: day, agent: .codex, model: example,
                    usage: Usage(tokens: Tokens(input: 30, output: 200, read: 3), requests: 4, cost: 1234567.89)),
                DailyUsage(
                    day: day, agent: .pi, model: "no-price",
                    usage: Usage(tokens: Tokens(input: 15, output: 3), requests: 2, unpriced: 2)),
            ]
            await settle()
            await capture(content, window: window, at: directory.appending(path: "overflow.png"))
            model.selection.metric = .cost
            await settle()
            guard model.report.total.partial, Format.cost(model.report.total) == Format.dollars(1234567.89) else {
                exit(68)
            }
            await capture(content, window: window, at: directory.appending(path: "partial-price.png"))
            model.selection.client = .pi
            await settle()
            await capture(content, window: window, at: directory.appending(path: "missing-price.png"))
            model.selection.client = .claude
            await settle()
            await capture(content, window: window, at: directory.appending(path: "empty-filter.png"))
            model.selection = UsageSelection()
            model.snapshot = Snapshot()
            await settle()
            await capture(content, window: window, at: directory.appending(path: "empty.png"))
            model.snapshot.sources[.codex] = SourceStatus(accessible: false)
            await settle()
            await capture(content, window: window, at: directory.appending(path: "inaccessible.png"))
            model.page = .system
            model.monitor.preview([SystemSample(time: 61, cpu: 15, memory: 21 * 1_073_741_824, offline: true)])
            await settle()
            await capture(content, window: window, at: directory.appending(path: "offline.png"))
            model.preferences.enabled = false
            await settle()
            await capture(content, window: window, at: directory.appending(path: "disabled.png"))
            model.snapshot = original
            model.accounts.display["codex"].owner = "unverified"
            model.page = .limits
            model.selectedAccount = "codex"
            await settle()
            await capture(content, window: window, at: directory.appending(path: "unverified.png"))
            window.setFrame(frame, display: true)
            window.performClose(nil)
            await settle()
            guard !window.isVisible && NSApp.activationPolicy() == .accessory else { exit(68) }
            print("Dashboard closed: \(!window.isVisible), accessory: \(NSApp.activationPolicy() == .accessory)")
            // Exercise the registered selectors with the app resident, without changing the Mac's clock.
            for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
                model.now = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
                await Task.detached {
                    dispatchPrecondition(condition: .notOnQueue(.main))
                    NotificationCenter.default.post(name: name, object: nil)
                }.value
                await settle()
                guard Calendar.current.isDateInToday(model.report.today), !window.isVisible else { exit(68) }
                print("Background notification refreshed today: \(name.rawValue)")
            }
            delegate.togglePopover()
            await settle()
            guard delegate.popover.isShown && model.popoverVisible else { exit(68) }
            model.selection.selectPeriod(.yesterday)
            model.selection.client = .codex
            model.selection.metric = .cost
            model.sharePreferences.skipPrintAnimation = true
            delegate.shareToday()
            await settle()
            guard let reopened = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue == "main" }),
                !delegate.popover.isShown, NSApp.activationPolicy() == .regular,
                let session = model.shareStudioRequest, session.source.selection.period == .today,
                session.source.selection.client == nil, session.source.report.total == model.todayRows.totalUsage,
                model.selection.client == .codex, model.selection.period == .yesterday, model.selection.metric == .cost,
                reopened.attachedSheet != nil
            else { exit(68) }
            print("Menu receipt opened from accessory mode. Dashboard selection preserved.")
            model.shareStudioRequest = nil
            await settle()
            delegate.show(.limits)
            await settle()
            guard model.page == .limits && reopened.isVisible else { exit(68) }
            NSApp.terminate(nil)
        }

        private static func sharePreviews(
            _ model: AppModel, window: NSWindow, content: NSView, directory: URL, theme: String
        ) async {
            let dark = theme == "dark"
            model.selection.client = nil
            model.selection.selectPeriod(dark ? .today : .week)
            model.selection.metric = .cost
            let preferences = model.sharePreferences
            preferences.preset = dark ? .obsidianInk : .seafoamTeal
            preferences.hideCost = dark
            preferences.hideModels = dark
            preferences.skipPrintAnimation = false
            // After the preceding popover closes, a background sheet shows grey switches
            // even when both privacy settings are on. Capture the actual active window.
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            await settle()
            model.openShare()
            if let session = model.sharePrintRequest {
                session.phase = .hanging
                await settle()
                await capture(content, window: window, at: directory.appending(path: "share-print-\(theme).png"))
                model.presentReceipt(session)
            }
            await settle()
            guard let session = model.shareStudioRequest, let sheet = window.attachedSheet,
                let rendered = session.card?.rendered
            else { exit(68) }
            if !sheet.isKeyWindow {
                sheet.makeKey()
                await settle()
            }
            await capture(content, window: window, at: directory.appending(path: "share-studio-\(theme).png"))
            do {
                try rendered.pngData.write(
                    to: directory.appending(path: dark ? "share-card-today-privacy.png" : "share-card-week-teal.png"))
            } catch { exit(66) }
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            session.copyImage(to: pasteboard)
            guard session.copied, pasteboard.data(forType: .png) == rendered.pngData,
                pasteboard.data(forType: .tiff) != nil, pasteboard.string(forType: .string) == nil
            else { exit(68) }
            await settle()
            await capture(content, window: window, at: directory.appending(path: "share-copied-\(theme).png"))
            session.copyText(to: pasteboard)
            guard pasteboard.string(forType: .string) == session.receipt.plainTextSummary() else { exit(68) }
            session.clearFeedback()
            let original = model.snapshot
            model.snapshot.days = []
            model.snapshot.scannedAt = .now
            await settle()
            guard session.source.hasUpdate(model.snapshot), session.card?.rendered.pngData == rendered.pngData
            else { exit(68) }
            model.snapshot = original
            session.zoomed = true
            await settle()
            await capture(content, window: window, at: directory.appending(path: "share-zoom-\(theme).png"))
            model.shareStudioRequest = nil
            await settle()
            preferences.hideCost = false
            preferences.hideModels = false
            preferences.preset = .coralSunset
            if !dark {
                let cards: [(String, Period, Metric, ShareBackdropPreset)] = [
                    ("today-cost", .today, .cost, .coralSunset),
                    ("today-tokens", .today, .tokens, .nekoIndigo),
                    ("month", .month, .cost, .midnightCat),
                    ("all", .all, .tokens, .sageLeaf),
                ]
                for (name, period, metric, preset) in cards {
                    var selection = UsageSelection()
                    selection.selectPeriod(period)
                    let source = ShareSource(snapshot: model.snapshot, selection: selection, now: model.now)
                    let receipt = ShareReceipt(source: source, options: ShareOptions(metric: metric))
                    do {
                        let card = try ShareCardRenderer.render(receipt: receipt, preset: preset)
                        try card.pngData.write(to: directory.appending(path: "share-card-\(name).png"))
                    } catch { exit(66) }
                }
            }
        }

        private static func settle() async {
            try? await Task.sleep(for: .milliseconds(370))
        }

        private static func capture(_ view: NSView, window: NSWindow?, at url: URL) async {
            view.layoutSubtreeIfNeeded()
            // Limit system-composited renders to this process's exact preview window.
            if let window, let shareable = try? await SCShareableContent.currentProcess,
                let source = shareable.windows.first(where: { Int($0.windowID) == window.windowNumber })
            {
                let config = SCStreamConfiguration()
                config.width = Int(window.frame.width * window.backingScaleFactor)
                config.height = Int(window.frame.height * window.backingScaleFactor)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                config.ignoreGlobalClipSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: source)
                if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                {
                    let rep = NSBitmapImageRep(cgImage: image)
                    save(rep, to: url)
                    print("Window render: \(url.lastPathComponent)")
                    return
                }
            }
            print(
                "View-only render: \(url.lastPathComponent), visible: \(window?.isVisible == true), on screen: \(window?.occlusionState.contains(.visible) == true)"
            )
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(66) }
            view.cacheDisplay(in: view.bounds, to: rep)
            save(rep, to: url)
        }

        private static func save(_ rep: NSBitmapImageRep, to url: URL) {
            guard let data = rep.representation(using: .png, properties: [:]) else { exit(66) }
            do { try data.write(to: url) } catch { exit(66) }
        }

        static func systemSample(_ index: Int, pressure: MemoryPressure = .normal) -> SystemSample {
            let t = Double(index)
            let cpu = 18 + 6 * sin(t * 0.65) + 5 * cos(2.0 * t) + 17 * pow(max(0, sin(t * 1.21)), 4)
            let memory = 21.2 + 0.45 * sin(0.28 * t) + 0.24 * cos(0.65 * t) + sin(t * 0.13)
            let down = 190_000 + 3_100_000 * pow(max(0, sin(t * 0.55)), 5) + 1_150_000 * pow(sin(0.12 * t), 2)
            let up = 125_000 + 620_000 * pow(max(0, cos(0.31 * t)), 4)
            return SystemSample(
                time: t, cpu: index == 60 ? 18 : cpu,
                memory: UInt64((index == 60 ? 21.2 : memory) * 1_073_741_824), pressure: pressure,
                upload: index == 60 ? 126000 : up, download: index == 60 ? 3200000 : down, networkName: "Wi-Fi")
        }

        private static func fixture(_ now: Date) -> Snapshot {
            var result = Snapshot()
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: now)
            let clients: [(Agent, String)] = [
                (.claude, "claude-opus-5-5"), (.codex, "gpt-6.3-astra"), (.agy, "gemini-4-carbon"),
                (.codex, "gpt-6.2-sol"), (.agy, "claude-sonnet-5-5-high"), (.pi, "gpt-6.3-astra"),
                (.dsh, "deepseek-flash"), (.zcode, "glm-5.4"), (.kimi, "k3-256k"),
                (.opencode, "deepseek-v4.1-flash-free"),
                (.hermes, "gpt-6.2-sol"), (.cursor, "auto"), (.workbuddy, "minimax-m4"),
                (.gemini, "gemini-3.8-flash"),
            ]
            for offset in 0..<365 {
                if offset > 6 && (offset % 5 == 2 || offset % 9 == 3) { continue }
                let day = calendar.date(byAdding: .day, value: -offset, to: today)!
                for (i, pair) in clients.enumerated() {
                    let (agent, model) = pair
                    if offset == 0 && i >= 5 || i >= 6 && (offset < 7 || (i + offset) % 3 != 0) { continue }
                    let weight =
                        offset == 0
                        ? [21, 53, 6, 2, 1][i] : max(1, ((offset * offset * 37 + i * 19) % 79 + 2) / (i + 1))
                    let counts = Tokens(
                        input: weight * 10647, output: weight * 5921, read: weight * 414234,
                        write: i == 0 ? weight * 16014 : 0, reasoning: weight * 2134)
                    let rate = RateCard.lookup(model, prompt: counts.prompt / (weight * 7), at: day)
                    let free = agent == .opencode
                    let usage = Usage(
                        tokens: counts, requests: weight * 7,
                        cost: rate?.cost(counts, hourWrites: 0) ?? 0,
                        unpriced: rate == nil && !free ? weight * 7 : 0,
                        pricing: Pricing(
                            free: free ? weight * 7 : 0, explained: rate == nil ? 0 : weight * 7,
                            cacheCost: rate?.cost(Tokens(read: counts.read, write: counts.write), hourWrites: 0) ?? 0,
                            cacheSavings: Double(counts.read) * ((rate?.input ?? 0) - (rate?.read ?? 0)) / 1_000_000,
                            unknownWrites: counts.write))
                    result.days.append(.init(day: day, agent: agent, model: model, usage: usage))
                    if result.sources[agent] == nil {
                        result.sources[agent] = SourceStatus(files: (i + 1) * 23, latest: offset == 0 ? now : day)
                    }
                }
            }
            result.quotas = [
                Quota(
                    id: "codex", title: "Codex", source: "本机会话", plan: "prolite", codexOrigin: .session,
                    windows: [
                        .init(
                            name: "每周", used: 32, reset: now.addingTimeInterval(146000), minutes: 10080, scope: "codex")!,
                        .init(
                            name: "5 小时", used: 19, reset: now.addingTimeInterval(9000), minutes: 300, scope: "codex")!,
                    ], observed: now),
                Quota(
                    id: "claude", title: "Claude Code", source: "Claude Code 状态栏",
                    windows: [
                        .init(name: "5 小时", used: 88, reset: now.addingTimeInterval(2280))!,
                        .init(name: "每周", used: 58, reset: now.addingTimeInterval(307800))!,
                    ], observed: now.addingTimeInterval(-120)),
                Quota(
                    id: "agy", title: "Antigravity", source: "agy 状态栏",
                    windows: [
                        .init(
                            name: "Gemini · 5 小时", used: 16, reset: now.addingTimeInterval(10800), scope: "gemini-5h")!,
                        .init(
                            name: "Gemini · 每周", used: 17, reset: now.addingTimeInterval(86000), scope: "gemini-weekly")!,
                        .init(
                            name: "Claude / GPT · 5 小时", used: 38, reset: now.addingTimeInterval(14400), scope: "3p-5h")!,
                        .init(
                            name: "Claude / GPT · 每周", used: 39, reset: now.addingTimeInterval(232000),
                            scope: "3p-weekly")!,
                    ], observed: now),
            ]
            result.scannedAt = now
            return result
        }
    }
#endif
