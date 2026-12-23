import CoreGraphics
import Foundation
import Testing

@MainActor
struct MonitorTests {
    @Test func legacyModesPreserveSavedReadingsUntilDefaultsAreRestored() throws {
        let suite = LegacyMigration.releaseID + ".tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(MonitorPreferences.load(defaults) == MonitorPreferences())
        defaults.set("Codex 每周剩余", forKey: "menuMode")
        let codexLegacy = MonitorPreferences.load(defaults)
        #expect(codexLegacy.menuMode == .account && codexLegacy.activeMenuAccountID == "codex")
        #expect(codexLegacy.bar == [.network])
        for (raw, expected) in [
            ("今日 Token", MenuMode.tokens),
            ("今日估算费用", MenuMode.cost),
            ("最低剩余额度", MenuMode.off),
            ("不显示用量", MenuMode.off),
        ] {
            defaults.set(raw, forKey: "menuMode")
            let result = MonitorPreferences.load(defaults)
            #expect(result.menuMode == expected)
            #expect(result.activeMenuAccountID == nil)
            #expect(result.bar.isEmpty)
        }
        defaults.set("仅图标", forKey: "menuMode")
        var icon = MonitorPreferences.load(defaults)
        #expect(icon.iconOnly)
        #expect(StatusLayout(icon).width == StatusLayout.cat)
        icon.restoreBar()
        #expect(icon == MonitorPreferences())
        icon.panel = [.memory, .cpu, .memory]
        icon.bar = [.network, .network, .cpu]
        defaults.set(try JSONEncoder().encode(icon), forKey: MonitorPreferences.key)
        let restored = MonitorPreferences.load(defaults)
        #expect(restored.panel == [.memory, .cpu] && restored.bar == [.network, .cpu])

        let legacyJSON =
            #"{"enabled":true,"menuMode":"Codex 每周剩余","iconOnly":false,"compact":false,"bar":["network"],"panel":["cpu"]}"#
        let decodedLegacy = try JSONDecoder().decode(MonitorPreferences.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.menuMode == .account && decodedLegacy.activeMenuAccountID == "codex")

        let retiredJSON =
            #"{"enabled":true,"menuMode":"最低剩余额度","iconOnly":false,"compact":false,"bar":[],"panel":["cpu"]}"#
        let decodedRetired = try JSONDecoder().decode(MonitorPreferences.self, from: Data(retiredJSON.utf8))
        #expect(decodedRetired.menuMode == .off && decodedRetired.activeMenuAccountID == nil)

        var agy = MonitorPreferences()
        agy.setMenuAccount("agy")
        agy.showMenuIcon = true
        agy.menuSpacing = .relaxed
        let agyDecoded = try JSONDecoder().decode(MonitorPreferences.self, from: try JSONEncoder().encode(agy))
        #expect(agyDecoded.menuMode == .account && agyDecoded.activeMenuAccountID == "agy")
        #expect(agyDecoded.showMenuIcon && agyDecoded.menuSpacing == .relaxed)
        agy.restoreBar(defaultAccountID: "codex")
        #expect(!agy.showMenuIcon && agy.menuSpacing == .standard)
        agy.setMenuMode(.tokens)
        #expect(agy.activeMenuAccountID == nil)
        agy.setMenuAccount(nil)
        #expect(agy.menuMode == .off && agy.menuAccountID == nil)

        for tier in MenuSpacing.allCases {
            #expect(tier.iconGap < tier.pairGap && tier.pairGap < tier.sectionGap)
        }
    }

