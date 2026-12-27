import AppKit
import SwiftUI

extension Format {
    static func speed(_ bytes: Double, short: Bool = false) -> String {
        let units = short ? ["B/s", "K/s", "M/s", "G/s", "T/s"] : ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var amount = bytes
        var index = 0
        while amount >= 999.5 && index < units.count - 1 {
            amount /= 1000
            index += 1
        }
        let digits = index == 0 || amount >= 100 ? 0 : 1
        return amount.formatted(.number.locale(L10n.locale).precision(.fractionLength(0...digits)))
            + (short ? "" : " ") + units[index]
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        (Double(bytes) / 1_073_741_824).formatted(.number.locale(L10n.locale).precision(.fractionLength(0...1)))
    }

    static func pressure(_ value: MemoryPressure) -> String {
        switch value {
        case .normal: L10n.text("压力正常")
        case .warning: L10n.text("压力较高")
        case .critical: L10n.text("压力很高")
        }
    }
}

extension NetworkGap {
    var symbol: String { self == .offline ? "network.slash" : "arrow.triangle.2.circlepath" }
}

extension Connection {
    func menuHeadline(at now: Date, showIcon: Bool) -> StatusHeadline {
        guard let quota = statusQuota(at: now) else { return .none }
        let icon: StatusIcon? = showIcon ? menuIcon : nil
        func width(_ text: String, font: NSFont) -> CGFloat {
            ceil(text.size(withAttributes: [.font: font]).width)
        }
        func singleRow(label: String, value: String) -> StatusHeadline {
            let phrase = label.isEmpty ? value : "\(label) \(value)"
            return .single(
                icon: icon,
                row: StatusRow(label: label, value: value),
                textWidth: width(phrase, font: StatusArtwork.primaryFont))
        }
        func stackedRows(top: StatusRow, bottom: StatusRow) -> StatusHeadline {
            let labelWidth = max(
                width(top.label, font: StatusArtwork.compactFont),
                width(bottom.label, font: StatusArtwork.compactFont))
            let valueWidth = max(
                width(top.value, font: StatusArtwork.compactFont),
                width(bottom.value, font: StatusArtwork.compactFont))
            return .stacked(
                icon: icon, top: top, bottom: bottom,
                labelWidth: labelWidth, valueWidth: valueWidth)
        }
        let windows = menuWindows(at: now)
        if windows.isEmpty && options.menuPeriods != nil { return .none }
        if windows.count == 1, let first = windows.first {
            return singleRow(
                label: Self.shortMenuLabel(first.name),
                value: Format.percent(first.remaining / 100))
        }
        if windows.count >= 2 {
            let first = windows[0], second = windows[1]
            return stackedRows(
                top: StatusRow(
                    label: Self.shortMenuLabel(first.name),
                    value: Format.percent(first.remaining / 100)),
                bottom: StatusRow(
                    label: Self.shortMenuLabel(second.name),
                    value: Format.percent(second.remaining / 100)))
        }
        let allowances = quota.activeAllowances(at: now)
        if allowances.count == 1, let first = allowances.first {
            return singleRow(
                label: Self.shortMenuLabel(first.name),
                value: first.remaining.formatted())
        }
        if allowances.count >= 2 {
            let first = allowances[0], second = allowances[1]
            return stackedRows(
                top: StatusRow(
                    label: Self.shortMenuLabel(first.name),
                    value: first.remaining.formatted()),
                bottom: StatusRow(
                    label: Self.shortMenuLabel(second.name),
                    value: second.remaining.formatted()))
        }
        if quota.balances.count == 1, let balance = quota.balances.first {
            return singleRow(label: "", value: Format.money(balance.total, balance.currency))
        }
        if quota.balances.count >= 2 {
            let first = quota.balances[0], second = quota.balances[1]
            return stackedRows(
                top: StatusRow(label: first.currency, value: Format.money(first.total, first.currency)),
                bottom: StatusRow(label: second.currency, value: Format.money(second.total, second.currency)))
        }
        if let label = quota.balanceLabel, !label.isEmpty {
            return singleRow(label: "", value: String(label.prefix(12)))
        }
        return .none
    }
}

struct CatPose: Equatable, Sendable {
    var blink: CGFloat = 0
    var happy = false
    var gazeX: CGFloat = 0
    var gazeY: CGFloat = 0
    var earTwitch: CGFloat = 0
    var squint: CGFloat = 0

    static let neutral = Self()
}

