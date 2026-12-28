import CoreGraphics
import SwiftUI

/// Curated 16-swatch gallery backdrops for Neko's Share Studio and exported receipts.
/// Row 1 pairs editorial sunset warmth with Neko's signature electric indigo and teal tones;
/// Row 2 spans airy cool tints and museum darkroom gallery frames.
nonisolated enum ShareBackdropPreset: String, CaseIterable, Identifiable, Hashable, Sendable {
    // Row 1: Editorial icons & Neko signature palette
    case coralSunset
    case honeyAmber
    case nekoIndigo
    case seafoamTeal
    case apricotCream
    case lavenderMist
    case roseDusk
    case pearlGallery

    // Row 2: Botanical cool mists & deep darkroom gallery frames
    case sageLeaf
    case mintBreeze
    case skyAzure
    case warmTaupe
    case forestNoir
    case midnightCat
    case plumNoir
    case obsidianInk

    static let preferenceKey = "ShareSelectedBackdrop"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .coralSunset: L10n.text("珊瑚暮桃")
        case .honeyAmber: L10n.text("蜂蜜暖阳")
        case .nekoIndigo: L10n.text("猫影靛蓝")
        case .seafoamTeal: L10n.text("松烟青瓷")
        case .apricotCream: L10n.text("暖杏米纸")
        case .lavenderMist: L10n.text("暮色淡紫")
        case .roseDusk: L10n.text("晚霞玫瑰")
        case .pearlGallery: L10n.text("珍珠展台")
        case .sageLeaf: L10n.text("鼠尾草绿")
        case .mintBreeze: L10n.text("海盐薄荷")
        case .skyAzure: L10n.text("晴空蔚蓝")
        case .warmTaupe: L10n.text("暖褐拿铁")
        case .forestNoir: L10n.text("深林松柏")
        case .midnightCat: L10n.text("午夜猫影")
        case .plumNoir: L10n.text("暗调梅紫")
        case .obsidianInk: L10n.text("曜石炭黑")
        }
    }

    var usesDarkCheckmark: Bool {
        switch self {
        case .coralSunset, .honeyAmber, .apricotCream, .lavenderMist, .roseDusk, .pearlGallery, .sageLeaf, .mintBreeze,
            .skyAzure:
            true
        default:
            false
        }
    }

    var isDarkGallery: Bool {
        switch self {
        case .forestNoir, .midnightCat, .plumNoir, .obsidianInk:
            true
        default:
            false
        }
    }

    struct RGB: Hashable, Sendable {
        let r: Double
        let g: Double
        let b: Double

        var color: Color { Color(red: r, green: g, blue: b) }
    }

    struct PaletteSpec: Hashable, Sendable {
        let base: RGB
        let topLeft: RGB
        let topRight: RGB
        let bottomLeft: RGB
        let bottomRight: RGB
        let grainOpacity: Double
    }

    var spec: PaletteSpec {
        switch self {
        case .coralSunset:
            PaletteSpec(
                base: RGB(r: 0.90, g: 0.51, b: 0.56),
                topLeft: RGB(r: 0.87, g: 0.36, b: 0.54),
                topRight: RGB(r: 0.93, g: 0.55, b: 0.58),
                bottomLeft: RGB(r: 0.92, g: 0.49, b: 0.55),
                bottomRight: RGB(r: 0.96, g: 0.73, b: 0.54),
                grainOpacity: 0.028
            )
        case .honeyAmber:
            PaletteSpec(
                base: RGB(r: 0.95, g: 0.76, b: 0.45),
                topLeft: RGB(r: 0.98, g: 0.82, b: 0.48),
                topRight: RGB(r: 0.94, g: 0.67, b: 0.40),
                bottomLeft: RGB(r: 0.96, g: 0.79, b: 0.51),
                bottomRight: RGB(r: 0.91, g: 0.61, b: 0.36),
                grainOpacity: 0.028
            )
        case .nekoIndigo:
            PaletteSpec(
                base: RGB(r: 0.34, g: 0.38, b: 0.84),
                topLeft: RGB(r: 0.27, g: 0.31, b: 0.82),
                topRight: RGB(r: 0.52, g: 0.47, b: 0.90),
                bottomLeft: RGB(r: 0.36, g: 0.53, b: 0.88),
                bottomRight: RGB(r: 0.25, g: 0.33, b: 0.74),
                grainOpacity: 0.030
            )
        case .seafoamTeal:
            PaletteSpec(
                base: RGB(r: 0.25, g: 0.56, b: 0.54),
                topLeft: RGB(r: 0.16, g: 0.48, b: 0.46),
                topRight: RGB(r: 0.42, g: 0.69, b: 0.64),
                bottomLeft: RGB(r: 0.24, g: 0.54, b: 0.60),
                bottomRight: RGB(r: 0.14, g: 0.41, b: 0.43),
                grainOpacity: 0.030
            )
        case .apricotCream:
            PaletteSpec(
                base: RGB(r: 0.90, g: 0.83, b: 0.75),
                topLeft: RGB(r: 0.95, g: 0.87, b: 0.77),
                topRight: RGB(r: 0.87, g: 0.76, b: 0.65),
                bottomLeft: RGB(r: 0.85, g: 0.76, b: 0.68),
                bottomRight: RGB(r: 0.92, g: 0.82, b: 0.71),
                grainOpacity: 0.034
            )
        case .lavenderMist:
            PaletteSpec(
                base: RGB(r: 0.61, g: 0.53, b: 0.84),
                topLeft: RGB(r: 0.48, g: 0.43, b: 0.79),
                topRight: RGB(r: 0.80, g: 0.62, b: 0.82),
                bottomLeft: RGB(r: 0.58, g: 0.54, b: 0.86),
                bottomRight: RGB(r: 0.72, g: 0.54, b: 0.77),
                grainOpacity: 0.028
            )
        case .roseDusk:
            PaletteSpec(
                base: RGB(r: 0.77, g: 0.45, b: 0.57),
                topLeft: RGB(r: 0.58, g: 0.34, b: 0.60),
                topRight: RGB(r: 0.88, g: 0.52, b: 0.56),
                bottomLeft: RGB(r: 0.83, g: 0.55, b: 0.51),
                bottomRight: RGB(r: 0.92, g: 0.69, b: 0.53),
                grainOpacity: 0.030
            )
        case .pearlGallery:
            PaletteSpec(
                base: RGB(r: 0.90, g: 0.89, b: 0.86),
                topLeft: RGB(r: 0.93, g: 0.92, b: 0.89),
                topRight: RGB(r: 0.86, g: 0.85, b: 0.82),
                bottomLeft: RGB(r: 0.87, g: 0.86, b: 0.83),
                bottomRight: RGB(r: 0.92, g: 0.90, b: 0.87),
                grainOpacity: 0.034
            )
        case .sageLeaf:
            PaletteSpec(
                base: RGB(r: 0.73, g: 0.82, b: 0.74),
                topLeft: RGB(r: 0.65, g: 0.77, b: 0.68),
                topRight: RGB(r: 0.81, g: 0.87, b: 0.79),
                bottomLeft: RGB(r: 0.74, g: 0.84, b: 0.78),
                bottomRight: RGB(r: 0.63, g: 0.76, b: 0.70),
                grainOpacity: 0.032
            )
        case .mintBreeze:
            PaletteSpec(
                base: RGB(r: 0.64, g: 0.83, b: 0.83),
                topLeft: RGB(r: 0.54, g: 0.78, b: 0.79),
                topRight: RGB(r: 0.76, g: 0.89, b: 0.88),
                bottomLeft: RGB(r: 0.63, g: 0.81, b: 0.87),
                bottomRight: RGB(r: 0.52, g: 0.75, b: 0.77),
                grainOpacity: 0.030
            )
        case .skyAzure:
            PaletteSpec(
                base: RGB(r: 0.42, g: 0.65, b: 0.88),
                topLeft: RGB(r: 0.30, g: 0.55, b: 0.85),
                topRight: RGB(r: 0.60, g: 0.78, b: 0.93),
                bottomLeft: RGB(r: 0.45, g: 0.70, b: 0.89),
                bottomRight: RGB(r: 0.30, g: 0.52, b: 0.80),
                grainOpacity: 0.028
            )
        case .warmTaupe:
            PaletteSpec(
                base: RGB(r: 0.52, g: 0.44, b: 0.39),
                topLeft: RGB(r: 0.42, g: 0.35, b: 0.31),
                topRight: RGB(r: 0.64, g: 0.55, b: 0.48),
                bottomLeft: RGB(r: 0.48, g: 0.41, b: 0.37),
                bottomRight: RGB(r: 0.58, g: 0.49, b: 0.43),
                grainOpacity: 0.034
            )
        case .forestNoir:
            PaletteSpec(
                base: RGB(r: 0.13, g: 0.25, b: 0.22),
                topLeft: RGB(r: 0.09, g: 0.20, b: 0.18),
                topRight: RGB(r: 0.20, g: 0.35, b: 0.30),
                bottomLeft: RGB(r: 0.11, g: 0.22, b: 0.23),
                bottomRight: RGB(r: 0.17, g: 0.30, b: 0.25),
                grainOpacity: 0.038
            )
        case .midnightCat:
            PaletteSpec(
                base: RGB(r: 0.14, g: 0.18, b: 0.31),
                topLeft: RGB(r: 0.10, g: 0.14, b: 0.26),
                topRight: RGB(r: 0.24, g: 0.28, b: 0.46),
                bottomLeft: RGB(r: 0.13, g: 0.20, b: 0.35),
                bottomRight: RGB(r: 0.18, g: 0.22, b: 0.38),
                grainOpacity: 0.038
            )
        case .plumNoir:
            PaletteSpec(
                base: RGB(r: 0.25, g: 0.15, b: 0.25),
                topLeft: RGB(r: 0.18, g: 0.11, b: 0.20),
                topRight: RGB(r: 0.38, g: 0.22, b: 0.33),
                bottomLeft: RGB(r: 0.25, g: 0.16, b: 0.24),
                bottomRight: RGB(r: 0.33, g: 0.20, b: 0.29),
                grainOpacity: 0.038
            )
        case .obsidianInk:
            PaletteSpec(
                base: RGB(r: 0.13, g: 0.13, b: 0.15),
                topLeft: RGB(r: 0.09, g: 0.09, b: 0.11),
                topRight: RGB(r: 0.22, g: 0.22, b: 0.25),
                bottomLeft: RGB(r: 0.12, g: 0.12, b: 0.15),
                bottomRight: RGB(r: 0.18, g: 0.18, b: 0.21),
                grainOpacity: 0.042
            )
        }
    }

    var swatchGradient: LinearGradient {
        LinearGradient(
            colors: [spec.topLeft.color, spec.bottomRight.color],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// Deterministic procedural tile textures for subtle paper grain and gradient anti-banding.
enum ShareGrainTexture {
    static let tileScale: CGFloat = 2
    static let lightBackdrop: CGImage = makeTile(seed: 0x4E45_4B4F_0001, dark: false)
    static let darkBackdrop: CGImage = makeTile(seed: 0x4E45_4B4F_0002, dark: true)
    static let thermalPaper: CGImage = makeTile(seed: 0x4E45_4B4F_0003, dark: false)

    private static func makeTile(seed: UInt64, dark: Bool) -> CGImage {
        let side = 96
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var state = seed
        func nextByte() -> UInt8 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return UInt8(truncatingIfNeeded: (z ^ (z >> 31)) >> 24)
        }
        for index in 0..<(side * side) {
            let v = nextByte()
            let base: UInt8 = dark ? (v > 128 ? v : 0) : (v < 128 ? 255 - v : 255)
            let offset = index * 4
            pixels[offset] = base
            pixels[offset + 1] = base
            pixels[offset + 2] = base
            pixels[offset + 3] = 255
        }
        let data = Data(pixels)
        let provider = CGDataProvider(data: data as CFData)!
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        return CGImage(
            width: side,
            height: side,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }
}

/// Deterministic multi-stop atmospheric gallery backdrop for `ImageRenderer` and live previews.
/// Avoids `GeometryReader` and async drawing so 1×, 2×, and 3× PNG exports render identically.
struct ShareBackdropCanvas: View {
    let preset: ShareBackdropPreset

    var body: some View {
        let spec = preset.spec
        Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let span = max(size.width, size.height)

            context.fill(
                Path(bounds),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: spec.topLeft.color, location: 0),
                        .init(color: spec.base.color, location: 0.52),
                        .init(color: spec.bottomRight.color, location: 1),
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: size.width, y: size.height)
                )
            )

            func paintGlow(_ rgb: ShareBackdropPreset.RGB, center: CGPoint, radius: CGFloat, peak: Double) {
                context.fill(
                    Path(bounds),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: rgb.color.opacity(peak), location: 0.0),
                            .init(color: rgb.color.opacity(peak * 0.62), location: 0.34),
                            .init(color: rgb.color.opacity(peak * 0.20), location: 0.70),
                            .init(color: rgb.color.opacity(0.0), location: 1.0),
                        ]),
                        center: center,
                        startRadius: 0,
                        endRadius: radius
                    )
                )
            }

            paintGlow(
                spec.topRight,
                center: CGPoint(x: size.width * 0.88, y: size.height * 0.12),
                radius: span * 0.78,
                peak: 0.85
            )
            paintGlow(
                spec.bottomLeft,
                center: CGPoint(x: size.width * 0.14, y: size.height * 0.86),
                radius: span * 0.74,
                peak: 0.76
            )
            paintGlow(
                spec.bottomRight,
                center: CGPoint(x: size.width * 0.82, y: size.height * 0.90),
                radius: span * 0.68,
                peak: 0.70
            )

            context.fill(
                Path(bounds),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Color.white.opacity(preset.isDarkGallery ? 0.05 : 0.11), location: 0),
                        .init(color: Color.clear, location: 0.45),
                        .init(color: Color.black.opacity(preset.isDarkGallery ? 0.15 : 0.045), location: 1),
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
        }
        .overlay {
            Image(
                decorative: preset.isDarkGallery ? ShareGrainTexture.darkBackdrop : ShareGrainTexture.lightBackdrop,
                scale: ShareGrainTexture.tileScale
            )
            .resizable(resizingMode: .tile)
            .blendMode(preset.isDarkGallery ? .screen : .multiply)
            .opacity(spec.grainOpacity)
            .allowsHitTesting(false)
        }
    }
}
