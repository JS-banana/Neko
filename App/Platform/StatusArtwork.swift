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
        return amount.formatted(.number.precision(.fractionLength(0...digits))) + (short ? "" : " ") + units[index]
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        (Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(0...1)))
    }

    static func pressure(_ value: MemoryPressure) -> String {
        switch value {
        case .normal: "压力正常"
        case .warning: "压力较高"
        case .critical: "压力很高"
        }
    }
}

extension NetworkGap {
    var symbol: String { self == .offline ? "network.slash" : "arrow.triangle.2.circlepath" }
}

// The button owns one template image. macOS supplies the foreground for
// every menu bar appearance, including the pressed and high-contrast states.
struct StatusArtwork: Equatable {
    let layout: StatusLayout
    let headline: String
    enum Line: Equatable {
        case values(String, String)
        case gap(NetworkGap)

        var description: String {
            switch self {
            case .values(let first, let second): first + " " + second
            case .gap(let state): state.rawValue
            }
        }
    }
    let lines: [Line]
    let blink: CGFloat
    let gaze: CGFloat
    let loading: Bool

    init(
        layout: StatusLayout, headline: String, sample: SystemSample?, hasShownNetwork: Bool, blink: CGFloat = 0,
        gaze: CGFloat = 0, loading: Bool = false
    ) {
        let readings = layout.metrics.compactMap { MenuReading($0, sample: sample, hasShownNetwork: hasShownNetwork) }
        var visible = layout
        visible.metrics = readings.map(\.id)
        self.layout = visible
        self.headline = layout.mode == .off ? "" : headline
        self.blink = blink
        self.gaze = gaze
        self.loading = loading
        lines = readings.map { reading in
            switch reading {
            case .cpu(let cpu):
                return .values("CPU", Format.percent(cpu / 100))
            case .memory(let used, _):
                return .values("内存", Format.gigabytes(used) + " GB")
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
        (["Neko", loading ? "正在加载" : "", headline] + lines.map(\.description)).filter { !$0.isEmpty }.joined(
            separator: "，"
        )
        .replacingOccurrences(of: "↑", with: "上传").replacingOccurrences(of: "↓", with: "下载")
    }

    private static let primaryFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
    private static let compactFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)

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
        Self.drawCat(in: context, blink: blink, gaze: gaze)
        var x = StatusLayout.cat
        func string(_ text: String, _ face: NSFont, center: CGFloat, box: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: NSColor.black]
            let size = text.size(withAttributes: attributes)
            let scale = min(1, box / max(1, size.width))
            context.saveGState()
            context.translateBy(x: x, y: center - size.height * scale / 2)
            context.scaleBy(x: scale, y: scale)
            text.draw(at: .zero, withAttributes: attributes)
            context.restoreGState()
        }
        if layout.mode != .off {
            x += StatusLayout.gap
            string(headline, Self.primaryFont, center: 11, box: layout.mode.width)
            x += layout.mode.width
        }
        for (index, metric) in layout.metrics.enumerated() {
            x += StatusLayout.gap
            let box = layout.width(for: metric)
            switch lines[index] {
            case .values(let first, let second):
                string(first, Self.compactFont, center: 5.5, box: box)
                string(second, Self.compactFont, center: 16.5, box: box)
            case .gap(let state):
                let icon = NSImage(systemSymbolName: state.symbol, accessibilityDescription: state.rawValue)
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

    // Coordinates from the approved 40 × 32 menu.svg. The left ear is lower
    // and both pupils look up and to the left at rest.
    private nonisolated static func drawCat(in context: CGContext, blink: CGFloat, gaze: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: 0, y: 3 + 1.3 * blink)
        context.scaleBy(x: 0.5, y: 0.5 - 0.04 * blink)
        context.setFillColor(gray: 0, alpha: 1)
        context.move(to: CGPoint(x: 2, y: 27))
        context.addQuadCurve(to: CGPoint(x: 5, y: 21), control: CGPoint(x: 3, y: 24))
        context.addCurve(
            to: CGPoint(x: 3, y: 9.2), control1: CGPoint(x: 3.6, y: 16.2), control2: CGPoint(x: 2.6, y: 11.4))
        for (x, y, cx, cy) in [
            (6.0, 7.35, 3.4, 6.5), (15, 11, 11.2, 8.6), (25.25, 8.1, 20, 8.6),
            (31.4, 1, 28.25, 3), (34.5, 2.8, 33, 0.05), (37, 15.6, 37.2, 8),
            (39.35, 26, 39.35, 20.8), (35.6, 30, 39.35, 30),
        ] {
            context.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
        }
        context.addLine(to: CGPoint(x: 4.9, y: 30))
        context.addQuadCurve(to: CGPoint(x: 2, y: 27), control: CGPoint(x: 1, y: 30))
        context.closePath()
        let scale = 1 - 0.82 * blink
        for (x, y) in [(15.0, 22.0), (28.5, 18.0)] {
            context.addEllipse(in: CGRect(x: x - 5, y: y - 5 * scale, width: 10, height: 10 * scale))
            if blink < 0.85 {
                context.addEllipse(
                    in: CGRect(x: x - 4.1 + 3.5 * gaze, y: y - 3.95 * scale, width: 4.7, height: 4.7 * scale))
            }
        }
        context.fillPath(using: .evenOdd)
    }
}

struct MenuPreview: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let headline = app.menuText
        let layout = StatusLayout(app.preferences, hasHeadline: !headline.isEmpty)
        let artwork = StatusArtwork(
            layout: layout, headline: headline, sample: app.showsReadings ? app.monitor.statusSample : nil,
            hasShownNetwork: app.monitor.hasShownNetwork)
        Image(nsImage: artwork.image()).renderingMode(.template).resizable().scaledToFit()
            .frame(maxWidth: artwork.layout.width, maxHeight: 22)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(Color(.inset), in: RoundedRectangle(cornerRadius: Layout.tileCorner))
            .accessibilityLabel("菜单栏预览，" + artwork.description)
    }
}