// Event-driven cat gestures with zero idle timers or background wakeups.
@MainActor
final class CatAnimator {
    private(set) var pose = CatPose.neutral {
        didSet { if pose != oldValue { onChange(pose) } }
    }
    var onChange: (CatPose) -> Void = { _ in }

    private var popoverOpen = false
    private var loading = false
    private var alert = false
    private var asleep = false
    private var loadingTask: Task<Void, Never>?
    private var gestureTask: Task<Void, Never>?
    private var lastGlance = ContinuousClock.now - .seconds(10)
    private var lastHover = ContinuousClock.now - .seconds(10)

    private var reducedMotion: Bool {
        Layout.previewReducedMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var staticPreview: Bool {
        #if DEBUG
            guard let env = ProcessInfo.processInfo.environment["NEKO_PREVIEWS"] else { return false }
            return env != "interactive" && ProcessInfo.processInfo.environment["NEKO_MOTION"] == nil
                && ProcessInfo.processInfo.environment["NEKO_MEASURE"] == nil
        #else
            return false
        #endif
    }

    private var basePose: CatPose {
        if asleep { return .neutral }
        if popoverOpen { return CatPose(gazeX: 0.35, gazeY: 0.9) }
        if alert { return CatPose(gazeX: 0.65, gazeY: 0.1, squint: 0.22) }
        return .neutral
    }

    func setPopoverOpen(_ open: Bool) {
        guard popoverOpen != open else { return }
        popoverOpen = open
        gestureTask?.cancel()
        gestureTask = nil
        if asleep || reducedMotion {
            pose = basePose
            return
        }
        let target = basePose
        let fromX = pose.gazeX
        let fromY = pose.gazeY
        let fromSquint = pose.squint
        let fromEar = pose.earTwitch
        gestureTask = Task { [weak self] in
            let start = ContinuousClock.now
            let frames: [(CGFloat, CGFloat)] = [
                (0.18, 0.12), (0.52, 0.28), (0.88, 0.48), (1.0, 0.65),
                (0.95, 0.80), (0.64, 0.92), (0.30, 1.0), (0.10, 1.0), (0.0, 1.0),
            ]
            for (index, pair) in frames.enumerated() {
                try? await Task.sleep(until: start + Layout.blink * index / (frames.count - 1), clock: .continuous)
                guard let self, !Task.isCancelled else { return }
                if self.reducedMotion {
                    self.pose = self.basePose
                    self.gestureTask = nil
                    return
                }
                let (blink, progress) = pair
                self.pose = CatPose(
                    blink: blink,
                    happy: false,
                    gazeX: fromX + (target.gazeX - fromX) * progress,
                    gazeY: fromY + (target.gazeY - fromY) * progress,
                    earTwitch: fromEar * (1 - progress),
                    squint: fromSquint + (target.squint - fromSquint) * progress)
            }
            self?.pose = self?.basePose ?? .neutral
            self?.gestureTask = nil
        }
    }

    func setLoading(_ value: Bool) {
        guard loading != value else { return }
        loading = value
        if !value {
            loadingTask?.cancel()
            loadingTask = nil
            if gestureTask == nil { pose = basePose }
            return
        }
        startLoadingIfNeeded()
    }

    private func startLoadingIfNeeded() {
        guard loading, !asleep, !reducedMotion, loadingTask == nil else {
            if loading && (asleep || reducedMotion) { pose = basePose }
            return
        }
        loadingTask = Task { [weak self] in
            try? await Task.sleep(for: Layout.loadingDelay)
            var step = 0
            while let self, !Task.isCancelled, self.loading, !self.asleep {
                if self.reducedMotion {
                    self.pose = self.basePose
                    self.loadingTask = nil
                    return
                }
                if self.gestureTask == nil {
                    let phase = Double(step) * 0.24
                    let sweep = CGFloat(0.5 - 0.5 * cos(phase))
                    let cycle = Int(phase / (2 * .pi))
                    let remainder = phase.truncatingRemainder(dividingBy: 2 * .pi)
                    let twitch: CGFloat =
                        (cycle % 2 == 1 && remainder < 0.72) ? sin(CGFloat(remainder / 0.72 * .pi)) : 0
                    self.pose = CatPose(
                        blink: 0,
                        happy: false,
                        gazeX: sweep,
                        gazeY: self.popoverOpen ? 0.55 : 0.0,
                        earTwitch: twitch * 0.7,
                        squint: self.alert ? 0.14 : 0)
                }
                step += 1
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.loadingTask = nil
            if let self, self.gestureTask == nil { self.pose = self.basePose }
        }
    }

    func setAlert(_ value: Bool) {
        guard alert != value else { return }
        alert = value
        if asleep || reducedMotion {
            pose = basePose
            return
        }
        guard gestureTask == nil, !popoverOpen, !loading else {
            if !loading && gestureTask == nil { pose = basePose }
            return
        }
        let target = basePose
        if value {
            playSteps(
                [
                    (50, CatPose(gazeX: 0.45, gazeY: 0.08, earTwitch: 0.9, squint: 0.10)),
                    (60, CatPose(gazeX: 0.60, gazeY: 0.10, earTwitch: 0.2, squint: 0.16)),
                    (55, CatPose(gazeX: 0.65, gazeY: 0.10, earTwitch: 0.85, squint: 0.22)),
                    (65, CatPose(gazeX: 0.65, gazeY: 0.10, earTwitch: 0.30, squint: 0.22)),
                    (80, target),
                ])
        } else {
            playSteps(
                [
                    (55, CatPose(blink: 0.45, gazeX: 0.35, gazeY: 0.06, squint: 0.12)),
                    (65, CatPose(blink: 0.95, gazeX: 0.18, gazeY: 0.02)),
                    (60, CatPose(blink: 0.38, gazeX: 0.05)),
                    (60, target),
                ])
        }
    }

    func setAsleep(_ value: Bool) {
        guard asleep != value else { return }
        asleep = value
        if value {
            stop()
            pose = .neutral
            return
        }
        if loading { startLoadingIfNeeded() }
        guard !reducedMotion else {
            pose = basePose
            return
        }
        let target = basePose
        gestureTask?.cancel()
        gestureTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(240))
            guard let self, !Task.isCancelled, !self.asleep else { return }
            if self.reducedMotion {
                self.pose = self.basePose
                self.gestureTask = nil
                return
            }
            let frames: [(Int, CatPose)] = [
                (45, CatPose(blink: 0.35, gazeX: target.gazeX * 0.5, earTwitch: 0.25)),
                (65, CatPose(blink: 1.0, gazeX: target.gazeX * 0.5, earTwitch: 0.75)),
                (65, CatPose(blink: 0.85, gazeX: target.gazeX, earTwitch: 0.55)),
                (60, CatPose(blink: 0.30, gazeX: target.gazeX, earTwitch: 0.22)),
                (65, target),
            ]
            for (ms, frame) in frames {
                self.pose = frame
                try? await Task.sleep(for: .milliseconds(ms))
                guard !Task.isCancelled, !self.asleep else { return }
            }
            self.pose = self.basePose
            self.gestureTask = nil
        }
    }

