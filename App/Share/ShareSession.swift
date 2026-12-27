import AppKit
import SwiftUI

/// These are the only preferences that outlive the sheet. Preview runs never read or write them.
@Observable
final class SharePreferences {
    private let defaults: UserDefaults?
    var preset: ShareBackdropPreset {
        didSet { defaults?.set(preset.rawValue, forKey: ShareBackdropPreset.preferenceKey) }
    }
    var hideCost: Bool { didSet { defaults?.set(hideCost, forKey: "ShareHideCost") } }
    var hideModels: Bool { didSet { defaults?.set(hideModels, forKey: "ShareHideModels") } }
    var skipPrintAnimation: Bool { didSet { defaults?.set(skipPrintAnimation, forKey: "ShareSkipPrintAnimation") } }

    init(defaults: UserDefaults? = Launcher.preview ? nil : .standard) {
        self.defaults = defaults
        preset =
            defaults?.string(forKey: ShareBackdropPreset.preferenceKey).flatMap(ShareBackdropPreset.init(rawValue:))
            ?? .coralSunset
        hideCost = defaults?.bool(forKey: "ShareHideCost") ?? false
        hideModels = defaults?.bool(forKey: "ShareHideModels") ?? false
        skipPrintAnimation = defaults?.bool(forKey: "ShareSkipPrintAnimation") ?? false
    }
}

/// A single session crosses the print overlay and the sheet. The receipt, cached image
/// and completion feedback change together, independent of the dashboard clock.
@Observable
final class ShareSession: Identifiable {
    struct Card {
        let rendered: RenderedShareImage
        let image: NSImage
    }

    struct Notice {
        let message: String
        var error = false
        var url: URL?
    }

    let id = UUID()
    var zoomed = false
    var replaying = false
    var phase = SharePrintOverlay.Phase.printing
    let preferences: SharePreferences
    private(set) var source: ShareSource
    private(set) var receipt: ShareReceipt
    private(set) var card: Card?
    private(set) var renderError: String?
    private(set) var generation: UInt64 = 0
    private(set) var copied = false
    private(set) var notice: Notice?
    private let onSuccess: () -> Void

    var options: ShareOptions {
        didSet {
            guard oldValue != options else { return }
            if options.hideCost != oldValue.hideCost { preferences.hideCost = options.hideCost }
            if options.hideModels != oldValue.hideModels { preferences.hideModels = options.hideModels }
            rebuild()
        }
    }

    var preset: ShareBackdropPreset {
        didSet {
            guard oldValue != preset else { return }
            preferences.preset = preset
            render()
        }
    }

    init(source: ShareSource, preferences: SharePreferences, onSuccess: @escaping () -> Void) {
        self.source = source
        self.preferences = preferences
        self.onSuccess = onSuccess
        let options = ShareOptions(
            metric: source.selection.metric, hideCost: preferences.hideCost, hideModels: preferences.hideModels)
        self.options = options
        preset = preferences.preset
        receipt = ShareReceipt(source: source, options: options)
    }

    func regenerate(from snapshot: Snapshot, now: Date) {
        source = source.updated(with: snapshot, now: now)
        rebuild()
    }

    private func rebuild() {
        receipt = ShareReceipt(source: source, options: options)
        render()
    }

    func render() {
        invalidateFeedback()
        card = nil
        renderError = nil
        do {
            let rendered = try ShareCardRenderer.render(receipt: receipt, preset: preset)
            guard let image = rendered.makeNSImage() else { throw ShareExportError.renderFailed }
            card = Card(rendered: rendered, image: image)
        } catch {
            renderError = error.localizedDescription
        }
    }

    func invalidateFeedback() {
        generation &+= 1
        clearFeedback()
    }

    func clearFeedback() {
        copied = false
        notice = nil
    }

    func finish(_ result: Notice? = nil) {
        invalidateFeedback()
        if result?.error != true { onSuccess() }
        notice = result
        copied = result == nil
    }

    func copyImage(to pasteboard: NSPasteboard = ShareClipboard.destination) {
        guard let card else { return }
        if ShareClipboard.copyImage(card, to: pasteboard) {
            finish()
        } else {
            finish(Notice(message: L10n.text("复制图片失败，请重试。"), error: true))
        }
    }

    func copyText(to pasteboard: NSPasteboard = ShareClipboard.destination) {
        if ShareClipboard.copyText(receipt.plainTextSummary(), to: pasteboard) {
            finish(Notice(message: L10n.text("已复制文字摘要")))
        } else {
            finish(Notice(message: L10n.text("复制文字失败，请重试。"), error: true))
        }
    }

    func save(window: NSWindow?) async {
        guard let card else { return }
        invalidateFeedback()
        let requested = generation
        do {
            let outcome = try await ShareSaveExporter.savePNG(
                card.rendered, defaultFilename: receipt.suggestedFilename, window: window)
            guard requested == generation, case .saved(let url) = outcome else { return }
            finish(Notice(message: L10n.text("已保存 PNG"), url: url))
        } catch {
            guard requested == generation else { return }
            finish(Notice(message: error.localizedDescription, error: true))
        }
    }
}