    @Test func missingMenuDataReclaimsSpaceWithoutStoppingSampling() {
        let settings = MonitorPreferences()
        var layout = StatusLayout(settings, available: 100, headline: StatusHeadline.none)
        #expect(layout.mode == .off && layout.metrics == [.network])
        #expect(layout.width + StatusLayout.padding == 99)
        let sample = SystemSample(time: 1, memory: 256)
        #expect(MenuReading(.network, sample: sample) == nil)
        #expect(settings.demand(detail: false, popover: false, asleep: false)?.seconds == 2)
        layout.metrics = layout.metrics.compactMap { MenuReading($0, sample: sample)?.id }
        #expect(layout.width == StatusLayout.cat)
        #expect(SystemMetric.allCases.compactMap { MenuReading($0, sample: sample)?.id } == [.memory])
        #expect(MenuReading(.network, sample: SystemSample(time: 2, upload: 0)) == nil)
        let zero = SystemSample(time: 3, cpu: 0, memory: 0, upload: 0, download: 0)
        #expect(SystemMetric.allCases.compactMap { MenuReading($0, sample: zero)?.id } == SystemMetric.allCases)
        #expect(MenuReading(.network, sample: SystemSample(time: 4, upload: 1, download: 2, offline: true)) == nil)
    }

    #if DEBUG
        @Test(arguments: [1, 2])
        func speedColumnSurvivesMissingSamplesAndInterfaceChanges(seconds: Int) {
            let monitor = SystemMonitor()
            func sample(_ time: Double, _ bytes: UInt64?, interface: UInt32 = 1) -> MenuReading? {
                var snapshot = CounterSnapshot(time: time)
                if let bytes {
                    snapshot.network =
                        interface == 0 ? [:] : [interface: .init(name: "en\(interface)", sent: bytes, received: bytes)]
                }
                monitor.previewCounter(snapshot, seconds: seconds)
                return MenuReading(.network, sample: monitor.statusSample, hasShownNetwork: monitor.hasShownNetwork)
            }
            #expect(sample(0, 100) == nil)
            #expect(sample(2, 300)?.id == .network)
            #expect(monitor.statusSample?.download == 100)
            #expect(sample(4, nil)?.id == .network)
            #expect(monitor.statusSample?.download == 100)
            #expect(monitor.history.last?.download == nil)
            #expect(sample(6, 700)?.id == .network)
            #expect(monitor.statusSample?.upload == 100)
            guard case .networkGap(.recovering) = sample(8, nil) else {
                Issue.record("Old speeds must expire without dropping the column")
                return
            }
            #expect(monitor.statusSample?.download == nil)
            guard case .networkGap(.offline) = sample(10, 0, interface: 0) else {
                Issue.record("Offline must have its own visual state")
                return
            }
            #expect(sample(12, 800, interface: 2)?.id == .network)
            #expect(monitor.statusSample?.download == nil)
            #expect(sample(14, 800, interface: 2)?.id == .network)
            #expect(monitor.statusSample?.download == 0)
            #expect(sample(16, 10, interface: 2)?.id == .network)
            #expect(monitor.statusSample?.download == nil)
            #expect(sample(18, 210, interface: 2)?.id == .network)
            #expect(monitor.statusSample?.download == 100)
            monitor.configure(SampleDemand(metrics: [.network], seconds: seconds))
            monitor.configure(nil)
            #expect(!monitor.hasShownNetwork && monitor.statusSample == nil)
        }
    #endif

