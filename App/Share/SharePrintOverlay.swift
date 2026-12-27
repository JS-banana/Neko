import AppKit
import SwiftUI

private struct PrintFeedKeyframe: Sendable {
    var progress: CGFloat = 0
}

/// Interactive thermal-printer overlay rendered inside the main window detail area.
/// Flow: `.printing` (5-stage stepper feed + cylindrical bottom curl) → `.hanging` (top-left pivot
/// drag-to-tear with spring-back) → `.tearing` (haptic snap + diagonal tear-out) → `onComplete` (Share Studio).
/// Automatically bypassed when `nekoReduceMotion` is active.
struct SharePrintOverlay: View {
    enum Phase: Equatable {
        case printing
        case hanging
        case tearing
    }

    let session: ShareSession
    private var receipt: ShareReceipt { session.receipt }
    private var phase: Phase { session.phase }
    let onComplete: () -> Void
    let onDismiss: () -> Void

    @Environment(\.nekoReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var printTrigger = 0
    @State private var paperHeight: CGFloat = 560

    @State private var dragTranslation: CGSize = .zero
    @State private var isDragging = false
    @State private var isHoveringPaper = false
    @State private var tearProgress: CGFloat = 0

    private let paperLogicalWidth: CGFloat = 344
    private let tearThresholdY: CGFloat = 62
    private let tearPredictedThresholdY: CGFloat = 104
    private let printDuration: TimeInterval = 2.15

    var body: some View {
        let activePhase = phase
        GeometryReader { geo in
            let safeTop: CGFloat = 10
            let capsuleReserve: CGFloat = 102
            let availableHeight = max(220, geo.size.height - safeTop - capsuleReserve)
            let availableWidth = max(260, geo.size.width - 48)
            let widthScale = min(1.0, availableWidth / (paperLogicalWidth + 28))
            let heightScale = min(1.0, availableHeight / max(320, paperHeight + 16))
            let scale = min(widthScale, heightScale)
            let displayWidth = paperLogicalWidth * scale
            let displayHeight = paperHeight * scale

            ZStack(alignment: .top) {
                Color.black
                    .opacity(colorScheme == .dark ? 0.44 : 0.17)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if activePhase == .hanging { session.phase = .tearing }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: activePhase)

                VStack(spacing: 0) {
                    printerSlot(width: displayWidth + 26)
                        .opacity(activePhase == .tearing ? 0 : 1)
                        .scaleEffect(x: activePhase == .tearing ? 0.86 : 1, y: 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: activePhase)
                        .zIndex(2)

                    ZStack(alignment: .top) {
                        paperStage(
                            activePhase: activePhase,
                            scale: scale,
                            displayWidth: displayWidth,
                            displayHeight: displayHeight
                        )
                        .offset(y: activePhase == .tearing ? 0 : -4)
                    }
                    .frame(width: geo.size.width, height: availableHeight, alignment: .top)
                    .mask(alignment: .top) {
                        // The feed stays below the slot. Let the paper swing free once grabbed.
                        Rectangle().frame(width: geo.size.width * 2, height: geo.size.height * 2)
                            .offset(y: isDragging || activePhase == .tearing ? -geo.size.height / 2 : -2.5)
                    }
                    .zIndex(1)
                }
                .padding(.top, safeTop)

                VStack {
                    Spacer()
                    controlCapsule(activePhase: activePhase)
                        .padding(.bottom, 22)
                        .opacity(activePhase == .tearing ? 0 : 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: activePhase)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: phase) {
            if reduceMotion {
                onComplete()
                return
            }
            switch phase {
            case .printing:
                printTrigger += 1
                do { try await Task.sleep(for: .milliseconds(Int(printDuration * 1000))) } catch { return }
                guard !Task.isCancelled, session.phase == .printing else { return }
                session.phase = .hanging
                updateCursor()
            case .hanging:
                if session.card == nil { session.render() }
            case .tearing:
                resetCursor()
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                withAnimation(.easeIn(duration: 0.25)) { tearProgress = 1 }
                do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
                guard !Task.isCancelled else { return }
                onComplete()
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { onComplete() }
        }
        .onDisappear { resetCursor() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sharePrintOverlay")
    }

    // MARK: - Subviews

    private func printerSlot(width: CGFloat) -> some View {
        Capsule(style: .continuous)
            .fill(Color.black.opacity(colorScheme == .dark ? 0.94 : 0.84))
            .frame(width: width, height: 5.5)
            .overlay {
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.24), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.28), radius: 5, x: 0, y: 2)
    }

    private func paperStage(
        activePhase: Phase,
        scale: CGFloat,
        displayWidth: CGFloat,
        displayHeight: CGFloat
    ) -> some View {
        let rawDown = max(0, dragTranslation.height)
        let dampedPullY = 42 * (1 - exp(-rawDown / 68))
        let pullRatio = min(1, rawDown / tearThresholdY)
        let hingeAngle = Double(pullRatio) * 19.0 + Double(max(-12, min(12, -dragTranslation.width * 0.08)))
        let tearFlyOffsetX: CGFloat = tearProgress * -58
        let tearFlyOffsetY: CGFloat = tearProgress * 115
        let tearFlyAngle: Double = Double(tearProgress) * 28.0

        return KeyframeAnimator(
            initialValue: PrintFeedKeyframe(),
            trigger: printTrigger
        ) { value in
            let progress: CGFloat = activePhase == .printing ? value.progress : 1
            let feedOffsetY = -(1 - progress) * (displayHeight + 24)
            let curlBase = max(0, (progress - 0.60) / 0.40)
            let curlIntensity = curlBase * (1 - pullRatio * 0.55) * (1 - tearProgress)

            receiptPaperBody(
                activePhase: activePhase,
                curlIntensity: curlIntensity,
                scale: scale,
                displayWidth: displayWidth
            )
            .offset(y: feedOffsetY)
            .offset(x: tearFlyOffsetX, y: dampedPullY + tearFlyOffsetY)
            .rotation3DEffect(
                .degrees(Double(curlIntensity) * 5.8),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                perspective: 0.44
            )
            .rotationEffect(
                .degrees(hingeAngle + tearFlyAngle),
                anchor: UnitPoint(x: 0.08, y: 0.0)
            )
            .opacity(Double(1 - tearProgress))
        } keyframes: { _ in
            KeyframeTrack(\.progress) {
                CubicKeyframe(0.22, duration: printDuration * 0.16)
                CubicKeyframe(0.46, duration: printDuration * 0.22)
                CubicKeyframe(0.50, duration: printDuration * 0.11)
                CubicKeyframe(0.84, duration: printDuration * 0.27)
                CubicKeyframe(1.00, duration: printDuration * 0.24)
            }
        }
        .gesture(tearGesture)
        .onHover { hovering in
            isHoveringPaper = hovering
            updateCursor()
        }
    }

    private func receiptPaperBody(
        activePhase: Phase,
        curlIntensity: CGFloat,
        scale: CGFloat,
        displayWidth: CGFloat
    ) -> some View {
        let paperShape = PerforatedPaperShape(topPerforated: true, bottomPerforated: true)
        return ShareReceiptPaperView(
            receipt: receipt,
            includeStub: true,
            topPerforated: true,
            width: paperLogicalWidth
        )
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            if newHeight > 100 { paperHeight = newHeight }
        }
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [Color.black.opacity(activePhase == .tearing ? 0 : 0.16), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 18)
            .clipShape(paperShape)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if curlIntensity > 0.02 {
                ZStack(alignment: .bottom) {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: Color.white.opacity(0.24 * Double(curlIntensity)), location: 0.40),
                            .init(color: Color.black.opacity(0.085 * Double(curlIntensity)), location: 0.86),
                            .init(color: Color.black.opacity(0.15 * Double(curlIntensity)), location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    Text(receipt.stubStamp)
                        .font(.system(size: 9.2, weight: .semibold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(Color.black.opacity(0.065 * Double(curlIntensity)))
                        .accessibilityHidden(true)
                        .scaleEffect(x: -1, y: 1)
                        .padding(.bottom, 10)
                }
                .frame(height: 76)
                .clipShape(paperShape)
                .allowsHitTesting(false)
            }
        }
        .background {
            paperShape
                .fill(Color(red: 0.988, green: 0.984, blue: 0.969))
                .shadow(color: .black.opacity(0.20), radius: 18, x: 0, y: 10 + curlIntensity * 6)
                .shadow(color: .black.opacity(0.10), radius: 3, x: 0, y: 2)
        }
        .scaleEffect(scale, anchor: .top)
        .frame(width: displayWidth, height: paperHeight * scale, alignment: .top)
        .contentShape(Rectangle())
    }

    private func controlCapsule(activePhase: Phase) -> some View {
        HStack(spacing: 12) {
            if activePhase == .printing {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
                Text("正在打印小票…")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Divider().frame(height: 14)

                Button("跳过") { onComplete() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .keyboardShortcut(.space, modifiers: [])
                    .accessibilityIdentifier("skipSharePrint")
            } else {
                Image(systemName: "hand.draw")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("下拉撕下小票")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Divider().frame(height: 14)

                Button("撕下") {
                    session.phase = .tearing
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .keyboardShortcut(.return, modifiers: [])
                .accessibilityIdentifier("tearOffShareReceipt")
            }

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("关闭  Esc")
            .accessibilityLabel("关闭打印")
            .accessibilityIdentifier("dismissSharePrint")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 14, x: 0, y: 6)
        .disabled(activePhase == .tearing)
        .animation(reduceMotion ? nil : Layout.ease, value: activePhase)
    }

    // MARK: - Gesture & State Machine

    private var tearGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard phase == .hanging else { return }
                if !isDragging {
                    isDragging = true
                    updateCursor()
                }
                dragTranslation = value.translation
            }
            .onEnded { value in
                guard phase == .hanging else { return }
                isDragging = false
                updateCursor()
                let pulledFarEnough =
                    value.translation.height >= tearThresholdY
                    || value.predictedEndTranslation.height >= tearPredictedThresholdY
                if pulledFarEnough {
                    session.phase = .tearing
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72)) {
                        dragTranslation = .zero
                    }
                }
            }
    }

    private func updateCursor() {
        guard phase == .hanging else {
            resetCursor()
            return
        }
        if isDragging {
            NSCursor.closedHand.set()
        } else if isHoveringPaper {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func resetCursor() {
        NSCursor.arrow.set()
    }
}
