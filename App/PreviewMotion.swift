#if DEBUG
    import AppKit
    import AVFoundation
    import ScreenCaptureKit
    import SwiftUI

    // Record only this build's own windows. No desktop, audio, credentials or user logs.
    @MainActor
    private final class PreviewRecorder: NSObject, SCRecordingOutputDelegate {
        private var finished = false
        private var failed = false

        nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
            Task { @MainActor in finished = true }
        }

        nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
            Task { @MainActor in failed = true }
        }

        func record(window: NSWindow, content: NSView? = nil, to url: URL, perform: () async throws -> Void)
            async throws
        {
            if #available(macOS 26.0, *), !window.occlusionState.contains(.visible),
                let view = content ?? window.contentView?.superview
            {
                try await recordView(view, to: url, perform: perform)
                return
            }
            let shareable = try await SCShareableContent.currentProcess
            guard let source = shareable.windows.first(where: { Int($0.windowID) == window.windowNumber }) else {
                // A visible status item can belong to a system-hosted window.
                if #available(macOS 26.0, *), let button = content as? NSStatusBarButton {
                    try await recordView(button, to: url, perform: perform)
                    return
                }
                throw CocoaError(.fileReadNoSuchFile)
            }
            let config = SCStreamConfiguration()
            config.width = 2 * Int(window.frame.width)
            config.height = 2 * Int(window.frame.height)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.ignoreGlobalClipSingleWindow = true
            let stream = SCStream(
                filter: SCContentFilter(desktopIndependentWindow: source),
                configuration: config, delegate: nil)
            let output = SCRecordingOutputConfiguration()
            output.outputURL = url
            try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: self))
            try await stream.startCapture()
            do {
                try await perform()
            } catch {
                try? await stream.stopCapture()
                throw error
            }
            try await stream.stopCapture()
            let deadline = ContinuousClock.now + .seconds(6)
            while !finished && !failed && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(40))
            }
            guard finished, !failed else { throw CocoaError(.fileWriteUnknown) }
            print("Recorded " + url.lastPathComponent)
        }

        // The window server may stop delivering frames for an occluded window.
        // Mirror the still-preview fallback and label these view-only replays.
        @available(macOS 26.0, *)
        private func recordView(_ view: NSView, to url: URL, perform: () async throws -> Void) async throws {
            let scale = view.bounds.height < 64 ? 2.0 : 1.0
            let width = max(64, Int(ceil(view.bounds.width * scale / 2)) * 2)
            let height = Int(ceil(view.bounds.height * scale / 2)) * 2
            let status = view as? NSStatusBarButton
            let prefix = status == nil ? "view-" : "artwork-"
            let destination = url.deletingLastPathComponent().appending(path: prefix + url.lastPathComponent)
            let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
            let input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                ])
            let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
            try writer.start()
            writer.startSession(atSourceTime: .zero)
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard
                let surface = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo)
            else { throw CocoaError(.fileWriteUnknown) }
            func frame() throws -> CVReadOnlyPixelBuffer {
                view.layoutSubtreeIfNeeded()
                if let status {
                    // The system highlight needs a live menu bar behind it. When occluded,
                    // capture the exact template supplied to AppKit, before system tinting.
                    guard let rep = status.image?.representations.first as? NSBitmapImageRep, let image = rep.cgImage
                    else { throw CocoaError(.fileWriteUnknown) }
                    surface.setFillColor(gray: 0.96, alpha: 1)
                    surface.fill(rect)
                    surface.draw(
                        image,
                        in: CGRect(
                            x: (width - image.width) / 2, y: (height - image.height) / 2,
                            width: image.width, height: image.height))
                } else {
                    surface.setFillColor(gray: 0.42, alpha: 1)
                    surface.fill(rect)
                    surface.saveGState()
                    surface.scaleBy(x: scale, y: scale)
                    view.displayIgnoringOpacity(view.bounds, in: NSGraphicsContext(cgContext: surface, flipped: false))
                    surface.restoreGState()
                }
                var buffer: CVPixelBuffer?
                guard let image = surface.makeImage(),
                    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
                        == kCVReturnSuccess,
                    let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess
                else {
                    throw CocoaError(.fileWriteUnknown)
                }
                guard
                    let context = CGContext(
                        data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                        space: colorSpace, bitmapInfo: bitmapInfo)
                else { CVPixelBufferUnlockBaseAddress(buffer, []); throw CocoaError(.fileWriteUnknown) }
                context.draw(image, in: rect)
                CVPixelBufferUnlockBaseAddress(buffer, [])
                return CVReadOnlyPixelBuffer(unsafeBuffer: buffer)
            }
            let start = ProcessInfo.processInfo.systemUptime
            let recording = Task { @MainActor in
                var frames = 0
                repeat {
                    let now = ProcessInfo.processInfo.systemUptime
                    let time = CMTime(seconds: frames == 0 ? 0 : now - start, preferredTimescale: 600)
                    let pixels = try autoreleasepool { try frame() }
                    try await receiver.append(pixels, with: time)
                    frames += 1
                    try? await Task.sleep(for: .milliseconds(16))
                } while !Task.isCancelled
                return frames
            }
            do {
                try await perform()
                recording.cancel()
                let frames = try await recording.value
                receiver.finish()
                await writer.finishWriting()
                guard frames > 1, writer.status == .completed else { throw CocoaError(.fileWriteUnknown) }
                print("View-only replay: \(destination.lastPathComponent), \(frames) frames")
            } catch {
                recording.cancel()
                writer.cancelWriting()
                throw error
            }
        }
    }

    extension AppPreviews {
        private static func recordShare(_ model: AppModel, window: NSWindow, directory: URL, mode: String) async throws
        {
            let before = model.selection
            defer {
                model.sharePrintRequest = nil
                model.shareStudioRequest = nil
                model.selection = before
                model.sharePreferences.hideCost = false
                model.sharePreferences.hideModels = false
                model.sharePreferences.preset = .coralSunset
            }
            model.page = .overview
            model.selection = UsageSelection()
            model.selection.selectPeriod(.week)
            model.selection.metric = .cost
            model.sharePreferences.preset = .seafoamTeal
            let reduced = Layout.previewReducedMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            try await Task.sleep(for: .milliseconds(500))
            try await PreviewRecorder().record(window: window, to: directory.appending(path: "share-\(mode).mp4")) {
                try await Task.sleep(for: .milliseconds(480))
                model.openShare()
                if reduced {
                    guard model.sharePrintRequest == nil else { throw CocoaError(.coderInvalidValue) }
                } else {
                    try await Task.sleep(for: .milliseconds(2850))
                    guard let print = model.sharePrintRequest, print.phase == .hanging else {
                        throw CocoaError(.coderInvalidValue)
                    }
                    print.phase = .tearing
                }
                try await Task.sleep(for: .milliseconds(1400))
                guard let session = model.shareStudioRequest, session.card != nil, window.attachedSheet != nil else {
                    throw CocoaError(.coderInvalidValue)
                }
                session.preset = .nekoIndigo
                try await Task.sleep(for: .milliseconds(750))
                session.options.hideCost = true
                try await Task.sleep(for: .milliseconds(850))
                session.options.hideModels = true
                try await Task.sleep(for: .milliseconds(780))
                session.preset = .obsidianInk
                try await Task.sleep(for: .milliseconds(850))
                session.zoomed = true
                try await Task.sleep(for: .milliseconds(1350))
                session.zoomed = false
                try await Task.sleep(for: .milliseconds(700))
                session.copyImage(to: pasteboard)
                guard session.copied else { throw CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(1950))
                guard !session.copied, model.selection.metric == .cost else { throw CocoaError(.coderInvalidValue) }
            }
        }

        static func recordMotion(_ delegate: AppDelegate, window: NSWindow, directory: URL, mode: String) async throws {
            let model = delegate.model
            let start = ContinuousClock.now
            func pause(_ ms: Int, _ event: String) async throws {
                try await Task.sleep(for: .milliseconds(ms))
                print("\(start.duration(to: .now)) \(event)")
            }
            let full = model.snapshot
            let preferences = model.preferences
            model.preferences.enabled = false
            model.snapshot = Snapshot()
            try await pause(400, "empty")
            guard let button = delegate.item?.button, let status = button.window else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            try await PreviewRecorder().record(
                window: status, content: button, to: directory.appending(path: "loading-\(mode).mp4")
            ) {
                model.isScanning = true
                try await pause(2000, "loading")
                model.isScanning = false
                try await pause(450, "idle")
            }
            model.preferences = preferences
            model.snapshot = full
            try await recordShare(model, window: window, directory: directory, mode: mode)
            try await pause(500, "closed receipt")
            model.page = .limits
            model.selectedAccount = "codex"
            let source = model.snapshot.quotas[0]
            let week = source.windows[0]
            var sample = source
            sample.accountFingerprint = "fixture"
            sample.codexOrigin = .appServer
            await model.accounts.read("codex") { sample }
            try await pause(400, "ready")
            try await PreviewRecorder().record(window: window, to: directory.appending(path: "window-\(mode).mp4")) {
                try await pause(520, "ring")
                model.accounts.display.quotaStyle = .ring
                try await pause(650, "number")
                model.accounts.display.quotaStyle = .number
                try await pause(450, "bars")
                model.accounts.display.quotaStyle = .bars
                try await pause(480, "refresh")
                await model.accounts.read("codex") {
                    try await pause(390, "success")
                    sample.windows = [
                        Quota.Window(name: "每周", used: 54, reset: week.reset, minutes: 10080, scope: "codex")!
                    ]
                    return sample
                }
                try await pause(650, "retry")
                await model.accounts.read("codex") {
                    try await pause(300, "failure")
                    throw CodexAccount.Failure.timeout
                }
                guard model.accounts.latest["codex"]?.windows.first?.remaining == 46 else {
                    throw CocoaError(.coderInvalidValue)
                }
                try await pause(720, "recover")
                await model.accounts.read("codex") { sample }
                try await pause(400, "close details")
                model.selectedAccount = nil
                try await pause(620, "overview")
                model.page = .overview
                try await pause(500, "source unavailable")
                model.snapshot.sources[.agy]?.failed = 2
                try await pause(620, "source recovered")
                model.snapshot.sources[.agy]?.failed = 0
                try await pause(720, "monthly trend")
                model.selection.trendPeriod = .week
                try await pause(500, "restore trend")
                model.selection.trendPeriod = .month
                try await pause(450, "open activity day")
                let day = Calendar.current.date(byAdding: .day, value: -3, to: model.report.today)!
                model.selection.openActivityDay(day)
                try await pause(620, "back to activity")
                model.selection.back()
                try await pause(620, "weekly habits")
                model.selection.metric = .cost
                try await pause(650, "tokens")
                model.selection.metric = .tokens
                try await pause(400, "quota")
                model.page = .limits
                try await pause(390, "interrupt")
                model.selectedAccount = "codex"
                try await pause(95, "switch")
                model.selectedAccount = "claude"
                try await pause(75, "close")
                model.selectedAccount = nil
                try await pause(450, "system")
                model.page = .system
                for (index, pressure) in [(61, MemoryPressure.warning), (62, .critical), (63, .normal)] {
                    try await pause(index == 63 ? 3000 : 1000, "memory \(pressure)")
                    model.monitor.preview([systemSample(index, pressure: pressure)])
                }
                try await pause(700, "settings")
                model.page = .settings
                try await pause(600, "done")
            }
            button.performClick(nil)
            try await pause(370, "popover")
            guard delegate.popover.isShown, let panel = delegate.popover.contentViewController?.view.window else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            try await PreviewRecorder().record(
                window: panel, content: delegate.popover.contentViewController?.view,
                to: directory.appending(path: "popover-\(mode).mp4")
            ) {
                try await pause(450, "popover refresh")
                await model.accounts.read("codex") {
                    try await pause(280, "popover success")
                    sample.windows = source.windows
                    return sample
                }
                model.monitor.preview([systemSample(64, pressure: .warning)])
                try await pause(850, "critical")
                model.monitor.preview([systemSample(65, pressure: .critical)])
                try await pause(3100, "recovered")
                model.monitor.preview([systemSample(66)])
                try await pause(550, "close")
            }
            await model.accounts.read("codex") {
                try await pause(85, "close during refresh")
                delegate.popover.close()
                try await pause(310, "response while closed")
                sample.windows = [
                    Quota.Window(name: "每周", used: 39, reset: week.reset, minutes: 10080, scope: "codex")!
                ]
                return sample
            }
            try await pause(360, "menu bar")
            let codexWeek = model.connections.first(where: { $0.id == "codex" })?.quota?.codexWeek(at: model.now)
            guard !delegate.popover.isShown, !model.popoverVisible, codexWeek?.remaining == 61 else {
                throw CocoaError(.coderInvalidValue)
            }
            if let status = button.window {
                try await PreviewRecorder().record(
                    window: status, content: button, to: directory.appending(path: "status-\(mode).mp4")
                ) {
                    try await pause(470, "open")
                    button.performClick(nil)
                    try await pause(800, "close")
                    let updatedWeek = model.connections.first(where: { $0.id == "codex" })?.quota?.codexWeek(
                        at: model.now)
                    guard delegate.popover.isShown, model.popoverVisible, updatedWeek?.remaining == 61 else {
                        throw CocoaError(.coderInvalidValue)
                    }
                    button.performClick(nil)
                    try await pause(360, "settled")
                    // AppKit can still be completing the close animation after willClose.
                    let deadline = ContinuousClock.now + .seconds(1)
                    while delegate.popover.isShown && !model.popoverVisible && ContinuousClock.now < deadline {
                        try await Task.sleep(for: .milliseconds(40))
                    }
                    guard !delegate.popover.isShown, !model.popoverVisible else {
                        print("Popover after close: shown=\(delegate.popover.isShown), visible=\(model.popoverVisible)")
                        throw CocoaError(.coderInvalidValue)
                    }
                }
            } else {
                print("A separate status window is unavailable for capture.")
            }
        }
    }
#endif