    @Test func statusLayoutReservesStableSpaceAndAlwaysKeepsTheCat() {
        var preferences = MonitorPreferences()
        let normal = StatusLayout(preferences)
        #expect(normal.width + StatusLayout.padding == 164)
        #expect(normal.spacing == .standard && !normal.shortUnits && normal.mode == .account)
        #expect(normal.metrics == [.network])
        let compressed = StatusLayout(preferences, available: normal.width + StatusLayout.padding - 1)
        #expect(compressed.spacing == .compact && !compressed.shortUnits && compressed.metrics == [.network])
        let tighter = StatusLayout(preferences, available: compressed.width + StatusLayout.padding - 1)
        #expect(tighter.spacing == .compact && tighter.shortUnits && tighter.metrics == [.network])
        let narrow = StatusLayout(preferences, available: tighter.width + StatusLayout.padding - 1)
        #expect(narrow.metrics.isEmpty && narrow.mode == .account)
        let icon = StatusLayout(preferences, available: 10)
        #expect(icon.metrics.isEmpty && icon.mode == .off && icon.width == 20)
        preferences.bar = [.cpu, .network, .memory]
        let shortHeadline = StatusHeadline.text("50", width: 50)
        let wideHeadline = StatusHeadline.text("84", width: 84)
        #expect(StatusLayout(preferences, available: 135, headline: shortHeadline).metrics == [.cpu])
        #expect(StatusLayout(preferences, available: 162, headline: wideHeadline).metrics == [.cpu])
        #expect(StatusLayout(preferences, available: 135, headline: wideHeadline).metrics.isEmpty)

        var relaxed = MonitorPreferences()
        relaxed.menuSpacing = .relaxed
        let stacked = StatusHeadline.stacked(
            icon: .agy,
            top: StatusRow(label: "Gemini 5h", value: "52.3%"),
            bottom: StatusRow(label: "Gemini 周", value: "55.7%"),
            labelWidth: 50,
            valueWidth: 32)
        let relaxedLayout = StatusLayout(relaxed, headline: stacked)
        #expect(relaxedLayout.spacing == .relaxed)
        let squeezed = StatusLayout(
            relaxed, available: relaxedLayout.width + StatusLayout.padding - 1, headline: stacked)
        #expect(squeezed.spacing == .compact)
        #expect(squeezed.headlineWidth < relaxedLayout.headlineWidth)
    }

    @Test func transientScreenGeometryCannotHideReadingsOrStopSampling() {
        let settings = MonitorPreferences()
        let right = CGRect(x: -740, y: 968, width: 740, height: 32)
        let tight = CGRect(x: -738, y: 970, width: 28, height: 24)
        let space = StatusLayout.availableWidth(frame: tight, topRight: right)
        let reduced = StatusLayout(settings, available: space, headline: StatusHeadline.none)
        #expect(reduced.metrics.isEmpty && reduced.mode == .off)
        #expect(
            settings.demand(detail: false, popover: false, asleep: false)
                == SampleDemand(metrics: [.network], seconds: 2))
        #expect(StatusLayout.availableWidth(frame: tight, topRight: nil).isInfinite)
        for invalid in [
            CGRect.zero, CGRect(x: 20, y: 970, width: 80, height: 24),
            CGRect(x: -738, y: 0, width: 28, height: 24),
        ] {
            #expect(StatusLayout.availableWidth(frame: invalid, topRight: right).isInfinite)
        }
        let moved = CGRect(x: -500, y: 970, width: 28, height: 24)
        let restored = StatusLayout(settings, available: StatusLayout.availableWidth(frame: moved, topRight: right))
        #expect(restored == StatusLayout(settings))
    }

    @Test func demandStopsWhenHiddenDisabledOrAsleep() {
        var settings = MonitorPreferences()
        func demand(_ detail: Bool = false, _ popover: Bool = false, asleep: Bool = false) -> SampleDemand? {
            settings.demand(
                detail: detail, popover: popover, asleep: asleep)
        }
        #expect(demand() == SampleDemand(metrics: [.network], seconds: 2))
        #expect(demand(true) == SampleDemand(metrics: [.cpu, .memory, .network], seconds: 1))
        #expect(demand(false, true) == demand(true))
        #expect(demand(true, true, asleep: true) == nil)
        settings.bar = [.cpu, .memory]
        #expect(demand()?.seconds == 3)
        settings.bar = [.network]
        settings.panel = [.memory]
        #expect(demand(false, true) == SampleDemand(metrics: [.memory, .network], seconds: 1))
        settings.iconOnly = true
        #expect(demand() == nil)
        #expect(demand(false, true) == SampleDemand(metrics: [.memory], seconds: 1))
        settings.enabled = false
        #expect(demand(true, true) == nil)
    }

    @Test func stoppingTheRealMonitorDropsDelayedWork() async throws {
        let monitor = SystemMonitor()
        let demand = SampleDemand(metrics: [.cpu, .memory], seconds: 1)
        for _ in 0..<20 {
            monitor.configure(demand)
            monitor.configure(nil)
        }
        monitor.configure(demand)
        let deadline = ContinuousClock.now + .seconds(6)
        while monitor.latest?.cpu == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let reading = try #require(monitor.latest)
        #expect(reading.memory != nil && reading.cpu != nil)
        #expect(reading.upload == nil && reading.download == nil)
        #expect(monitor.history.count >= 2)
        let times = monitor.history.map(\.time)
        #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= 0.9 })
        monitor.configure(nil)
        let history = monitor.history
        try await Task.sleep(for: .milliseconds(1100))
        #expect(monitor.history == history && monitor.latest == nil)
        monitor.configure(demand)
        let resumed = ContinuousClock.now + .seconds(3)
        while monitor.latest == nil && ContinuousClock.now < resumed {
            try await Task.sleep(for: .milliseconds(30))
        }
        let first = try #require(monitor.latest)
        #expect(first.cpu == nil && first.memory != nil)
        monitor.configure(nil)
    }

    @Test func atMostOneMinuteOfReadingsIsKept() {
        #if DEBUG
            let monitor = SystemMonitor()
            monitor.preview((0...3_600).map { SystemSample(time: Double($0), cpu: 10) })
            #expect(monitor.history.first?.time == 3540 && monitor.history.last?.time == 3600)
            #expect(monitor.history.count == 61)
            monitor.preview((1...500).map { SystemSample(time: 3600 + Double($0) / 10, cpu: 20) })
            #expect(monitor.history.count == 64)
        #endif
    }
}

