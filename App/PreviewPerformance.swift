#if DEBUG
    import AppKit
    import Darwin

    // Sample this process, not total machine CPU. No tracing, network request,
    // logging of interface names or special privileges are needed.
    extension AppPreviews {
        private struct Resources {
            let time = ProcessInfo.processInfo.systemUptime
            let stats: rusage_info_v6

            init() throws {
                var value = rusage_info_v6()
                let result = withUnsafeMutablePointer(to: &value) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                        proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
                    }
                }
                guard result == 0 else { throw CocoaError(.fileReadUnknown) }
                stats = value
            }

            func report(since previous: Self, state: String) {
                let elapsed = time - previous.time
                var timebase = mach_timebase_info_data_t()
                mach_timebase_info(&timebase)
                let user = stats.ri_user_time - previous.stats.ri_user_time
                let system = stats.ri_system_time - previous.stats.ri_system_time
                let seconds = Double(user + system) * Double(timebase.numer) / Double(timebase.denom) / 1e9
                let fields = [
                    elapsed, seconds * 100 / elapsed,
                    Double(stats.ri_resident_size) / 1_048_576, Double(stats.ri_phys_footprint) / 1_048_576,
                    Double(stats.ri_interrupt_wkups - previous.stats.ri_interrupt_wkups) / elapsed,
                    Double(stats.ri_pkg_idle_wkups - previous.stats.ri_pkg_idle_wkups) / elapsed,
                    Double(stats.ri_energy_nj - previous.stats.ri_energy_nj) / (elapsed * 1e6),
                    Double(stats.ri_logical_writes - previous.stats.ri_logical_writes),
                ]
                let text = ([state] + fields.map { String(format: "%.4f", $0) }).joined(separator: ",") + "\n"
                FileHandle.standardOutput.write(Data(text.utf8))
            }
        }

        static func measure(_ delegate: AppDelegate, window: NSWindow, mode: String) async throws {
            let app = delegate.model
            let quick = mode == "quick"
            func measureState(_ name: String, for seconds: Int) async throws {
                if mode != "resident" { try await Task.sleep(for: .seconds(quick ? 3 : 8)) }
                let detail = name == "detail"
                let panel = name == "popover"
                let expected = MonitorPreferences(enabled: name != "off").demand(
                    detail: detail, popover: panel, asleep: false)
                func matchesState() -> Bool {
                    app.windowVisible == detail && (!detail || app.page == .system)
                        && delegate.popover.isShown == panel && app.popoverVisible == panel
                        && app.monitor.demand == expected
                }
                let metrics = app.monitor.demand?.metrics.map(\.rawValue).sorted().joined(separator: "+") ?? "off"
                let visible = window.occlusionState.contains(.visible)
                let barWindow = delegate.item?.button?.window
                let screen = barWindow?.screen ?? NSScreen.main
                let status =
                    "\(name) metrics=\(metrics) main=\(app.windowVisible) visible=\(visible) popover=\(delegate.popover.isShown)/\(app.popoverVisible) compacted=\(app.compactedBySystem) width=\(delegate.item?.length ?? 0) frame=\(barWindow?.frame ?? .zero) screen=\(screen?.frame ?? .zero) right=\(screen?.auxiliaryTopRightArea ?? .zero)\n"
                FileHandle.standardError.write(Data(status.utf8))
                guard matchesState() else { throw CocoaError(.coderInvalidValue) }
                let baseline = try Resources()
                let start = app.monitor.latest?.time
                try await Task.sleep(for: .seconds(seconds))
                let end = try Resources()
                let sampled = app.monitor.latest?.time != start
                let count = app.monitor.history.count
                let note =
                    "\(name) sampled=\(sampled) retained=\(count) scan=\(app.isScanning) query=\(!app.accounts.loading.isEmpty) main=\(app.windowVisible) popover=\(delegate.popover.isShown)/\(app.popoverVisible) matching=\(matchesState())\n"
                FileHandle.standardError.write(Data(note.utf8))
                guard matchesState(), sampled == (name != "off"), count <= 64, !app.isScanning,
                    app.accounts.loading.isEmpty
                else {
                    throw CocoaError(.coderInvalidValue)
                }
                end.report(since: baseline, state: name)
            }
            FileHandle.standardOutput.write(
                Data(
                    "state,seconds,cpu_pct,rss_MiB,footprint_MiB,interrupt_wakeups_s,idle_wakeups_s,estimated_mW,logical_writes\n"
                        .utf8))
            let duration = quick ? 4 : 60
            if mode != "resident" {
                app.page = .system
                try await measureState("detail", for: duration)
            }
            window.performClose(nil)
            try await Task.sleep(for: .seconds(1))
            if mode == "resident" {
                try await Task.sleep(for: .seconds(8))
                for minute in 1...60 { try await measureState("resident-\(minute)", for: 60) }
            } else {
                app.preferences.enabled = false
                try await measureState("off", for: duration)
                app.preferences.enabled = true
                try await measureState("bar", for: duration)
                // A click in another app must not turn this interval into a second bar-only run.
                delegate.popover.behavior = .applicationDefined
                delegate.togglePopover()
                try await measureState("popover", for: duration)
                delegate.popover.close()
                try await measureState("closed", for: duration)

                // Exercise the delegate locally. Never put the user's Mac to sleep.
                delegate.powerChanged(Notification(name: AppDelegate.locked))
                guard app.accounts.suspended, app.monitor.demand == nil else { throw CocoaError(.coderInvalidValue) }
                delegate.powerChanged(Notification(name: NSWorkspace.screensDidSleepNotification))
                delegate.powerChanged(Notification(name: NSWorkspace.willSleepNotification))
                delegate.powerChanged(Notification(name: NSWorkspace.didWakeNotification))
                guard app.monitor.demand == nil, app.monitor.latest == nil else { throw CocoaError(.coderInvalidValue) }
                delegate.powerChanged(Notification(name: NSWorkspace.screensDidWakeNotification))
                guard app.accounts.suspended, app.monitor.demand == nil else { throw CocoaError(.coderInvalidValue) }
                delegate.powerChanged(Notification(name: NSWorkspace.sessionDidResignActiveNotification))
                delegate.powerChanged(Notification(name: AppDelegate.unlocked))
                guard app.accounts.suspended, app.monitor.demand == nil else { throw CocoaError(.coderInvalidValue) }
                delegate.powerChanged(Notification(name: NSWorkspace.sessionDidBecomeActiveNotification))
                guard !app.accounts.suspended, app.monitor.demand == SampleDemand(metrics: [.network], seconds: 2)
                else {
                    throw CocoaError(.coderInvalidValue)
                }
                try await Task.sleep(for: .milliseconds(500))
                guard let first = app.monitor.latest, first.upload == nil, first.download == nil else {
                    throw CocoaError(.coderInvalidValue)
                }
                FileHandle.standardError.write(
                    Data("Simulated lock, sleep, wake, session switch and unlock: baseline reset\n".utf8))
            }
        }
    }
#endif
