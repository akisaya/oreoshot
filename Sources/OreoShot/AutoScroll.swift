import AppKit

enum ScrollMode {
    case manual, automatic
}

enum AutoScrollState {
    case manual, running, stationary, permission, windowChanged
}

struct ScrollDriver {
    var authorize: @MainActor () -> Bool = {
        CGPreflightPostEventAccess() || CGRequestPostEventAccess()
    }
    var target: @MainActor (CGPoint) -> CaptureWindow? = { point in
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        return CaptureWindow.visible().first { $0.id == number && $0.frame.containsScreenPoint(point) }
    }
    var post: @MainActor (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }

    static func downwardEvent(in region: CaptureRegion) -> CGEvent? {
        // Quartz wheel units are independent of our Retina image row count.
        // Leave plenty of overlap even in a small, partially pinned viewport.
        let step = Int32(min(110, max(8, region.sourceRect.height / 6)))
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: -step, wheel2: 0, wheel3: 0) else { return nil }
        let display = CGDisplayBounds(region.display.id)
        event.location = CGPoint(x: display.minX + region.sourceRect.midX, y: display.minY + region.sourceRect.midY)
        event.flags = []
        return event
    }
}