    func readingUpdated() {
        guard !asleep, !popoverOpen, !loading, !reducedMotion, !staticPreview, gestureTask == nil else { return }
        let now = ContinuousClock.now
        guard now - lastGlance >= .seconds(3) else { return }
        lastGlance = now
        let target = basePose
        playSteps(
            [
                (55, CatPose(gazeX: 0.55, gazeY: 0.04, earTwitch: 0.85, squint: target.squint)),
                (140, CatPose(gazeX: 0.95, gazeY: 0.05, earTwitch: 0.45, squint: target.squint)),
                (85, CatPose(gazeX: 0.60, gazeY: 0.04, earTwitch: 0.15, squint: target.squint)),
                (80, target),
            ])
    }

    func refreshSucceeded() {
        guard !asleep, !reducedMotion else { return }
        let target = basePose
        playSteps(
            [
                (40, CatPose(blink: 0.38, happy: true, gazeX: target.gazeX, gazeY: target.gazeY, earTwitch: 0.25)),
                (55, CatPose(blink: 0.92, happy: true, gazeX: target.gazeX, gazeY: target.gazeY, earTwitch: 0.65)),
                (95, CatPose(blink: 1.0, happy: true, gazeX: target.gazeX, gazeY: target.gazeY, earTwitch: 0.45)),
                (50, CatPose(blink: 0.42, happy: true, gazeX: target.gazeX, gazeY: target.gazeY, earTwitch: 0.15)),
                (40, target),
            ])
    }

