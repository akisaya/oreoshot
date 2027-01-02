import AppKit

enum ScrollMode {
    case manual, automatic
}

enum AutoScrollState {
    case manual, running, stationary, permission, windowChanged
}

struct ScrollDriver {
    var hasControlAccess: @MainActor () -> Bool = { CGPreflightPostEventAccess() }
    var openControlSettings: @MainActor () -> Void = {
        // Register OreoShot in Recent Requests only after the user opts in.
        _ = CGRequestPostEventAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    var target: @MainActor (CGPoint, Bool) -> CaptureWindow? = { point, includeOwnWindows in
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        return CaptureWindow.visible(includeOwnWindows: includeOwnWindows).first {
            $0.id == number && $0.frame.containsScreenPoint(point)
        }
    }
    var post: @MainActor (CGEvent, pid_t) -> Void = { event, pid in
        if pid == getpid() {
            guard let wheel = NSEvent(cgEvent: event) else { return }
            wheel.window?.sendEvent(wheel)
        } else {
            event.postToPid(pid)
        }
    }

    // Steps can be closer together than Quartz's default suppression interval.
    // Keep hardware input available throughout the capture, including clicks on
    // the pause and finish buttons. Don't change the shared event source.
    @MainActor private static let wheelSource: CGEventSource? = {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        source.localEventsSuppressionInterval = 0
        let pass: CGEventFilterMask = [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents]
        source.setLocalEventsFilterDuringSuppressionState(pass, state: .eventSuppressionStateSuppressionInterval)
        source.setLocalEventsFilterDuringSuppressionState(pass, state: .eventSuppressionStateRemoteMouseDrag)
        return source
    }()

    @MainActor
    static func downwardEvent(in region: CaptureRegion, target: CaptureWindow) -> CGEvent? {
        // Quartz wheel units are independent of our Retina image row count.
        // Leave plenty of overlap even in a small, partially pinned viewport.
        let step = Int32(min(110, max(8, region.sourceRect.height / 6)))
        guard let wheelSource, let screenTop = NSScreen.screens.first?.frame.maxY,
              let wheel = CGEvent(scrollWheelEvent2Source: wheelSource, units: .pixel, wheelCount: 1,
                                  wheel1: -step, wheel2: 0, wheel3: 0) else { return nil }

        // A process-directed event needs an AppKit window number. Use a mouse
        // event only as the carrier, converting it to a wheel before delivery.
        // AppKit doesn't know the foreign window's frame, so supply its local
        // top-left coordinates and compensate for the sender's screen Y flip.
        let clip = region.placement
        let point = CGPoint(x: clip.midX, y: clip.midY)
        guard target.frame.containsScreenPoint(point) else { return nil }
        let location: CGPoint
        if target.pid == getpid() {
            // AppKit already knows a local window's frame. Its wheel event
            // needs normal bottom-left window coordinates. Pins zoom on scroll.
            guard let window = NSApp.window(withWindowNumber: Int(target.id)), window.isVisible,
                  !(window is PinWindow) else { return nil }
            location = window.convertPoint(fromScreen: point)
        } else {
            location = CGPoint(x: point.x - target.frame.minX, y: screenTop - (target.frame.maxY - point.y))
        }
        guard let event = NSEvent.mouseEvent(
            with: .mouseMoved, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(target.id),
            context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        )?.cgEvent else { return nil }
        event.type = .scrollWheel
        guard event.type == .scrollWheel else { return nil }
        event.setSource(wheelSource)
        for field: CGEventField in [.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1,
                                    .scrollWheelEventPointDeltaAxis1, .scrollWheelEventIsContinuous] {
            event.setIntegerValueField(field, value: wheel.getIntegerValueField(field))
        }
        event.flags = []
        return event
    }
}
