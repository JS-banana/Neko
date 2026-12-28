import Darwin
import Foundation
import Testing

struct SystemCounterTests {
    @Test func firstSampleAndInvalidTimeDoNotInventDeltas() {
        let first = CounterSnapshot(
            time: 12, cpu: (4, 3, 2, 1), memory: 4096, pressure: .warning,
            network: [1: .init(name: "Wi-Fi", sent: 12, received: 42)])
        let sample = first.sample(since: nil)
        #expect(sample == SystemSample(time: 12, memory: 4096, pressure: .warning, networkName: "Wi-Fi"))
        for time in [12.0, 13.0, .nan, -.infinity] {
            let prior = CounterSnapshot(time: time, cpu: (0, 0, 0, 0), network: first.network)
            #expect(first.sample(since: prior) == sample)
        }
        let inactive = CounterSnapshot(time: 15)
        #expect(inactive.sample(since: first) == SystemSample(time: 15))
        #expect(first.sample(since: CounterSnapshot(time: 10)) == sample)
    }

    @Test func cpuCountsNonIdleTicksAndResetsOnAnyRollback() {
        let old = CounterSnapshot(time: 1, cpu: (1, 2, 3, 4))
        var next = CounterSnapshot(time: 2, cpu: (11, 7, 73, 19))
        #expect(next.sample(since: old).cpu == 30)
        next.cpu = (1, 2, 4, 4)
        #expect(next.sample(since: old).cpu == 0)
        next.cpu = (.max, .max, 3, .max)
        #expect(next.sample(since: old).cpu == 100)
        next.cpu = (1, 2, 3, 4)
        #expect(next.sample(since: old).cpu == nil)
        next.cpu = (90, 1, 23, 4)
        #expect(next.sample(since: old).cpu == nil)
    }

    @Test func memoryPlotUsesNumericBytes() {
        let point = SystemSample(time: 1, memory: 21 * 1_073_741_824)
        #expect(point.memoryFraction(of: 36 * 1_073_741_824) == 21.0 / 36)
        #expect(point.memoryFraction(of: 0) == nil)
        #expect(SystemSample(time: 2).memoryFraction(of: 100) == nil)
    }

    @Test func memoryUsesPhysicalCompressorPagesAndExcludesFileCache() throws {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var pageSize = vm_size_t()
        try #require(host_page_size(host, &pageSize) == KERN_SUCCESS && pageSize > 0)
        var stats = vm_statistics64_data_t()
        stats.internal_page_count = 60
        stats.purgeable_count = 10
        stats.external_page_count = 100
        stats.wire_count = 20
        stats.compressor_page_count = 5
        stats.total_uncompressed_pages_in_compressor = 200
        #expect(SystemCounters.usedMemory(stats, host: host) == 75 * UInt64(pageSize))
        stats.purgeable_count = 61
        #expect(SystemCounters.usedMemory(stats, host: host) == 25 * UInt64(pageSize))
        #expect([1, 2, 4].compactMap(MemoryPressure.init(rawValue:)) == [.normal, .warning, .critical])
        #expect(MemoryPressure(rawValue: 0) == nil)
        #expect(MemoryPressure(rawValue: 3) == nil)
    }

