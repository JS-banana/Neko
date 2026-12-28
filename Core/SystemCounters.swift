import Darwin
import Foundation
import SystemConfiguration

nonisolated enum SystemMetric: String, CaseIterable, Codable, Hashable, Sendable {
    case cpu, memory, network
}

nonisolated enum MemoryPressure: UInt32, Sendable {
    case normal = 1, warning = 2, critical = 4
}

nonisolated struct SystemSample: Sendable, Equatable {
    let time: Double
    var cpu: Double?
    var memory: UInt64?
    var pressure: MemoryPressure?
    var upload: Double?
    var download: Double?
    var networkName: String?
    var offline = false

    func memoryFraction(of total: UInt64) -> Double? {
        guard let memory, total > 0 else { return nil }
        return Double(memory) / Double(total)
    }
}

nonisolated struct CounterSnapshot: Sendable {
    struct Traffic: Sendable {
        let name: String
        let sent: UInt64
        let received: UInt64
    }

    let time: Double
    var cpu: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?
    var memory: UInt64?
    var pressure: MemoryPressure?
    // nil means not requested or unreadable. An empty set means no active physical link.
    var network: [UInt32: Traffic]?
    var networkChanged = false

    func sample(since previous: CounterSnapshot?) -> SystemSample {
        var sample = SystemSample(time: time, memory: memory, pressure: pressure)
        if let network {
            sample.offline = network.isEmpty
            sample.networkName = network.count > 1 ? L10n.text("多个接口") : network.values.first?.name
        }
        guard let previous else { return sample }
        let elapsed = time - previous.time
        guard elapsed.isFinite, elapsed > 0 else { return sample }

        if let cpu, let old = previous.cpu,
            cpu.user >= old.user, cpu.system >= old.system, cpu.idle >= old.idle, cpu.nice >= old.nice
        {
            let busy = Double(cpu.user - old.user) + Double(cpu.system - old.system) + Double(cpu.nice - old.nice)
            let total = busy + Double(cpu.idle - old.idle)
            if total > 0 { sample.cpu = busy * 100 / total }
        }

        guard !networkChanged, let network, !network.isEmpty, let prior = previous.network,
            network.keys == prior.keys
        else { return sample }
        // Subtract on each interface before summing so a rollback cannot hide behind traffic on another link.
        var sent = 0.0, received = 0.0
        for (index, current) in network {
            guard let old = prior[index], old.name == current.name, current.sent >= old.sent,
                current.received >= old.received
            else { return sample }
            sent += Double(current.sent - old.sent)
            received += Double(current.received - old.received)
        }
        sample.upload = sent / elapsed
        sample.download = received / elapsed
        return sample
    }
}

actor SystemCounters {
    // A minute of history must expire during sleep as well as while awake.
    private let origin = ContinuousClock.now
    private var interfaces: [UInt32: String]?
    private var retryInterfaces = false

    func read(_ metrics: Set<SystemMetric>, refreshInterfaces: Bool) -> CounterSnapshot {
        var snapshot = CounterSnapshot(time: origin.duration(to: .now) / .seconds(1))
        if metrics.contains(.network) {
            if interfaces == nil || refreshInterfaces || retryInterfaces {
                // Path updates can describe DNS/VPN changes on the same physical interfaces.
                if let links = Self.activeInterfaces() {
                    snapshot.networkChanged = interfaces != links
                    interfaces = links
                    retryInterfaces = false
                } else {
                    retryInterfaces = true
                }
            }
            if let interfaces, !retryInterfaces {
                snapshot.network = Self.traffic(on: interfaces)
                retryInterfaces = snapshot.network == nil
            }
        } else {
            interfaces = nil
            retryInterfaces = false
        }

        guard metrics.contains(.cpu) || metrics.contains(.memory) else { return snapshot }
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        if metrics.contains(.cpu) {
            var stats = host_cpu_load_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.size)
            let code = withUnsafeMutablePointer(to: &stats) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
                }
            }
            if code == KERN_SUCCESS, count == CPU_STATE_MAX { snapshot.cpu = stats.cpu_ticks }
        }
        if metrics.contains(.memory) {
            var stats = vm_statistics64_data_t()
            // HOST_VM_INFO64_REV1_COUNT includes all fields used here, even with a newer SDK on an older OS.
            let words = MemoryLayout<vm_statistics64_data_t>.offset(of: \.swapped_count)! / MemoryLayout<integer_t>.size
            var count = mach_msg_type_number_t(words)
            let code = withUnsafeMutablePointer(to: &stats) {
                $0.withMemoryRebound(to: integer_t.self, capacity: words) {
                    host_statistics64(host, HOST_VM_INFO64, $0, &count)
                }
            }
            if code == KERN_SUCCESS, count >= words {
                snapshot.memory = Self.usedMemory(stats, host: host)
            }
            // XNU returns Dispatch pressure levels. Unknown or unavailable levels carry no label.
            var pressure: UInt32 = 0, size = MemoryLayout<UInt32>.size
            if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) == 0,
                size == MemoryLayout<UInt32>.size
            {
                snapshot.pressure = MemoryPressure(rawValue: pressure)
            }
        }
        return snapshot
    }

    nonisolated static func usedMemory(_ stats: vm_statistics64_data_t, host: host_t) -> UInt64? {
        // Mach reports host pages. Rosetta can expose a smaller process page size.
        var pageSize = vm_size_t()
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        let app = max(0, Int64(stats.internal_page_count) - Int64(stats.purgeable_count))
        let pages = UInt64(app) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return pages * UInt64(pageSize)
    }

    nonisolated static func medium(bsdName: String, type: String) -> String? {
        let suffix = bsdName.dropFirst(2)
        guard bsdName.hasPrefix("en"), !suffix.isEmpty, suffix.allSatisfy(\.isNumber) else { return nil }
        if type == kSCNetworkInterfaceTypeIEEE80211 as String { return "Wi-Fi" }
        if type == kSCNetworkInterfaceTypeEthernet as String { return L10n.text("以太网") }
        return nil
    }

    private static func activeInterfaces() -> [UInt32: String]? {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        var links: [UInt32: String] = [:]
        for interface in all {
            guard SCNetworkInterfaceGetInterface(interface) == nil,
                let name = SCNetworkInterfaceGetBSDName(interface) as String?,
                let type = SCNetworkInterfaceGetInterfaceType(interface) as String?,
                let medium = medium(bsdName: name, type: type)
            else { continue }
            // IFF_RUNNING alone remains set on unplugged adapters.
            let key = SCDynamicStoreKeyCreateNetworkInterfaceEntity(
                nil, kSCDynamicStoreDomainState, name as CFString, kSCEntNetLink)
            let link = SCDynamicStoreCopyValue(nil, key) as? [String: Any]
            guard link?[kSCPropNetLinkActive as String] as? Bool == true else { continue }
            let index = if_nametoindex(name)
            if index != 0 { links[index] = medium }
        }
        return links
    }

    private static func traffic(on links: [UInt32: String]) -> [UInt32: CounterSnapshot.Traffic]? {
        var network: [UInt32: CounterSnapshot.Traffic] = [:]
        for (index, name) in links {
            var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
            var stats = ifmibdata()
            var size = MemoryLayout<ifmibdata>.size
            guard sysctl(&mib, 6, &stats, &size, nil, 0) == 0, size == MemoryLayout<ifmibdata>.size,
                stats.ifmd_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING)
            else { return nil }
            let bytes = stats.ifmd_data
            network[index] = .init(name: name, sent: bytes.ifi_obytes, received: bytes.ifi_ibytes)
        }
        return network
    }
}
