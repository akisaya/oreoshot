import AppKit
import ScreenCaptureKit
import SwiftUI

// ScreenCaptureKit delivers frames on a serial queue, never on the UI thread.
final class RecordingOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "studio.oreoshot.mac.frames", qos: .userInitiated)
    private let encoder: ClipEncoder
    private let interrupted: @MainActor (Error) -> Void
    private var firstTime: CMTime?
    private var firstArrival: TimeInterval?
    private var failure: Error?
    private var closed = false

    init(encoder: ClipEncoder, interrupted: @escaping @MainActor (Error) -> Void) {
        self.encoder = encoder
        self.interrupted = interrupted
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in interrupted(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, !closed, failure == nil,
              let attributes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attributes.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw), status == .complete || status == .started,
              let buffer = sample.imageBuffer, sample.presentationTimeStamp.isNumeric else { return }
        let time = sample.presentationTimeStamp
        if firstTime == nil {
            firstTime = time
            firstArrival = ProcessInfo.processInfo.systemUptime
        }
        guard let firstTime else { return }
        do { try encoder.append(buffer, seconds: (time - firstTime).seconds) }
        catch {
            failure = error
            Task { @MainActor in interrupted(error) }
        }
    }

    func finish(save: Bool, at time: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                closed = true
                guard save, failure == nil else {
                    encoder.cancel()
                    if let failure { continuation.resume(throwing: failure) }
                    else { continuation.resume() }
                    return
                }
                encoder.finish(seconds: time - (firstArrival ?? time)) { error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
        }
    }
}

@MainActor
final class ScreenRecording: ObservableObject {
    let region: CaptureRegion
    let format: RecordingFormat
    @Published private(set) var started: Date?
    @Published private(set) var stopping = false
    private var completion: CheckedContinuation<Bool, Never>?
    private var interruption: Error?
    private var shouldSave = false
    private var endTime: TimeInterval = 0
    private var panel: NSPanel?
    private var outline: NSPanel?

    init(region: CaptureRegion, format: RecordingFormat) {
        self.region = region
        self.format = format
    }

    func stop(save: Bool = true) {
        guard !stopping else { return }
        stopping = true
        endTime = ProcessInfo.processInfo.systemUptime
        shouldSave = save && started != nil
        completion?.resume(returning: shouldSave)
        completion = nil
    }

    func run(url: URL, makeFilter: () async throws -> SCContentFilter) async throws -> Bool {
        let size = format.dimensions(region)
        guard size.width >= 16, size.height >= 16 else { throw RecordingError.tooSmall }
        showPanel()
        defer {
            panel?.close()
            panel = nil
            outline?.close()
            outline = nil
        }
        let filter = try await makeFilter()
        if stopping { return false }
        let config = region.configuration(cursor: true)
        config.width = size.width
        config.height = size.height
        config.queueDepth = 4
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(format.fps))
        config.shouldBeOpaque = true
        config.preservesAspectRatio = true

        let encoder = try ClipEncoder(url: url, format: format, width: size.width, height: size.height)
        let output = RecordingOutput(encoder: encoder) { [weak self] error in
            guard let self, !self.stopping else { return }
            self.interruption = error
            self.stop()
        }
        let stream = SCStream(filter: filter, configuration: config, delegate: output)
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
        } catch {
            try? await output.finish(save: false, at: 0)
            throw error
        }
        let save = await withCheckedContinuation { continuation in
            if stopping { continuation.resume(returning: shouldSave) }
            else {
                started = Date()
                completion = continuation
            }
        }
        do { try await stream.stopCapture() }
        catch { if interruption == nil && save { interruption = error } }
        try? stream.removeStreamOutput(output, type: .screen)
        do { try await output.finish(save: save, at: endTime) }
        catch { throw interruption ?? error }
        if !save, let interruption { throw interruption }
        return save
    }

    var interruptionMessage: String? { interruption?.localizedDescription }

    private func showPanel() {
        let clip = region.placement
        let screen = NSScreen.screens.first { $0.frame == region.display.frame }
        let available = screen?.visibleFrame ?? region.display.frame
        if region.window == nil {
            let border = RecordingOutline(contentRect: clip.insetBy(dx: -2, dy: -2),
                                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            border.isReleasedWhenClosed = false
            border.animationBehavior = .none
            border.hidesOnDeactivate = false
            border.isOpaque = false
            border.backgroundColor = .clear
            border.ignoresMouseEvents = true
            border.hasShadow = false
            border.level = .floating
            border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            border.contentView?.wantsLayer = true
            border.contentView?.layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.85).cgColor
            border.contentView?.layer?.borderWidth = 2
            border.orderFrontRegardless()
            outline = border
        }
        let size = RecordingControl.size
        let x = max(available.minX + 8, min(clip.maxX - size.width, available.maxX - size.width - 8))
        let below = clip.minY - size.height - 10
        let above = clip.maxY + 10
        let y = below >= available.minY + 8 ? below :
            (above + size.height < available.maxY - 8 ? above : available.maxY - size.height - 10)
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: RecordingControl(recording: self))
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

private final class RecordingOutline: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private struct RecordingControl: View {
    static let size = CGSize(width: 260, height: 46)
    @ObservedObject var recording: ScreenRecording

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Color.red).frame(width: 9, height: 9)
            if recording.stopping {
                Text("结束中")
            } else if let start = recording.started {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    let s = max(0, Int(context.date.timeIntervalSince(start)))
                    Text(String(format: "%02d:%02d", s / 60, s % 60)).monospacedDigit()
                }
            } else { Text("准备中") }
            Text(recording.format.rawValue.uppercased()).foregroundStyle(.secondary).font(.caption.bold())
            Spacer(minLength: 0)
            Button { recording.stop() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill")
                    Text("停止")
                }.fixedSize().padding(.horizontal, 10).frame(height: 28)
                    .background(Color.red.opacity(0.88), in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).disabled(recording.started == nil || recording.stopping)
            Button { recording.stop(save: false) } label: {
                Image(systemName: "trash").frame(width: 22, height: 28)
            }.buttonStyle(.plain).help("放弃本次录制").disabled(recording.stopping)
        }
        .padding(.horizontal, 13).frame(width: Self.size.width, height: Self.size.height)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .background(Color(red: 0.115, green: 0.115, blue: 0.14), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.22)))
        .environment(\.colorScheme, .dark)
    }
}