    @Test func onlyPhysicalWiFiAndEthernetContributeTraffic() {
        #expect(SystemCounters.medium(bsdName: "en0", type: "IEEE80211") == "Wi-Fi")
        L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) {
            #expect(SystemCounters.medium(bsdName: "en12", type: "Ethernet") == "以太网")
        }
        L10n.$testLocale.withValue(Locale(identifier: "en")) {
            #expect(SystemCounters.medium(bsdName: "en12", type: "Ethernet") == "Ethernet")
        }
        for name in ["lo0", "utun1", "bridge0", "awdl0", "llw0", "vlan0", "en", "en+1", "en0.2"] {
            #expect(SystemCounters.medium(bsdName: name, type: "Ethernet") == nil)
        }
        #expect(SystemCounters.medium(bsdName: "en1", type: "PPP") == nil)
    }

    @Test func networkRatesUsePerLink64BitDeltasAndActualElapsedTime() {
        let old = CounterSnapshot(
            time: 20,
            network: [
                1: .init(name: "Wi-Fi", sent: .max - 300, received: 4_294_967_295),
                2: .init(name: "以太网", sent: 120, received: 400),
            ])
        var next = CounterSnapshot(
            time: 22.5,
            network: [
                1: .init(name: "Wi-Fi", sent: .max - 100, received: 4_294_967_795),
                2: .init(name: "以太网", sent: 170, received: 1400),
            ])
        let rates = L10n.$testLocale.withValue(Locale(identifier: "zh-Hans")) { next.sample(since: old) }
        #expect(rates.upload == 100)
        #expect(rates.download == 600)
        #expect(rates.networkName == "多个接口")
        let englishRates = L10n.$testLocale.withValue(Locale(identifier: "en")) { next.sample(since: old) }
        #expect(englishRates.networkName == "Multiple Interfaces")
        next.network?[2] = .init(name: "以太网", sent: 119, received: 1400)
        #expect(next.sample(since: old).upload == nil)
        #expect(next.sample(since: old).download == nil)
        next.network = old.network
        #expect(next.sample(since: old).download == 0)
        #expect(next.sample(since: old).upload == 0)
    }

    @Test func switchingLinksOrReconnectingStartsANewBaseline() {
        let old = CounterSnapshot(time: 1, network: [1: .init(name: "Wi-Fi", sent: 5, received: 10)])
        let offline = CounterSnapshot(time: 2, network: [:])
        #expect(offline.sample(since: old) == SystemSample(time: 2, offline: true))
        var next = CounterSnapshot(time: 3, network: [2: .init(name: "Wi-Fi", sent: 15, received: 20)])
        #expect(next.sample(since: offline).upload == nil)
        #expect(next.sample(since: old).download == nil)
        next.network = old.network
        next.networkChanged = true
        #expect(next.sample(since: old).upload == nil)
        let resumed = CounterSnapshot(time: 4, network: [1: .init(name: "Wi-Fi", sent: 15, received: 20)])
        #expect(resumed.sample(since: next).upload == 10)
    }

    @Test func menuSpeedBridgesOnlyBriefGapsOnTheSameLink() throws {
        var display = NetworkDisplay()
        let first = CounterSnapshot(time: 1, network: [1: .init(name: "Wi-Fi", sent: 100, received: 200)])
        let live = CounterSnapshot(time: 3, network: [1: .init(name: "Wi-Fi", sent: 160, received: 300)])
        let point = live.sample(since: first)
        #expect(display.reading(point, snapshot: live).download == 50)
        let bad = CounterSnapshot(time: 5)
        #expect(display.reading(bad.sample(since: live), snapshot: bad).download == 50)
        let stalled = CounterSnapshot(time: 8)
        #expect(display.reading(stalled.sample(since: bad), snapshot: stalled).download == nil)
        for next in [
            CounterSnapshot(time: 5, network: [:]),
            CounterSnapshot(time: 5, network: [1: .init(name: "Wi-Fi", sent: 0, received: 0)]),
            CounterSnapshot(time: 5, network: [2: .init(name: "以太网", sent: 180, received: 350)]),
            CounterSnapshot(time: 5, network: live.network, networkChanged: true),
        ] {
            _ = display.reading(point, snapshot: live)
            #expect(display.reading(next.sample(since: live), snapshot: next).download == nil)
        }
    }

    @Test func realHostReadsOnlyRequestedCounters() async throws {
        let counters = SystemCounters()
        let network = await counters.read([.network], refreshInterfaces: true)
        let rechecked = await counters.read([.network], refreshInterfaces: true)
        if let a = network.network, let b = rechecked.network, a.mapValues(\.name) == b.mapValues(\.name) {
            #expect(!rechecked.networkChanged)
        }
        #expect(network.cpu == nil && network.memory == nil && network.pressure == nil)
        #expect(network.time.isFinite && network.time > 0)
        let memory = await counters.read([.memory], refreshInterfaces: false)
        let used = try #require(memory.memory)
        #expect(used > 0 && used <= ProcessInfo.processInfo.physicalMemory)
        #expect(memory.network == nil && memory.cpu == nil)
        let cpu = await counters.read([.cpu], refreshInterfaces: false)
        #expect(cpu.cpu != nil)
        #expect(cpu.network == nil && cpu.memory == nil && cpu.pressure == nil)
        let next = await counters.read([.network], refreshInterfaces: false)
        #expect(next.networkChanged)
        #expect(next.sample(since: network).download == nil)
    }
}
