import SwiftUI

/// A small receipt, shared by the dashboard and the Today panel.
struct ShareReceiptGlyph: View {
    var body: some View {
        Canvas { context, _ in
            var path = Path()
            path.move(to: CGPoint(x: 2, y: 13))
            path.addLine(to: CGPoint(x: 2, y: 3))
            path.addQuadCurve(to: CGPoint(x: 4, y: 1), control: CGPoint(x: 2, y: 1))
            path.addLine(to: CGPoint(x: 12, y: 1))
            path.addQuadCurve(to: CGPoint(x: 14, y: 3), control: CGPoint(x: 14, y: 1))
            path.addLine(to: CGPoint(x: 14, y: 13))
            for x in stride(from: 12, through: 4, by: -4) {
                path.addLine(to: CGPoint(x: x, y: 15))
                path.addLine(to: CGPoint(x: x - 2, y: 13))
            }
            path.closeSubpath()
            path.move(to: CGPoint(x: 5, y: 5))
            path.addLine(to: CGPoint(x: 11, y: 5))
            path.move(to: CGPoint(x: 5, y: 8.5))
            path.addLine(to: CGPoint(x: 9, y: 8.5))
            context.stroke(
                path, with: .foreground, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

/// Crisp thermal receipt silhouette: flat straight top edge for clean gallery exports,
/// optional serrated top perforation during live print/tear, and fine sawtooth bottom teeth.
nonisolated struct PerforatedPaperShape: Shape {
    var topPerforated = false
    var bottomPerforated = true
    var toothWidth: CGFloat = 9.0
    var toothDepth: CGFloat = 4.2

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let count = max(12, Int((rect.width / toothWidth).rounded()))
        let step = rect.width / CGFloat(count)

        if topPerforated {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + toothDepth))
            for i in 0..<count {
                let xPeak = rect.minX + step * (CGFloat(i) + 0.5)
                let xNext = rect.minX + step * CGFloat(i + 1)
                path.addLine(to: CGPoint(x: xPeak, y: rect.minY))
                path.addLine(to: CGPoint(x: xNext, y: rect.minY + toothDepth))
            }
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }

        if bottomPerforated {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - toothDepth))
            for i in stride(from: count - 1, through: 0, by: -1) {
                let xValley = rect.minX + step * (CGFloat(i) + 0.5)
                let xNext = rect.minX + step * CGFloat(i)
                path.addLine(to: CGPoint(x: xValley, y: rect.maxY))
                path.addLine(to: CGPoint(x: xNext, y: rect.maxY - toothDepth))
            }
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }

        path.closeSubpath()
        return path
    }
}

private enum ReceiptInk {
    static let paper = Color(red: 0.988, green: 0.984, blue: 0.969)
    static let primary = Color(red: 0.105, green: 0.108, blue: 0.122)
    static let secondary = Color(red: 0.305, green: 0.312, blue: 0.345)
    static let muted = Color(red: 0.415, green: 0.422, blue: 0.455)
    static let rule = Color(red: 0.105, green: 0.108, blue: 0.122).opacity(0.22)
    static let barNormal = Color(red: 0.105, green: 0.108, blue: 0.122).opacity(0.55)
    static let barPeak = Color(red: 0.105, green: 0.108, blue: 0.122)
}

private struct ReceiptDashedRule: View {
    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            var line = Path()
            line.move(to: CGPoint(x: 0, y: size.height / 2))
            line.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(
                line,
                with: .color(ReceiptInk.rule),
                style: StrokeStyle(lineWidth: 1, lineCap: .butt, dash: [4.2, 3.2])
            )
        }
        .frame(height: 1)
    }
}

/// Core thermal receipt paper shared across `SharePrintOverlay`, `ShareStudioView`, and PNG export.
/// Strictly zero `GeometryReader`, `ScrollView`, `.material`, or internal drop shadows.
struct ShareReceiptPaperView: View {
    let receipt: ShareReceipt
    var includeStub = false
    var topPerforated = false
    var width: CGFloat = 360

    var body: some View {
        let shape = PerforatedPaperShape(topPerforated: topPerforated, bottomPerforated: true)
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .padding(.top, topPerforated ? 28 : 26)
                .padding(.bottom, 14)

            ReceiptDashedRule()

            heroSection
                .padding(.vertical, 16)

            ReceiptDashedRule()

            if !receipt.kpiRows.isEmpty {
                kpiSection.padding(.vertical, 13)
            }

            if !receipt.trendBars.isEmpty {
                ReceiptDashedRule()
                trendSection
                    .padding(.vertical, 13)
            }

            if !receipt.kpiRows.isEmpty || !receipt.trendBars.isEmpty { ReceiptDashedRule() }
            breakdownSection
                .padding(.vertical, 14)

            if !receipt.summaryRows.isEmpty {
                ReceiptDashedRule()
                summarySection.padding(.vertical, 13)
            }

            if let notice = receipt.pricingNotice {
                Text(notice)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(ReceiptInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
            }

            ReceiptDashedRule()

            footerSection
                .padding(.top, 13)
                .padding(.bottom, includeStub ? 14 : 20)

            if includeStub {
                ReceiptDashedRule()
                stubSection
                    .padding(.top, 12)
                    .padding(.bottom, 22)
            }
        }
        .padding(.horizontal, 24)
        .frame(width: width, alignment: .leading)
        .background {
            shape.fill(ReceiptInk.paper)
                .overlay {
                    Image(decorative: ShareGrainTexture.thermalPaper, scale: ShareGrainTexture.tileScale)
                        .resizable(resizingMode: .tile)
                        .blendMode(.multiply)
                        .opacity(0.022)
                        .clipShape(shape)
                }
        }
        .clipShape(shape)
    }

