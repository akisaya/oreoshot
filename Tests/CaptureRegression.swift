import AppKit

extension Regression {
    @MainActor static func testRecordingTermination() async throws {
        let studio = Studio()
        let display = CaptureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 320, height: 200), scale: 1)
        let region = display.region(display.bounds)!
        var retries = 0
        let app = Application(studio: studio) {
            precondition(studio.recording == nil && !studio.busy)
            retries += 1
        }
        precondition(app.applicationShouldTerminate(NSApp) == .terminateNow)
        for alreadyStopped in [false, true] {
            let recording = ScreenRecording(region: region, format: .mp4)
            let before = retries
            var folder: URL?
            try await studio.withRecordingFile(recording) { file in
                folder = file.deletingLastPathComponent()
                if alreadyStopped { recording.stop() }
                precondition(app.applicationShouldTerminate(NSApp) == .terminateCancel && recording.stopping)
                precondition(app.applicationShouldTerminate(NSApp) == .terminateCancel)
                try await Task.sleep(for: .milliseconds(10))
                try Data([1, 2, 3]).write(to: file)
                precondition(studio.recording === recording && retries == before)
                precondition(app.applicationShouldTerminate(NSApp) == .terminateCancel)
            }
            precondition(!FileManager.default.fileExists(atPath: folder!.path))
            for _ in 0..<100 where retries == before { try await Task.sleep(for: .milliseconds(5)) }
            precondition(retries == before + 1 && app.applicationShouldTerminate(NSApp) == .terminateNow)
        }
        print("PASS repeated quit waits through recording stop, file export and cleanup, then retries once")
    }

    @MainActor static func testOwnWindows(photo: Photo) async throws {
        final class WheelView: NSView {
            var wheels = [NSEvent]()
            override func scrollWheel(with event: NSEvent) { wheels.append(event) }
        }
        let screen = NSScreen.main!.visibleFrame
        let rect = CGRect(x: screen.minX + 90, y: screen.minY + 90, width: 400, height: 240)
        let editor = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        editor.isReleasedWhenClosed = false
        editor.animationBehavior = .none
        let view = WheelView(frame: CGRect(origin: .zero, size: rect.size))
        editor.contentView = view
        editor.orderFrontRegardless()
        let studio = Studio()
        defer { studio.closePins(); editor.close() }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let display = CaptureDisplay(id: 99, frame: rect, scale: 1)
        let shot = Shot("Pin", photo: photo, placement: rect.insetBy(dx: 120, dy: 72))
        func waitForFront(_ window: NSWindow) async throws {
            for _ in 0..<100 {
                if NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == window.windowNumber { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            fatalError("Expected test window at the center of the selection")
        }
        studio.addPin(shot, pixels: photo.pixels)
        studio.addPin(shot, pixels: photo.pixels)
        let top = studio.pins.last!
        try await waitForFront(top)
        precondition(!CaptureWindow.visible().contains { $0.pid == getpid() })
        let session = CaptureSession()
        var outcome: CaptureOutcome?
        session.show([display], recording: .mp4, includeOwnWindows: true,
                     readScreens: { _ in fatalError("Recording selection must not read pixels") }) { outcome = $0 }
        let panel = await visiblePanel(on: display)
        precondition(!CaptureWindow.visible(includeOwnWindows: true).contains { $0.id == panel.windowNumber })
        session.updateHover(at: center)
        precondition(panel.selector.hover?.id == CGWindowID(top.windowNumber))
        func click(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: center), modifierFlags: [],
                               timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                               clickCount: 1, pressure: 1)!
        }
        panel.selector.mouseDown(with: click(.leftMouseDown))
        panel.selector.mouseUp(with: click(.leftMouseUp))
        session.startRecording()
        guard case .record(let selected, .mp4) = outcome else { fatalError("Expected pin recording") }
        precondition(selected.window?.id == CGWindowID(top.windowNumber) && selected.placement == top.frame)
        print("PASS hover and window recording choose the frontmost floating pin, excluding capture overlays")

        studio.togglePins()
        try await waitForFront(editor)
        let driver = ScrollDriver(hasControlAccess: { fatalError("Local wheel events need no control access") })
        precondition(driver.target(center, false) == nil)
        let target = driver.target(center, true)!
        precondition(target.id == editor.windowNumber)
        let region = display.region(display.bounds)!
        let capture = ScrollCapture(region: region, target: target, mode: .automatic,
                                    includeOwnWindows: true, driver: driver)
        defer { capture.stop(keep: false) }
        capture.update(ScrollProgress(status: .ready, height: region.height, thumbnail: nil))
        for _ in 0..<100 where view.wheels.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        precondition(view.wheels.count == 1 && view.wheels[0].scrollingDeltaY < 0)
        precondition(view.wheels[0].locationInWindow == editor.convertPoint(fromScreen: center))
        studio.togglePins()
        try await waitForFront(top)
        capture.update(ScrollProgress(status: .added, height: region.height + 50, thumbnail: nil))
        for _ in 0..<100 where capture.automatic == .running { try await Task.sleep(for: .milliseconds(10)) }
        precondition(capture.automatic == .windowChanged && view.wheels.count == 1)
        print("PASS auto-scroll targets the local editor at the correct point and stops when covered")
    }
}
