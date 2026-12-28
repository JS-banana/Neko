import AppKit
import CoreTransferable
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum ShareExportError: LocalizedError, Sendable {
    case renderFailed
    case encoderFailed
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .renderFailed: L10n.text("无法生成分享小票图片。")
        case .encoderFailed: L10n.text("无法编码 PNG 图片数据。")
        case .writeFailed: L10n.text("写入 PNG 图片失败，请检查磁盘空间与权限。")
        }
    }
}

nonisolated struct RenderedShareImage: Sendable {
    let pngData: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let scale: CGFloat

    var logicalSize: CGSize {
        CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
    }

    @MainActor
    func makeNSImage() -> NSImage? {
        guard let image = NSImage(data: pngData) else { return nil }
        image.size = logicalSize
        return image
    }
}

enum ShareCardRenderer {
    static func render(
        receipt: ShareReceipt,
        preset: ShareBackdropPreset,
        scale: CGFloat = 2
    ) throws -> RenderedShareImage {
        let content = ShareCardCanvasView(receipt: receipt, preset: preset)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.colorScheme, .light)
            .environment(\.locale, L10n.locale)
            .environment(\.displayScale, scale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: ShareCardCanvasView.logicalWidth, height: nil)
        renderer.scale = scale
        renderer.isOpaque = true
        renderer.colorMode = .nonLinear

        guard let cgImage = renderer.cgImage else {
            throw ShareExportError.renderFailed
        }

        let pngData = try encodePNG(cgImage, scale: scale)
        return RenderedShareImage(
            pngData: pngData,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            scale: scale
        )
    }

    /// Encodes a CGImage into 8-bit sRGB PNG with explicit DPI metadata (`72 * scale`) and clean software tag.
    nonisolated static func encodePNG(_ cgImage: CGImage, scale: CGFloat) throws -> Data {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil)
        else {
            throw ShareExportError.encoderFailed
        }
        let dpi = 72.0 * Double(scale)
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyPNGSoftware: "Neko"
            ],
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ShareExportError.writeFailed
        }
        return buffer as Data
    }
}

// MARK: - Clipboard

enum ShareClipboard {
    // Optional isolation for exercising real menu commands in interactive previews.
    #if DEBUG
        static let testBoard: NSPasteboard? =
            Launcher.preview && ProcessInfo.processInfo.environment["NEKO_TEST_PASTEBOARD"] == "1"
            ? .withUniqueName() : nil
    #endif
    static var destination: NSPasteboard {
        #if DEBUG
            if let testBoard { return testBoard }
        #endif
        return .general
    }