    // MARK: - Sections

    private var headerSection: some View {
        VStack(spacing: 12) {
            VStack(spacing: 5) {
                Text(receipt.heading)
                    .font(.system(size: 19, weight: .bold))
                    .tracking(0.3)
                    .foregroundStyle(ReceiptInk.primary)
                    .multilineTextAlignment(.center)

                Text(receipt.tagline)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ReceiptInk.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 5) {
                ForEach(receipt.metaRows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.label)
                            .font(metaLabelFont)
                            .foregroundStyle(ReceiptInk.secondary)
                        Spacer(minLength: 8)
                        Text(row.value)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(ReceiptInk.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                }
            }
        }
    }

    private var heroSection: some View {
        VStack(spacing: 5) {
            Text(receipt.heroEyebrow)
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.2)
                .foregroundStyle(ReceiptInk.secondary)

            heroDisplayValue
                .foregroundStyle(ReceiptInk.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.62)

            Text(receipt.heroFootnote)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(ReceiptInk.muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var heroDisplayValue: some View {
        if !receipt.heroValue.hasPrefix("$"),
            let suffix = receipt.heroValue.last,
            ["万", "亿", "K", "M", "B"].contains(suffix)
        {
            HStack(alignment: .firstTextBaseline, spacing: L10n.isChinese ? 3 : 1) {
                Text(String(receipt.heroValue.dropLast()))
                    .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
                Text(String(suffix))
                    .font(.system(size: 28, weight: .bold))
            }
        } else {
            Text(receipt.heroValue)
                .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
        }
    }

    private var kpiSection: some View {
        VStack(spacing: 6) {
            ForEach(receipt.kpiRows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.label)
                        .font(rowLabelFont)
                        .foregroundStyle(ReceiptInk.secondary)
                    Spacer(minLength: 8)
                    Text(row.value)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ReceiptInk.primary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var trendSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(receipt.trendTitle)
                    .font(tableHeaderFont)
                    .foregroundStyle(ReceiptInk.muted)
                Spacer(minLength: 8)
                Text(receipt.trendDetail)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(ReceiptInk.secondary)
            }

            let bars = receipt.trendBars
            let gap: CGFloat = bars.count > 14 ? min(2.5, 110 / CGFloat(bars.count)) : 6
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(bars) { bar in
                    trendBar(bar).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 34, alignment: .bottom)
            HStack(spacing: bars.count <= 7 ? gap : 0) {
                if bars.count <= 7 {
                    ForEach(bars) { bar in
                        Text(bar.label).frame(maxWidth: .infinity)
                    }
                } else {
                    Text(bars[0].label)
                    Spacer(minLength: 0)
                    Text(bars[bars.count / 2].label)
                    Spacer(minLength: 0)
                    Text(bars[bars.count - 1].label)
                }
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(ReceiptInk.muted)
            if let legend = receipt.trendLegend {
                Text(legend).font(.system(size: 10)).foregroundStyle(ReceiptInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func trendBar(_ bar: ShareReceipt.TrendBar) -> some View {
        let height = max(4, 34 * CGFloat(bar.fraction))
        let shape = RoundedRectangle(cornerRadius: receipt.trendBars.count > 14 ? 1 : 2)
        switch bar.kind {
        case .empty: Color.clear.frame(height: 2)
        case .zero: Capsule().fill(ReceiptInk.secondary).frame(height: 2)
        case .unpriced:
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: size.width / 2, y: 0))
                path.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                context.stroke(
                    path, with: .color(ReceiptInk.secondary), style: StrokeStyle(lineWidth: 1.4, dash: [2, 2]))
            }.frame(height: 16)
        case .partial:
            shape.strokeBorder(ReceiptInk.primary, lineWidth: 1.1).frame(height: height)
        case .value:
            shape.fill(bar.isPeak ? ReceiptInk.barPeak : ReceiptInk.barNormal).frame(height: height)
        }
    }

    private var breakdownSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(receipt.breakdownLeftHeader)
                Spacer(minLength: 8)
                Text(receipt.breakdownRightHeader)
            }
            .font(tableHeaderFont)
            .foregroundStyle(ReceiptInk.muted)

            if let empty = receipt.emptyBreakdownMessage {
                Text(empty)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ReceiptInk.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(receipt.groups) { group in
                        VStack(alignment: .leading, spacing: 4.5) {
                            HStack(alignment: .center, spacing: 7) {
                                Image(group.agent.logo)
                                    .resizable()
                                    .renderingMode(.template)
                                    .scaledToFit()
                                    .frame(width: 14.5, height: 14.5)
                                    .foregroundStyle(ReceiptInk.primary)
                                Text(group.title)
                                    .font(.system(size: 12.2, weight: .bold))
                                    .foregroundStyle(ReceiptInk.primary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 8)
                                Text(group.valueText)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(ReceiptInk.primary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }

                            ForEach(group.models) { model in
                                HStack(alignment: .center, spacing: 6) {
                                    ModelMark(model: model.label, size: 11, ink: ReceiptInk.secondary)
                                    Text(model.label)
                                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                                        .foregroundStyle(ReceiptInk.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Text(model.value)
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(ReceiptInk.secondary)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                                .padding(.leading, 18)
                            }

                            if group.hiddenModelCount > 0, let extra = group.hiddenModelsValueText {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(L10n.text("··· 另有 \(group.hiddenModelCount) 个模型"))
                                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                                        .foregroundStyle(ReceiptInk.muted)
                                    Spacer(minLength: 8)
                                    Text(extra)
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(ReceiptInk.muted)
                                        .fixedSize()
                                }
                                .padding(.leading, 18)
                            }
                        }
                    }

                    if receipt.hiddenAgentCount > 0, let extra = receipt.hiddenAgentsValueText {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(L10n.text("··· 另有 \(receipt.hiddenAgentCount) 个客户端"))
                                .font(.system(size: 10.2, weight: .medium, design: .monospaced))
                                .foregroundStyle(ReceiptInk.muted)
                            Spacer(minLength: 8)
                            Text(extra)
                                .font(.system(size: 10.2, weight: .medium, design: .monospaced))
                                .foregroundStyle(ReceiptInk.muted)
                                .fixedSize()
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(receipt.summaryRows) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.label)
                            .font(rowLabelFont)
                            .foregroundStyle(ReceiptInk.secondary)
                        Spacer(minLength: 8)
                        Text(row.value)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ReceiptInk.primary)
                            .lineLimit(1)
                    }
                    if let detail = row.detail {
                        Text(detail)
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(ReceiptInk.muted)
                    }
                }
            }
        }
    }

    private var footerSection: some View {
        VStack(spacing: 5) {
            Image(.nekoCat)
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .frame(width: 17, height: 14)
                .foregroundStyle(ReceiptInk.primary.opacity(0.84))

            Text(receipt.footerPrimary)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(ReceiptInk.primary)
                .multilineTextAlignment(.center)

            Text(receipt.footerSecondary)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(ReceiptInk.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var stubSection: some View {
        VStack(spacing: 4) {
            Text(receipt.stubHeadline)
                .font(.system(size: 10, weight: .medium))
                .tracking(0.2)
                .foregroundStyle(ReceiptInk.secondary)
            Text(receipt.stubStamp)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(1.1)
                .foregroundStyle(ReceiptInk.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private var metaLabelFont: Font { .system(size: 10.8, weight: .medium) }
    private var rowLabelFont: Font { .system(size: 11.2, weight: .medium) }
    private var tableHeaderFont: Font { .system(size: 10.2, weight: .semibold) }
}

/// Exportable framed receipt poster (440pt logical width, square outer corners for crisp social sharing).
/// Drop shadows live exclusively on an isolated opaque silhouette behind the paper so `ImageRenderer`
/// never bleeds dark halos onto translucent elements inside the receipt.
struct ShareCardCanvasView: View {
    static let logicalWidth: CGFloat = 440
    static let horizontalFrameInset: CGFloat = 40
    static let verticalFrameInset: CGFloat = 38
    static let paperWidth: CGFloat = logicalWidth - horizontalFrameInset * 2

    let receipt: ShareReceipt
    let preset: ShareBackdropPreset

    var body: some View {
        let shape = PerforatedPaperShape(topPerforated: false, bottomPerforated: true)
        ShareReceiptPaperView(
            receipt: receipt,
            includeStub: false,
            topPerforated: false,
            width: Self.paperWidth
        )
        .background {
            shape
                .fill(ReceiptInk.paper)
                .shadow(
                    color: .black.opacity(preset.isDarkGallery ? 0.42 : 0.20),
                    radius: 22,
                    x: 0,
                    y: 12
                )
                .shadow(
                    color: .black.opacity(preset.isDarkGallery ? 0.24 : 0.10),
                    radius: 4,
                    x: 0,
                    y: 2
                )
        }
        .padding(.horizontal, Self.horizontalFrameInset)
        .padding(.vertical, Self.verticalFrameInset)
        .frame(width: Self.logicalWidth)
        .background {
            ShareBackdropCanvas(preset: preset)
        }
    }
}
