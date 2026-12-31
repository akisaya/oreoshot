import AppKit

/// NSMenu consumes releases in its own tracking loop, before local event
/// monitors run. Its normal action arrives only after the selection animation.
@MainActor
final class CaptureMenuApplication: NSApplication {
    weak var trackingMenu: NSMenu?
    var captureActions = Set<Selector>()

    override func nextEvent(matching mask: NSEvent.EventTypeMask, until expiration: Date?,
                            inMode mode: RunLoop.Mode, dequeue flag: Bool) -> NSEvent? {
        let event = super.nextEvent(matching: mask, until: expiration, inMode: mode, dequeue: flag)
        return filterMenuEvent(event, inMode: mode, dequeue: flag)
    }

    func filterMenuEvent(_ event: NSEvent?, inMode mode: RunLoop.Mode, dequeue flag: Bool) -> NSEvent? {
        guard flag, mode == .eventTracking, let event, event.type == .leftMouseUp,
              let menu = trackingMenu, let item = menu.highlightedItem,
              let action = item.action, captureActions.contains(action),
              item.isEnabled, !item.isHidden, item.menu === menu else { return event }

        // Highlight can lag a drag out of the menu. When the row geometry is
        // unavailable, leave the entire interaction to AppKit.
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        guard item.accessibilityFrame().contains(point) else { return event }

        menu.cancelTrackingWithoutAnimation()
        // Let the tracking loop unwind before starting the capture. Resolve
        // the same item again because the status menu is rebuilt on opening.
        DispatchQueue.main.async {
            guard item.menu === menu, item.isEnabled, !item.isHidden, item.action == action else { return }
            menu.performActionForItem(at: menu.index(of: item))
        }
        return nil
    }
}
