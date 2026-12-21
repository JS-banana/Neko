import Foundation
import Network
import Observation

@MainActor @Observable
final class SystemMonitor {
    private(set) var latest: SystemSample?
    private(set) var history: [SystemSample] = []
    @ObservationIgnored private(set) var demand: SampleDemand?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var path: NWPathMonitor?
    @ObservationIgnored private var refreshInterfaces = false
    @ObservationIgnored private var firstPath = true
    @ObservationIgnored private var previous: CounterSnapshot?
    @ObservationIgnored private var speeds = StatusSpeeds()
    @ObservationIgnored private var networkDisplay = NetworkDisplay()
    private(set) var statusSample: SystemSample?
    private(set) var hasShownNetwork = false
    @ObservationIgnored var onSample: (() -> Void)?
    private let counters = SystemCounters()
    let totalMemory: UInt64

    init(totalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.totalMemory = totalMemory
    }

    func configure(_ next: SampleDemand?) {
        guard demand != next else { return }
        task?.cancel()
        task = nil
        demand = next
        speeds = StatusSpeeds()
        if next?.metrics.contains(.network) != true {
            networkDisplay = NetworkDisplay()
            hasShownNetwork = false
            path?.cancel()
            path = nil
        }
        guard let next else {
            previous = nil
            latest = nil
            statusSample = nil
            onSample?()
            return
        }
        if next.metrics.contains(.network), path == nil {
            refreshInterfaces = true
            firstPath = true
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self, weak monitor] _ in
                Task { @MainActor in
                    guard let self, self.path === monitor else { return }
                    if self.firstPath { self.firstPath = false; return }
                    self.refreshInterfaces = true
                }
            }
            path = monitor
            monitor.start(queue: .global(qos: .utility))
        }
        let source = counters
        task = Task { [weak self] in
            while !Task.isCancelled {
                let refresh = self?.refreshInterfaces == true
                self?.refreshInterfaces = false
                let snapshot = await source.read(next.metrics, refreshInterfaces: refresh)
                guard !Task.isCancelled else { return }
                guard self != nil else { return }
                self?.consume(snapshot, demand: next)
                do {
                    try await Task.sleep(for: .seconds(next.seconds), tolerance: .milliseconds(75))
                } catch { return }
            }
        }
    }

    private func consume(_ snapshot: CounterSnapshot, demand: SampleDemand) {
        if let previous, snapshot.time - previous.time > Double(demand.seconds) * 2.5 { self.previous = nil }
        let point = snapshot.sample(since: previous)
        if previous == nil, let last = history.last, last.time < point.time {
            history.append(SystemSample(time: last.time.nextUp))
        }
        previous = snapshot
        append(point)
        let reading = demand.metrics.contains(.network) ? networkDisplay.reading(point, snapshot: snapshot) : point
        if demand.seconds == 2 && demand.metrics == [.network] {
            guard let value = speeds.consume(snapshot, point: point) else { return }
            // Keep the actual displayed average through a missed sample.
            if value.download == nil, reading.download != nil { return }
            publish(value)
        } else {
            publish(reading)
        }
    }

    private func publish(_ reading: SystemSample) {
        if !hasShownNetwork, reading.upload != nil, reading.download != nil, !reading.offline {
            hasShownNetwork = true
        }
        statusSample = reading
        onSample?()
    }

    private func append(_ point: SystemSample) {
        history.removeAll { $0.time < point.time - 60 }
        if history.count >= 64 { history.removeFirst(history.count - 63) }
        history.append(point)
        latest = point
    }

    #if DEBUG
        func preview(_ points: [SystemSample]) {
            guard demand == nil else { return }
            for point in points { append(point) }
            if let latest { publish(latest) }
        }

        func previewCounter(_ snapshot: CounterSnapshot, seconds: Int) {
            guard demand == nil else { return }
            consume(snapshot, demand: SampleDemand(metrics: [.network], seconds: seconds))
        }
    #endif
}

// Both menu surfaces bridge brief failures. History always keeps the raw gap.
nonisolated struct NetworkDisplay {
    private var valid: (CounterSnapshot, SystemSample)?

    mutating func reading(_ point: SystemSample, snapshot: CounterSnapshot) -> SystemSample {
        if point.upload != nil, point.download != nil {
            valid = (snapshot, point)
            return point
        }
        guard let (last, reading) = valid else { return point }
        guard !snapshot.networkChanged, !point.offline, point.time - last.time <= 4.5,
            snapshot.network == nil || snapshot.sample(since: last).download != nil
        else {
            valid = nil
            return point
        }
        var value = point
        value.upload = reading.upload
        value.download = reading.download
        return value
    }
}

// Repainting the status item also rebuilds AppKit's secondary menu bar images.
// Keep sampling every two seconds. Smooth small fluctuations using actual byte
// deltas, but show a new baseline, a burst or a change of direction immediately.
nonisolated struct StatusSpeeds {
    private var baseline: CounterSnapshot?
    private var displayed: SystemSample?

    mutating func consume(_ snapshot: CounterSnapshot, point: SystemSample) -> SystemSample? {
        func stable(_ speed: Double, since previous: Double?) -> Bool {
            guard let previous else { return false }
            if speed < 32_000 || previous < 32_000 { return speed < 32_000 && previous < 32_000 }
            return abs(speed - previous) <= previous * 0.15
        }
        var value = point
        if let baseline, let displayed, let up = point.upload, let down = point.download,
            stable(up, since: displayed.upload), stable(down, since: displayed.download)
        {
            let interval: Double = max(up, down) < 32_000 ? 8 : 4
            guard snapshot.time - baseline.time >= interval else { return nil }
            value = snapshot.sample(since: baseline)
        }
        baseline = snapshot
        displayed = value
        return value
    }
}
