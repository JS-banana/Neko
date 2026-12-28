import AppKit
import SwiftUI

struct ShareStudioView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @Bindable var session: ShareSession
    @State private var hoveringImage = false
    @State private var hoveringShare = false

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                previewStage
                Divider()
                inspector.frame(width: 340)
                    .background(Color(.inspector))
            }
            .disabled(session.zoomed)
            .accessibilityHidden(session.zoomed)
            if session.zoomed, let card = session.card {
                zoomView(card)
                    .transition(.opacity)
            }
        }
        .frame(width: 722, height: 500)
        .animation(reduceMotion ? nil : Layout.ease, value: session.zoomed)
        .onAppear {
            if session.card == nil && session.renderError == nil { session.render() }
        }
        .task(id: session.generation) {
            let generation = session.generation
            guard session.copied || session.notice != nil, session.notice?.error != true else { return }
            let delay: Duration = session.copied ? .milliseconds(1500) : .seconds(session.notice?.url == nil ? 3 : 5)
            do { try await Task.sleep(for: delay) } catch { return }
            if !Task.isCancelled && generation == session.generation { session.clearFeedback() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shareStudioSheet")
    }

    // MARK: - Preview

    private var previewStage: some View {
        ZStack {
            Color(.canvas)
            if session.replaying {
                SharePrintOverlay(
                    session: session, onComplete: { session.replaying = false },
                    onDismiss: { session.replaying = false }
                )
                .clipped()
            } else if let card = session.card {
                previewImage(card)
                    .padding(.horizontal, 42)
                    .padding(.vertical, Layout.large)
                zoomButton
            } else if let message = session.renderError {
                ContentUnavailableView {
                    Label("无法生成小票", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("重试") { session.render() }
                }
            } else {
                ProgressView("正在生成小票…")
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = session.notice { feedback(notice) }
        }
    }

    private func zoomView(_ card: ShareSession.Card) -> some View {
        ZStack {
            Color(.canvas)
            ScrollView {
                previewImage(card)
                    .frame(width: 556)
                    .padding(.vertical, Layout.large)
                    .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            zoomButton
                .keyboardShortcut(.cancelAction)
        }
        .overlay(alignment: .bottom) {
            if let notice = session.notice { feedback(notice) }
        }
    }

    private var zoomButton: some View {
        Button(
            session.zoomed ? L10n.text("缩小预览") : L10n.text("放大预览"),
            systemImage: session.zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass"
        ) {
            session.zoomed.toggle()
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.circle)
        .help(session.zoomed ? L10n.text("缩小预览  Esc") : L10n.text("放大查看小票"))
        .accessibilityIdentifier("shareZoom")
        .padding(Layout.regular)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    private func previewImage(_ card: ShareSession.Card) -> some View {
        let receipt = session.receipt
        let transfer = ShareCardTransferable(pngData: card.rendered.pngData, baseFilename: receipt.suggestedFilename)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Image(nsImage: card.image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(
                        contrast == .increased
                            ? 0.55 : (colorScheme == .dark && session.preset.isDarkGallery ? 0.20 : 0.08)),
                    lineWidth: 0.9)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.38 : 0.13), radius: 14, y: 7)
            .contentShape(shape)
            .onTapGesture { session.zoomed.toggle() }
            .draggable(transfer) {
                Image(nsImage: card.image).resizable().aspectRatio(contentMode: .fit)
                    .frame(height: 190).clipShape(shape)
            }
            .contextMenu {
                Button("复制图片", systemImage: "doc.on.doc") { session.copyImage() }
                Button("复制文字摘要", systemImage: "text.alignleft") { session.copyText() }
                Divider()
                Button(
                    session.zoomed ? L10n.text("缩小预览") : L10n.text("放大预览"),
                    systemImage: session.zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass"
                ) {
                    session.zoomed.toggle()
                }
                if !reduceMotion {
                    Button("重播打印动画", systemImage: "arrow.counterclockwise") {
                        session.zoomed = false
                        session.phase = .printing
                        session.replaying = true
                    }
                }
            }
            .onHover { hoveringImage = $0 }
            .overlay(alignment: .bottom) {
                if hoveringImage && !session.zoomed && session.notice == nil {
                    Text("点按放大 · 拖出图片")
                        .font(Layout.detail)
                        .padding(.horizontal, Layout.medium)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, Layout.medium)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(receipt.previewTitle)
            .accessibilityValue(receipt.plainTextSummary())
            .accessibilityHint("可缩放、拖出图片，或打开快捷菜单复制文字摘要。")
            .accessibilityAction { session.zoomed.toggle() }
            .accessibilityAction(named: "复制文字摘要") { session.copyText() }
    }

    private func feedback(_ notice: ShareSession.Notice) -> some View {
        HStack(spacing: Layout.small) {
            Image(systemName: notice.error ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.error ? Color(.inkCritical) : Color(.inkTeal))
            Text(notice.message).lineLimit(3)
            if let url = notice.url {
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(.borderless)
            }
            if notice.error {
                Button("关闭提示", systemImage: "xmark") { session.clearFeedback() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        }
        .font(Layout.detail)
        .padding(.horizontal, Layout.medium)
        .padding(.vertical, Layout.small)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Layout.tileCorner))
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        .padding(Layout.medium)
    }

    // MARK: - Inspector

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Layout.small) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("分享小票").font(.system(size: 18, weight: .semibold))
                    Text(session.source.subtitle)
                        .font(Layout.detail)
                        .foregroundStyle(Color(.muted))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("关闭", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .keyboardShortcut(session.replaying || session.zoomed ? nil : .cancelAction)
                    .help("关闭  Esc")
            }
            .padding(Layout.large)
            Divider()
            VStack(alignment: .leading, spacing: Layout.section) {
                contents
                backgrounds
            }
            .padding(.horizontal, Layout.large)
            .padding(.top, 22)
            .disabled(session.replaying)
            Spacer(minLength: Layout.small)
            if session.source.hasUpdate(app.snapshot), app.canUseReport {
                HStack {
                    Text("用量已更新").foregroundStyle(Color(.muted))
                    Spacer()
                    Button("重新生成") { session.regenerate(from: app.snapshot, now: .now) }
                        .buttonStyle(.borderless)
                        .disabled(session.replaying)
                }
                .font(Layout.detail).padding(.horizontal, Layout.large)
                .padding(.bottom, Layout.medium)
            }
            Divider()
            actions
                .disabled(session.replaying)
        }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("小票内容").font(.system(size: 13, weight: .semibold))
            Surface(inset: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Text("突出显示")
                        Spacer()
                        Segments(
                            values: Metric.allCases,
                            selection: Binding(
                                get: { session.options.effectiveMetric }, set: { session.options.selectMetric($0) }),
                            height: 28, disabledValue: session.options.hideCost ? .cost : nil
                        ) {
                            Text($0.title)
                        }
                        .frame(width: 136)
                        .help(session.options.hideCost ? L10n.text("关闭「隐藏费用」后可突出显示费用") : L10n.text("只调整这张小票的主指标"))
                    }
                    .frame(height: 42)
                    Divider()
                    SwitchRow(L10n.text("隐藏费用"), isOn: $session.options.hideCost).frame(height: 42)
                        .help("不在图片和文字摘要中显示任何费用")
                    Divider()
                    SwitchRow(L10n.text("隐藏模型明细"), isOn: $session.options.hideModels).frame(height: 42)
                        .help("仅保留客户端名称与汇总")
                }
                .padding(.horizontal, 14).padding(.vertical, 2)
            }
        }
    }

    private var backgrounds: some View {
        VStack(spacing: 10) {
            HStack {
                Text("背景").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(session.preset.label).font(Layout.detail).foregroundStyle(Color(.muted))
            }
            VStack(spacing: 4) {
                let colors = ShareBackdropPreset.allCases
                swatchRow(colors.prefix(8))
                swatchRow(colors.dropFirst(8))
            }
        }
    }

    private func swatchRow(_ items: ArraySlice<ShareBackdropPreset>) -> some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                if item != items.first { Spacer(minLength: 0) }
                let selected = item == session.preset
                Button {
                    session.preset = item
                } label: {
                    ZStack {
                        Circle().fill(item.swatchGradient)
                            .frame(width: 26, height: 26)
                            .overlay {
                                Circle().strokeBorder(
                                    .primary.opacity(
                                        contrast == .increased ? 0.52 : (colorScheme == .dark ? 0.23 : 0.12)),
                                    lineWidth: 0.8)
                            }
                        if selected {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy))
                                .foregroundStyle(item.usesDarkCheckmark ? Color.black : Color.white)
                            Circle().strokeBorder(Color.accentColor, lineWidth: contrast == .increased ? 2.5 : 2)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
                }
                .buttonStyle(PressFeedback(corner: 17))
                .help(item.label).accessibilityLabel(item.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    // MARK: - Actions

    private func secondaryLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 16, height: 18)
                .offset(y: symbol == "square.and.arrow.up" ? -1 : 0)
            Text(title).font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(Color.primary.opacity(contrast == .increased ? 1 : 0.80))
        .frame(width: 74, height: 34)
        .contentShape(Rectangle())
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button {
                let window = NSApp.keyWindow
                Task { await session.save(window: window) }
            } label: {
                secondaryLabel(L10n.text("保存"), symbol: "arrow.down.to.line")
            }
            .buttonStyle(PressFeedback())
            .padding(.leading, -6)
            .keyboardShortcut("s")
            .accessibilityLabel("保存为 PNG")
            .help("保存为 PNG…  ⌘S")
            ShareSystemPickerButton(session: session)
                .frame(width: 74, height: 34)
                .background(
                    .primary.opacity(hoveringShare ? 0.055 : 0), in: RoundedRectangle(cornerRadius: Layout.tileCorner)
                )
                .overlay {
                    secondaryLabel(L10n.text("分享"), symbol: "square.and.arrow.up")
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .onHover { hoveringShare = $0 }
                .animation(reduceMotion ? nil : Layout.press, value: hoveringShare)
                .opacity(session.card == nil ? 0.45 : 1)
                .help("打开系统分享菜单")
            Spacer(minLength: 0)
            Button {
                session.copyImage()
            } label: {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                HStack(spacing: 7) {
                    Image(systemName: session.copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12.5, weight: session.copied ? .bold : .medium))
                        .frame(width: 15)
                    Text(session.copied ? L10n.text("已复制") : L10n.text("复制图片"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(colorScheme == .dark ? Color(.canvas) : Color.white)
                .frame(width: 132, height: 34)
                .background(Color.accentColor, in: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.23), .black.opacity(0.055)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.85)
                }
                .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                .contentShape(shape)
                .animation(reduceMotion ? nil : Layout.fade, value: session.copied)
            }
            .buttonStyle(ShareCopyStyle())
            .keyboardShortcut("c")
            .accessibilityLabel(session.copied ? L10n.text("已复制图片") : L10n.text("复制图片"))
            .accessibilityIdentifier("shareCopyImage")
            .help("复制图片  ⌘C")
            .contextMenu {
                Button("复制图片") { session.copyImage() }
                Button("复制文字摘要") { session.copyText() }
            }
        }
        .disabled(session.card == nil)
        .padding(.horizontal, Layout.large)
        .padding(.vertical, 17)
    }
}

private struct ShareCopyStyle: ButtonStyle {
    @Environment(\.nekoReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.065 : (hovering && enabled ? 0.035 : 0))
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.98)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : Layout.press, value: configuration.isPressed)
            .animation(reduceMotion ? nil : Layout.press, value: hovering)
    }
}
