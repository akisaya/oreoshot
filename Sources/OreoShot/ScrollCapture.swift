import AppKit
import ScreenCaptureKit
import SwiftUI

struct ScrollProgress {
    let status: ScrollStatus
    let height: Int
    let thumbnail: CGImage?
}

// ScreenCaptureKit owns the input buffers. Process one at a time on its
// delivery queue and only pass a small, independent preview to the UI.
private final class ScrollOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "studio.oreoshot.mac.scroll", qos: .userInitiated)
    private let stitcher: ScrollStitcher
    private let update: @MainActor (ScrollProgress) -> Void
    private let interrupted: @MainActor (Error) -> Void
    private var last: ScrollProgress?
    private var closed = false

    init(stitcher: ScrollStitcher, update: @escaping @MainActor (ScrollProgress) -> Void,
         interrupted: @escaping @MainActor (Error) -> Void) {
        self.stitcher = stitcher
        self.update = update
        self.interrupted = interrupted
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in interrupted(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !closed, sample.isValid,
              let attributes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attributes.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw),
              status == .complete || status == .started, let buffer = sample.imageBuffer else { return }
        do {
            let state = try stitcher.append(buffer)
            if state == .limit { closed = true }
            guard state != last?.status || stitcher.height != last?.height else { return }
            let thumbnail = stitcher.height == last?.height ? last?.thumbnail : stitcher.preview()
            let next = ScrollProgress(status: state, height: stitcher.height, thumbnail: thumbnail)
            last = next
            Task { @MainActor in update(next) }
        } catch {
            closed = true
            Task { @MainActor in interrupted(error) }
        }
    }

    func finish(keep: Bool) async throws -> CGImage? {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                closed = true
                do { continuation.resume(returning: keep ? try stitcher.result() : nil) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
}

@MainActor
final class ScrollCapture: ObservableObject {
    let region: CaptureRegion
    private let includeOwnWindows: Bool
    private let driver: ScrollDriver
    private let target: CaptureWindow?
    private let startMode: ScrollMode
    private var transition: ScrollTransition?
    @Published private(set) var automatic: AutoScrollState = .manual
    @Published var showsPermissionAlert = false
    @Published var showsPreview = false
    private var scrollTask: Task<Void, Never>?
    @Published private(set) var progress: ScrollProgress?
    @Published private(set) var stopping = false
    private(set) var interruption: Error?
    private var completion: CheckedContinuation<Void, Never>?
    private var keep = false
    var canFinish: Bool { progress != nil && !stopping }

    init(region: CaptureRegion, target: CaptureWindow?, mode: ScrollMode,
         transition: ScrollTransition? = nil, includeOwnWindows: Bool = false,
         driver: ScrollDriver = ScrollDriver()) {
        startMode = mode
        self.target = target
        self.region = region
        self.includeOwnWindows = includeOwnWindows
        self.driver = driver
        self.transition = transition
        transition?.onCancel { [weak self] in self?.stop(keep: false) }
    }

    func update(_ next: ScrollProgress) {
        guard !stopping else { return }
        let previous = progress
        progress = next
        if previous == nil {
            transition?.reveal { [weak self] in
                guard let self else { return }
                self.transition = nil
                if self.automatic == .running { self.beginAutomatic() }
            }
        }
        if next.status == .limit { pause(.manual); return }
        // A manual capture never checks for event-posting access. Only start
        // once, with the original pixels already stored by the stitcher.
        if previous == nil, startMode == .automatic, next.status == .ready {
            toggleAutomatic()
        } else if let previous, next.height > previous.height, automatic != .running, !showsPermissionAlert {
            // Manual input can also take over after a stall or permission hint.
            automatic = .manual
        }
    }

    private var canStartAutomatic: Bool {
        canFinish && !showsPermissionAlert && progress?.status != .limit && progress?.status != .lost
    }
    var canToggle: Bool { automatic == .running ? canFinish : canStartAutomatic }

    private func pause(_ state: AutoScrollState) {
        scrollTask?.cancel()
        scrollTask = nil
        if showsPermissionAlert { showsPermissionAlert = false }
        automatic = state
    }

    func handleEscape() {
        if showsPermissionAlert { continueManually() }
        else { stop(keep: false) }
    }

    func continueManually() {
        pause(.manual)
    }

    func openControlSettings() {
        guard !stopping, automatic == .permission else { return }
        showsPermissionAlert = false
        driver.openControlSettings()
    }

    func toggleAutomatic() {
        if automatic == .running { pause(.manual); return }
        guard canStartAutomatic else { return }
        // WindowServer can still hit-test the outgoing overlay for a frame
        // after ignoresMouseEvents changes. Show the chosen mode immediately,
        // but validate the target and send input only after dismissal.
        if transition != nil { automatic = .running; return }
        beginAutomatic()
    }

    private func beginAutomatic() {
        guard canStartAutomatic else { pause(.manual); return }
        let point = CGPoint(x: region.placement.midX, y: region.placement.midY)
        guard let target, driver.target(point, includeOwnWindows) == target else { automatic = .windowChanged; return }
        guard target.pid == getpid() || driver.hasControlAccess() else {
            automatic = .permission
            showsPermissionAlert = true
            return
        }
        if automatic != .running { automatic = .running }
        scrollTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.canFinish, let before = self.progress {
                guard self.driver.target(point, self.includeOwnWindows) == target,
                      let event = ScrollDriver.downwardEvent(in: self.region, target: target) else {
                    self.pause(.windowChanged)
                    return
                }
                self.driver.post(event, target.pid)
                // Give smooth scrolling time to settle. Another step is safe
                // only after the stitcher actually accepted new content.
                for tick in 1...16 {
                    do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
                    guard let now = self.progress else { return }
                    if tick >= 3, now.height > before.height, now.status == .added { break }
                    if tick == 16 {
                        self.pause(now.status == .lost || now.status == .revisiting ? .manual : .stationary)
                        return
                    }
                }
            }
        }
    }

    func stop(keep: Bool = true) {
        guard !stopping, !keep || canFinish else { return }
        pause(.manual)
        self.keep = keep
        stopping = true
        completion?.resume()
        completion = nil
    }

    private func interrupt(_ error: Error) {
        guard !stopping else { return }
        interruption = error
        stop(keep: canFinish)
    }

    var configuration: SCStreamConfiguration {
        let config = region.configuration(cursor: false)
        config.queueDepth = 4
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.shouldBeOpaque = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 20)
        return config
    }

    func run() async throws -> CGImage? {
        // Also release the selection on permission failure, cancellation or
        // timeout before a usable frame arrives.
        defer { transition?.dismiss() }
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permission }
        let stitcher = try ScrollStitcher(width: region.width, height: region.height)
        let outline = CaptureOutline(clip: region.placement, color: NSColor(rgb: 0x8275FF))
        let panel = ScrollPanel(capture: self)
        outline.orderFrontRegardless()
        panel.present()
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard let self, event.window === panel, !event.modifierFlags.contains(.command) else { return event }
            switch event.keyCode {
            case 53: self.handleEscape()
            case 36, 76: if !event.isARepeat { self.stop() }
            case 49: if !event.isARepeat { self.toggleAutomatic() }
            default: return event
            }
            return nil
        }
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let display = self.region.display
                if !CaptureDisplay.connected.contains(where: {
                    $0.id == display.id && $0.frame == display.frame && $0.scale == display.scale
                }) { self.interrupt(CaptureError.display) }
            }
        }
        defer {
            pause(.manual)
            if let monitor { NSEvent.removeMonitor(monitor) }
            NotificationCenter.default.removeObserver(observer)
            panel.dismiss()
            outline.close()
        }

        // Build the display exclusion filter after ordering the HUD. Even
        // the fallback that excludes individual windows will omit all panels.
        let filter = try await region.filter(includeOwnWindows: includeOwnWindows)
        if stopping {
            if let interruption { throw interruption }
            return nil
        }
        let output = ScrollOutput(stitcher: stitcher, update: { [weak self] in self?.update($0) },
                                  interrupted: { [weak self] in self?.interrupt($0) })
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        defer { try? stream.removeStreamOutput(output, type: .screen) }
        try await stream.startCapture()
        let timeout = Task { [weak self] in
            try await Task.sleep(for: .seconds(5))
            if self?.progress == nil { self?.interrupt(ScrollError.noFrame) }
        }
        if !stopping { await withCheckedContinuation { completion = $0 } }
        timeout.cancel()
        // Drain any frames already enqueued before returning the finished bitmap.
        do { try await stream.stopCapture() }
        catch { if keep && interruption == nil { interruption = error } }
        let result = try await output.finish(keep: keep)
        if result == nil, let interruption { throw interruption }
        return result
    }
}