    /// Offer only image formats so chat apps paste an image instead of a file or text.
    @discardableResult
    static func copyImage(_ card: ShareSession.Card, to pasteboard: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        guard item.setData(card.rendered.pngData, forType: .png) else { return false }
        if let tiff = card.image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    @discardableResult
    static func copyText(_ text: String, to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

// MARK: - Drag-and-Drop Transferable (WeChat / Finder / Desktop)

nonisolated struct ShareCardTransferable: Transferable, Sendable {
    let pngData: Data
    let baseFilename: String

    static var transferRepresentation: some TransferRepresentation {
        // FileRepresentation comes first so Finder, Desktop, and WeChat Mac receive a named PNG file.
        FileRepresentation(exportedContentType: .png) { item in
            let transfer = try ShareTempFiles.writeTemporaryPNG(
                data: item.pngData,
                baseFilename: item.baseFilename
            )
            return SentTransferredFile(transfer.fileURL)
        }
        DataRepresentation(exportedContentType: .png) { item in
            item.pngData
        }
    }
}

// MARK: - Save PNG Panel

enum ShareSaveExporter {
    enum Outcome: Equatable {
        case saved(URL)
        case cancelled
    }

    static func savePNG(
        _ rendered: RenderedShareImage,
        defaultFilename: String,
        window: NSWindow?
    ) async throws -> Outcome {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(ShareTempFiles.sanitizedFilename(defaultFilename)).png"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.prompt = L10n.text("保存")

        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = await panel.begin()
        }

        guard response == .OK, let url = panel.url else {
            return .cancelled
        }

        panel.orderOut(nil)
        do { try rendered.pngData.write(to: url, options: .atomic) } catch { throw ShareExportError.writeFailed }
        return .saved(url)
    }
}

// AppKit requires show(relativeTo:of:preferredEdge:) during mouseDown. Keep an actual
// NSButton for activation and keyboard access while SwiftUI supplies the shared button face.
struct ShareSystemPickerButton: NSViewRepresentable {
    let session: ShareSession

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.triggerShare(_:)))
        button.isBordered = false
        button.sendAction(on: [.leftMouseDown])
        button.setAccessibilityLabel(L10n.text("分享"))
        button.setAccessibilityIdentifier("shareSystemPicker")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.isEnabled = context.environment.isEnabled && session.card != nil
    }

    final class Coordinator: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
        private struct Transfer {
            let directory: URL?
            let generation: UInt64
        }
        private let session: ShareSession
        private var picker: NSSharingServicePicker?
        private var pending: Transfer?
        private var inFlight: [ObjectIdentifier: Transfer] = [:]
        private weak var button: NSButton?

        init(session: ShareSession) { self.session = session }

        @objc func triggerShare(_ sender: NSButton) {
            guard let card = session.card, picker == nil else { return }
            session.invalidateFeedback()
            button = sender
            let receipt = session.receipt
            let file = try? ShareTempFiles.writeTemporaryPNG(
                data: card.rendered.pngData, baseFilename: receipt.suggestedFilename)
            let items: [Any]
            if let file {
                items = [
                    NSPreviewRepresentingActivityItem(
                        item: file.fileURL, title: receipt.previewTitle, image: card.image,
                        icon: NSApp.applicationIconImage)
                ]
            } else {
                items = [card.image]
            }
            let picker = NSSharingServicePicker(items: items)
            picker.delegate = self
            self.picker = picker
            pending = Transfer(directory: file?.directoryURL, generation: session.generation)
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }

        nonisolated func sharingServicePicker(
            _ sharingServicePicker: NSSharingServicePicker,
            delegateFor sharingService: NSSharingService
        ) -> (any NSSharingServiceDelegate)? {
            MainActor.assumeIsolated { self }
        }

        nonisolated func sharingServicePicker(
            _ sharingServicePicker: NSSharingServicePicker,
            didChoose service: NSSharingService?
        ) {
            let key = service.map { ObjectIdentifier($0) }
            MainActor.assumeIsolated {
                guard let transfer = pending else { return }
                picker = nil
                pending = nil
                if let key {
                    inFlight[key] = transfer
                } else {
                    ShareTempFiles.removeTransfer(at: transfer.directory)
                }
            }
        }

        nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
            let key = ObjectIdentifier(sharingService)
            let title = sharingService.title
            MainActor.assumeIsolated {
                guard let transfer = inFlight.removeValue(forKey: key) else { return }
                if transfer.generation == session.generation {
                    session.finish(.init(message: L10n.text("已通过 \(title) 分享")))
                }
                if let directory = transfer.directory {
                    // Some sharing extensions read the file shortly after reporting success.
                    Task {
                        try? await Task.sleep(for: .seconds(60))
                        ShareTempFiles.removeTransfer(at: directory)
                    }
                }
            }
        }

        nonisolated func sharingService(
            _ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error
        ) {
            let key = ObjectIdentifier(sharingService)
            MainActor.assumeIsolated {
                guard let transfer = inFlight.removeValue(forKey: key) else { return }
                ShareTempFiles.removeTransfer(at: transfer.directory)
                let failure = error as NSError
                if transfer.generation == session.generation,
                    !(failure.domain == NSCocoaErrorDomain && failure.code == NSUserCancelledError)
                {
                    session.finish(.init(message: failure.localizedDescription, error: true))
                }
            }
        }

        nonisolated func sharingService(
            _ sharingService: NSSharingService, sourceWindowForShareItems items: [Any],
            sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>
        ) -> NSWindow? {
            MainActor.assumeIsolated { button?.window }
        }
    }
}