    func hoverEntered() {
        guard !asleep, !popoverOpen, !loading, !reducedMotion, !staticPreview, gestureTask == nil else { return }
        let now = ContinuousClock.now
        guard now - lastHover >= .seconds(6) else { return }
        lastHover = now
        let target = basePose
        playSteps(
            [
                (50, CatPose(gazeX: 0.45, earTwitch: 0.9, squint: target.squint)),
                (110, CatPose(gazeX: 0.72, gazeY: -0.15, earTwitch: 0.35, squint: target.squint)),
                (70, CatPose(gazeX: 0.30, earTwitch: 0.65, squint: target.squint)),
                (70, target),
            ])
    }

    func stop() {
        loadingTask?.cancel()
        loadingTask = nil
        gestureTask?.cancel()
        gestureTask = nil
    }

    private func playSteps(_ steps: [(Int, CatPose)]) {
        gestureTask?.cancel()
        gestureTask = Task { [weak self] in
            for (ms, frame) in steps {
                guard let self, !Task.isCancelled, !self.asleep else { return }
                if self.reducedMotion {
                    self.pose = self.basePose
                    self.gestureTask = nil
                    return
                }
                self.pose = frame
                try? await Task.sleep(for: .milliseconds(ms))
            }
            guard let self, !Task.isCancelled else { return }
            self.pose = self.basePose
            self.gestureTask = nil
        }
    }
}

// The button owns one template image. macOS supplies the foreground for
// every menu bar appearance, including the pressed and high-contrast states.
struct StatusArtwork: Equatable {
    let layout: StatusLayout
    let headline: StatusHeadline
    enum Line: Equatable {
        case values(String, String)
        case gap(NetworkGap)

        var description: String {
            switch self {
            case .values(let first, let second): first + " " + second
            case .gap(let state): state.title
            }
        }
    }
    let lines: [Line]
    let pose: CatPose
    let loading: Bool

    init(
        layout: StatusLayout, headline: StatusHeadline, sample: SystemSample?, hasShownNetwork: Bool,
        pose: CatPose = .neutral, loading: Bool = false
    ) {
        let readings = layout.metrics.compactMap { MenuReading($0, sample: sample, hasShownNetwork: hasShownNetwork) }
        var visible = layout
        visible.metrics = readings.map(\.id)
        self.layout = visible
        self.headline = layout.mode == .off ? .none : headline
        self.pose = pose
        self.loading = loading
        lines = readings.map { reading in
            switch reading {
            case .cpu(let cpu):
                return .values("CPU", Format.percent(cpu / 100))
            case .memory(let used, _):
                return .values(L10n.isChinese ? "内存" : "RAM", Format.gigabytes(used) + " GB")
            case .network(let up, let down):
                return .values(
                    "↑ " + Format.speed(up, short: layout.shortUnits),
                    "↓ " + Format.speed(down, short: layout.shortUnits))
            case .networkGap(let state):
                return .gap(state)
            }
        }
    }

    var description: String {
        L10n.joinClauses(["Neko", loading ? L10n.text("正在加载") : "", headline.description] + lines.map(\.description))
            .replacingOccurrences(of: "↑", with: L10n.text("上传"))
            .replacingOccurrences(of: "↓", with: L10n.text("下载"))
    }