extension MonitorTests {
    @Test func steadyTransfersAverageTwoIntervalsWhileChangesInEitherDirectionPublishImmediately() throws {
        var speeds = StatusSpeeds()
        var previous: CounterSnapshot?
        func push(_ time: Double, _ sent: UInt64, _ received: UInt64) -> SystemSample? {
            let raw = CounterSnapshot(time: time, network: [1: .init(name: "Wi-Fi", sent: sent, received: received)])
            defer { previous = raw }
            return speeds.consume(raw, point: raw.sample(since: previous))
        }
        #expect(push(0, 0, 0)?.download == nil)
        #expect(push(2, 0, 400_000)?.download == 200_000)
        #expect(push(4, 100, 800_000) == nil)
        let steady = try #require(push(6.5, 450, 1_350_000))
        #expect(steady.upload == 100)
        #expect(steady.download == 950_000 / 4.5)
        #expect(push(8.5, 650, 1_750_000) == nil)
        let upload = try #require(push(10.5, 240_650, 2_150_000))
        #expect(upload.upload == 120_000 && upload.download == 200_000)
        #expect(push(12.5, 480_650, 2_550_000) == nil)
        #expect(push(14.5, 720_650, 8_550_000)?.download == 3_000_000)
        #expect(push(16.5, 720_650, 8_550_000)?.download == 0)
        #expect(push(18.5, 720_650, 8_614_000)?.download == 32_000)
        #expect(push(20.5, 720_650, 8_677_998)?.download == 31_999)
        let reset = push(22.5, 50, 10)
        #expect(reset != nil && reset?.upload == nil && reset?.download == nil)
    }

    @Test func quietStatusUpdatesUseRealElapsedTimeAndDoNotDelayABurst() {
        var speeds = StatusSpeeds()
        var previous: CounterSnapshot?
        func push(_ time: Double, _ received: UInt64) -> SystemSample? {
            let raw = CounterSnapshot(time: time, network: [1: .init(name: "Wi-Fi", sent: 100, received: received)])
            defer { previous = raw }
            return speeds.consume(raw, point: raw.sample(since: previous))
        }
        #expect(push(0, 50)?.download == nil)
        #expect(push(2, 150)?.download == 50)
        #expect(push(4, 390) == nil)
        #expect(push(6, 450) == nil)
        #expect(push(8, 800) == nil)
        #expect(push(10.5, 1000)?.download == 100)
        #expect(push(12.5, 1001) == nil)
        #expect(push(14.5, 401_001)?.download == 200_000)
        #expect(push(16.5, 401_001)?.download == 0)
        let reset = push(18.5, 0)
        #expect(reset != nil && reset?.download == nil)
    }
}
