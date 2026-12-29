import AppKit

/// A separate, nonactivating surface for each display. The overlay is never
/// sampled, so neither the crosshair nor the loupe can change the chosen color.
final class PickerPanel: NSPanel {
    private let image: CGImage
    private let surface = PickerSurface()
    private let reticle = NSImageView()
    private let lens = ColorLoupe()
    private(set) var pixel = CGPoint.zero
    var value: PickedColor? { lens.patch?.value }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(frame: CGRect, image: CGImage) {
        self.image = image
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
        canHide = false
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        acceptsMouseMovedEvents = true
        contentView = surface
        setFrame(frame, display: false)
        surface.wantsLayer = true
        let background = NSImageView(frame: surface.bounds)
        background.imageScaling = .scaleAxesIndependently
        background.image = NSImage(cgImage: image, size: frame.size)
        surface.addSubview(background)
        reticle.image = Self.crosshair
        reticle.frame.size = Self.crosshair.size
        surface.addSubview(reticle)
        surface.addSubview(lens)
        hideTarget()
    }

    private static let crosshair = NSImage(size: CGSize(width: 26, height: 26), flipped: false) { _ in
        let path = NSBezierPath()
        path.lineCapStyle = .round
        for (dx, dy): (CGFloat, CGFloat) in [(0, 1), (1, 0), (0, -1), (-1, 0)] {
            path.move(to: CGPoint(x: 13 + dx * 3.5, y: 13 + dy * 3.5))
            path.line(to: CGPoint(x: 13 + dx * 11, y: 13 + dy * 11))
        }
        path.lineWidth = 3
        NSColor.black.withAlphaComponent(0.8).setStroke()
        path.stroke()
        path.lineWidth = 1.25
        NSColor.white.setStroke()
        path.stroke()
        return true
    }

    func hideTarget() {
        reticle.isHidden = true
        lens.isHidden = true
    }

    func track(global point: CGPoint) {
        let x = floor((point.x - frame.minX) * CGFloat(image.width) / frame.width)
        let y = floor((frame.maxY - point.y) * CGFloat(image.height) / frame.height)
        move(to: CGPoint(x: x, y: y))
    }

    func move(to target: CGPoint) {
        let next = target.limited(to: CGRect(x: 0, y: 0, width: image.width - 1, height: image.height - 1))
        guard next != pixel || lens.isHidden else { return }
        guard let patch = ColorPatch(image: image, x: Int(next.x), y: Int(next.y)) else { return }
        pixel = next
        let center = CGPoint(x: (pixel.x + 0.5) * frame.width / CGFloat(image.width),
                             y: (pixel.y + 0.5) * frame.height / CGFloat(image.height))
        reticle.setFrameOrigin(CGPoint(x: center.x - 13, y: center.y - 13))
        lens.frame = colorPanelFrame(near: center, size: ColorLoupe.size, in: surface.bounds)
        lens.patch = patch
        reticle.isHidden = false
        lens.isHidden = false
    }
}

private final class PickerSurface: NSView {
    override var isFlipped: Bool { true }
    private static let clearCursor = NSCursor(image: NSImage(size: CGSize(width: 16, height: 16),
                                                            flipped: false) { _ in true }, hotSpot: .zero)
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: Self.clearCursor)
    }
}

@MainActor
final class PickerSession {
    private let panels: [PickerPanel]
    private var active: PickerPanel?
    private var lastPointer: CGPoint?
    private var completion: CheckedContinuation<NSColor?, Never>?

    init(panels: [PickerPanel]) {
        self.panels = panels
    }

    func run() async -> NSColor? {
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown
        ]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "q" { return event }
                self.key(code: event.keyCode)
            } else if event.type == .rightMouseUp {
                self.finish(nil)
            } else if event.type != .rightMouseDown {
                self.track(at: NSEvent.mouseLocation)
                if event.type == .leftMouseUp { self.finish(self.active?.value) }
            }
            return nil
        }
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(nil) }
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            NotificationCenter.default.removeObserver(observer)
            panels.forEach { $0.close() }
        }
        return await withCheckedContinuation { continuation in
            completion = continuation
            track(at: NSEvent.mouseLocation)
            panels.forEach { $0.orderFrontRegardless() }
            (active ?? panels.first)?.makeKey()
        }
    }

    func track(at point: CGPoint) {
        // A click after a keyboard nudge should keep the fine-tuned pixel.
        // AppKit's global Y increases upward, so the top edge belongs to this screen.
        guard point != lastPointer, let panel = panels.first(where: {
            $0.frame.minX <= point.x && point.x < $0.frame.maxX &&
            $0.frame.minY < point.y && point.y <= $0.frame.maxY
        }) else { return }
        lastPointer = point
        if panel !== active {
            active?.hideTarget()
            active = panel
        }
        panel.track(global: point)
    }

    private func key(code: UInt16) {
        switch code {
        case 53: finish(nil)
        case 36, 76: finish(active?.value)
        case 123...126:
            guard let active else { return }
            let dx: CGFloat = code == 123 ? -1 : code == 124 ? 1 : 0
            let dy: CGFloat = code == 126 ? -1 : code == 125 ? 1 : 0
            active.move(to: CGPoint(x: active.pixel.x + dx, y: active.pixel.y + dy))
        default: break
        }
    }

    private func finish(_ value: PickedColor?) {
        completion?.resume(returning: value?.color)
        completion = nil
    }
}