    static let primaryFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
    static let compactFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)

    private static func iconImage(_ icon: StatusIcon) -> NSImage? {
        switch icon {
        case .codex: NSImage(resource: .codex)
        case .claude: NSImage(resource: .claudeCode)
        case .agy: NSImage(resource: .antigravity)
        case .deepSeek: NSImage(resource: .deepSeek)
        case .zhipu: NSImage(resource: .zhipu)
        case .api: NSImage(systemSymbolName: "key.horizontal", accessibilityDescription: nil)
        }
    }

    func image(reusing current: NSImage? = nil) -> NSImage {
        let width = layout.width
        let size = NSSize(width: width, height: 22)
        // Keep the native status button's image and intrinsic size stable.
        // Only the pixels change, so a network tick need not lay out the menu.
        let result: NSImage
        let bitmap: NSBitmapImageRep
        if let current, current.size == size, let rep = current.representations.first as? NSBitmapImageRep,
            rep.pixelsWide == Int(width * 2), rep.pixelsHigh == 44
        {
            result = current
            bitmap = rep
        } else {
            guard
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: 44,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 32)
            else { return NSImage(resource: .nekoCat) }
            bitmap = rep
            bitmap.size = size
            result = NSImage(size: size)
            result.addRepresentation(rep)
            result.isTemplate = true
        }
        guard let pixels = bitmap.bitmapData,
            let context = CGContext(
                data: pixels, width: bitmap.pixelsWide, height: bitmap.pixelsHigh,
                bitsPerComponent: 8, bytesPerRow: bitmap.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return NSImage(resource: .nekoCat) }
        context.clear(CGRect(x: 0, y: 0, width: width * 2, height: 44))
        context.translateBy(x: 0, y: 44)
        context.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        Self.drawCat(in: context, pose: pose)
        var x = StatusLayout.cat
        func string(_ text: String, _ face: NSFont, at originX: CGFloat, center: CGFloat, box: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: NSColor.black]
            let size = text.size(withAttributes: attributes)
            let scale = min(1, box / max(1, size.width))
            context.saveGState()
            context.translateBy(x: originX, y: center - size.height * scale / 2)
            context.scaleBy(x: scale, y: scale)
            text.draw(at: .zero, withAttributes: attributes)
            context.restoreGState()
        }
        func drawIcon(_ icon: StatusIcon, at originX: CGFloat) {
            guard let img = Self.iconImage(icon) else { return }
            let box = StatusLayout.providerIcon
            let sourceSize = img.size
            let aspect = sourceSize.width > 0 && sourceSize.height > 0 ? sourceSize.width / sourceSize.height : 1
            let drawW = aspect >= 1 ? box : box * aspect
            let drawH = aspect >= 1 ? box / aspect : box
            img.draw(
                in: NSRect(x: originX + (box - drawW) / 2, y: (22 - drawH) / 2, width: drawW, height: drawH),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        func drawPair(
            _ row: StatusRow, face: NSFont, originX: CGFloat, center: CGFloat, box: CGFloat, labelWidth: CGFloat
        ) {
            let attributes: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: NSColor.black]
            guard !row.label.isEmpty else {
                string(row.value, face, at: originX, center: center, box: box)
                return
            }
            let valueSize = row.value.size(withAttributes: attributes)
            let valueScale = min(1, box / max(1, valueSize.width))
            let drawnValueWidth = valueSize.width * valueScale
            context.saveGState()
            context.translateBy(x: originX + box - drawnValueWidth, y: center - valueSize.height * valueScale / 2)
            context.scaleBy(x: valueScale, y: valueScale)
            row.value.draw(at: .zero, withAttributes: attributes)
            context.restoreGState()
            let availableLabel = max(1, min(labelWidth, box - drawnValueWidth - layout.spacing.pairGap))
            string(row.label, face, at: originX, center: center, box: availableLabel)
        }
        let sectionGap = layout.spacing.sectionGap
        let iconStep = StatusLayout.providerIcon + layout.spacing.iconGap
        if layout.mode != .off && layout.headlineWidth > 0 {
            x += sectionGap
            let box = layout.headlineWidth
            switch headline {
            case .none:
                break
            case .text(let value, _):
                string(value, Self.primaryFont, at: x, center: 11, box: box)
            case .single(let icon, let row, _):
                let offset: CGFloat
                if let icon {
                    drawIcon(icon, at: x)
                    offset = iconStep
                } else {
                    offset = 0
                }
                let phrase = row.label.isEmpty ? row.value : "\(row.label) \(row.value)"
                string(phrase, Self.primaryFont, at: x + offset, center: 11, box: max(1, box - offset))
            case .stacked(let icon, let top, let bottom, let labelWidth, _):
                let offset: CGFloat
                if let icon {
                    drawIcon(icon, at: x)
                    offset = iconStep
                } else {
                    offset = 0
                }
                let textBox = max(1, box - offset)
                drawPair(
                    top, face: Self.compactFont, originX: x + offset, center: 5.5,
                    box: textBox, labelWidth: labelWidth)
                drawPair(
                    bottom, face: Self.compactFont, originX: x + offset, center: 16.5,
                    box: textBox, labelWidth: labelWidth)
            }
            x += box
        }
        for (index, metric) in layout.metrics.enumerated() {
            x += sectionGap
            let box = layout.width(for: metric)
            switch lines[index] {
            case .values(let first, let second):
                string(first, Self.compactFont, at: x, center: 5.5, box: box)
                string(second, Self.compactFont, at: x, center: 16.5, box: box)
            case .gap(let state):
                let icon = NSImage(systemSymbolName: state.symbol, accessibilityDescription: state.title)
                icon?.draw(
                    in: NSRect(x: x + (box - 16) / 2, y: 3, width: 16, height: 16),
                    from: .zero, operation: .sourceOver, fraction: 0.8, respectFlipped: true, hints: nil)
            }
            x += box
        }
        context.flush()
        result.recache()
        return result
    }

    private nonisolated static func drawCat(in context: CGContext, pose: CatPose) {
        context.saveGState()
        defer { context.restoreGState() }
        let ear = pose.earTwitch
        context.translateBy(x: 0, y: 3 + 1.1 * pose.blink)
        context.scaleBy(x: 0.5, y: 0.5 - 0.035 * pose.blink)
        context.setFillColor(gray: 0, alpha: 1)
        context.move(to: CGPoint(x: 2, y: 27))
        context.addQuadCurve(to: CGPoint(x: 5, y: 21), control: CGPoint(x: 3, y: 24))
        context.addCurve(
            to: CGPoint(x: 3, y: 9.2), control1: CGPoint(x: 3.6, y: 16.2), control2: CGPoint(x: 2.6, y: 11.4))
        for (x, y, cx, cy) in [
            (6.0, 7.35, 3.4, 6.5),
            (15.0, 11.0, 11.2, 8.6),
            (25.25, 8.1, 20.0, 8.6),
            (31.4 + 1.6 * ear, 1.0 + 1.8 * ear, 28.25 + 0.6 * ear, 3.0 + 0.7 * ear),
            (34.5 + 1.4 * ear, 2.8 + 1.8 * ear, 33.0 + 1.8 * ear, 0.05 + 1.9 * ear),
            (37.0 + 0.4 * ear, 15.6, 37.2 + 0.9 * ear, 8.0 + 0.9 * ear),
            (39.35, 26.0, 39.35, 20.8),
            (35.6, 30.0, 39.35, 30.0),
        ] {
            context.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
        }
        context.addLine(to: CGPoint(x: 4.9, y: 30))
        context.addQuadCurve(to: CGPoint(x: 2, y: 27), control: CGPoint(x: 1, y: 30))
        context.closePath()
        let isHappyBlink = pose.happy && pose.blink > 0.55
        if isHappyBlink {
            context.fillPath()
            context.saveGState()
            context.setBlendMode(.clear)
            context.setLineWidth(2.1)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: 10.8, y: 22.8))
            context.addQuadCurve(to: CGPoint(x: 19.0, y: 21.4), control: CGPoint(x: 14.6, y: 17.6))
            context.move(to: CGPoint(x: 24.4, y: 19.0))
            context.addQuadCurve(to: CGPoint(x: 32.4, y: 17.5), control: CGPoint(x: 28.0, y: 14.0))
            context.strokePath()
            context.restoreGState()
            return
        }
        let closed = min(1, max(pose.blink, pose.squint))
        let eyeScaleY = max(0.14, 1 - 0.84 * closed)
        let rawX = -1.75 + 3.5 * pose.gazeX
        let rawY = -1.6 + 3.0 * pose.gazeY
        let distance = hypot(rawX, rawY)
        let clamp: CGFloat = distance > 2.45 ? 2.45 / distance : 1
        let px = rawX * clamp
        let py = rawY * clamp
        for (x, y) in [(15.0, 22.0), (28.5, 18.0)] {
            context.addEllipse(in: CGRect(x: x - 5, y: y - 5 * eyeScaleY, width: 10, height: 10 * eyeScaleY))
            if pose.blink < 0.85 {
                context.addEllipse(
                    in: CGRect(
                        x: x + px - 2.35, y: y + py * eyeScaleY - 2.35 * eyeScaleY,
                        width: 4.7, height: 4.7 * eyeScaleY))
            }
        }
        context.fillPath(using: .evenOdd)
    }
}

struct MenuPreview: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let headline = app.menuHeadline
        let layout = StatusLayout(app.preferences, headline: headline)
        let artwork = StatusArtwork(
            layout: layout, headline: headline, sample: app.showsReadings ? app.monitor.statusSample : nil,
            hasShownNetwork: app.monitor.hasShownNetwork, pose: .neutral)
        Image(nsImage: artwork.image()).renderingMode(.template).resizable().scaledToFit()
            .frame(maxWidth: artwork.layout.width, maxHeight: 22)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(Color(.inset), in: RoundedRectangle(cornerRadius: Layout.tileCorner))
            .accessibilityLabel(L10n.text("菜单栏预览，\(artwork.description)"))
    }
}
