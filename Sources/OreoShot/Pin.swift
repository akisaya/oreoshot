import AppKit

final class PinWindow: NSPanel, Identifiable {
    enum Action { case edit, copy, save, close }
    let shot: Shot
    let pixels: CGImage
    let id = UUID()
    let original: CGSize
    var onAction: ((Action) -> Void)?
    var hoverChanged: (() -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(shot: Shot, pixels: CGImage, offset: Int) {
        self.shot = shot.duplicate()
        self.pixels = pixels
        let screens = NSScreen.screens
        let pointer = NSEvent.mouseLocation
        let screen = screens.first(where: { $0.frame.containsScreenPoint(pointer) }) ?? NSScreen.main ?? screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = shot.placement.flatMap { place -> CGRect? in
            guard let target = screens.first(where: { $0.frame.intersects(place) }) else { return nil }
            guard shot.swapsAxes, !target.frame.contains(place) else { return place }
            let fit = min(1, target.frame.width / place.width, target.frame.height / place.height)
            let w = place.width * fit, h = place.height * fit
            return CGRect(x: max(target.frame.minX, min(place.midX - w/2, target.frame.maxX - w)),
                          y: max(target.frame.minY, min(place.midY - h/2, target.frame.maxY - h)), width: w, height: h)
        }
        let ratio = min(1 / (screen?.backingScaleFactor ?? 1), visible.width * 0.64 / CGFloat(pixels.width),
                        visible.height * 0.64 / CGFloat(pixels.height))
        original = origin?.size ?? CGSize(width: CGFloat(pixels.width) * ratio, height: CGFloat(pixels.height) * ratio)
        let delta = CGFloat(offset % 6) * 18
        let rect = origin ?? CGRect(x: visible.midX - original.width / 2 + delta,
                                    y: visible.midY - original.height / 2 - delta, width: original.width, height: original.height)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        animationBehavior = .none
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        title = shot.title
        contentView = PinView(image: NSImage(cgImage: pixels, size: original))
        setFrame(rect, display: true)
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: self)
    }

    @objc private func visibilityChanged() {
        if !occlusionState.contains(.visible) { (contentView as? PinView)?.resetHover() }
        hoverChanged?()
    }

    func resize(_ factor: CGFloat) {
        guard let screen else { return }
        let maxScale = min(screen.frame.width / original.width, screen.frame.height / original.height)
        let minScale = min(1, 48 / max(original.width, original.height))
        let scale = max(minScale, min(factor, maxScale))
        let w = original.width * scale, h = original.height * scale
        let x = max(screen.frame.minX, min(frame.midX - w / 2, screen.frame.maxX - w))
        let y = max(screen.frame.minY, min(frame.midY - h / 2, screen.frame.maxY - h))
        setFrame(CGRect(x: x, y: y, width: w, height: h), display: true)
        (contentView as? PinView)?.refreshHover()
    }
}

// Work in screen coordinates so moving the window origin during a drag
// never changes the distance measured from the initial mouse-down.
struct PinResize {
    let frame: CGRect
    let start: CGPoint
    let x: CGFloat
    let y: CGFloat

    init?(frame: CGRect, point: CGPoint) {
        func edge(_ value: CGFloat, _ lower: CGFloat, _ size: CGFloat) -> CGFloat {
            let margin = min(7, size / 4)
            if value <= lower + margin { return -1 }
            if value >= lower + size - margin { return 1 }
            return 0
        }
        self.frame = frame
        start = point
        x = edge(point.x, frame.minX, frame.width)
        y = edge(point.y, frame.minY, frame.height)
        if x == 0 && y == 0 { return nil }
    }

    var directionSymbol: String {
        if y == 0 { return "arrow.left.and.right" }
        if x == 0 { return "arrow.up.and.down" }
        return x == y ? "arrow.up.right.and.arrow.down.left" : "arrow.up.left.and.arrow.down.right"
    }

    @MainActor var cursor: NSCursor {
        if y == 0 { return .resizeLeftRight }
        if x == 0 { return .resizeUpDown }
        if #available(macOS 15, *) {
            let corner: NSCursor.FrameResizePosition = y < 0
                ? (x < 0 ? .bottomLeft : .bottomRight)
                : (x < 0 ? .topLeft : .topRight)
            return .frameResize(position: corner, directions: .all)
        }
        return x == y ? Self.rising : Self.falling
    }

    // macOS 14 has no public diagonal resize cursors. Outline the arrows so
    // they remain legible over both light and dark screenshots.
    @MainActor private static let rising = diagonalCursor(rising: true)
    @MainActor private static let falling = diagonalCursor(rising: false)

    @MainActor private static func diagonalCursor(rising: Bool) -> NSCursor {
        let image = NSImage(size: CGSize(width: 20, height: 20), flipped: false) { _ in
            let path = NSBezierPath()
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: rising ? y : 20-y) }
            path.move(to: point(3, 3))
            path.line(to: point(17, 17))
            for (tip, end): (CGFloat, CGFloat) in [(3, 9), (17, 11)] {
                path.move(to: point(tip, end))
                path.line(to: point(tip, tip))
                path.line(to: point(end, tip))
            }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.setStroke()
            path.lineWidth = 4
            path.stroke()
            NSColor.black.setStroke()
            path.lineWidth = 2
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: 10, y: 10))
    }

    func resized(to point: CGPoint, on screen: CGRect) -> CGRect {
        let w = frame.width, h = frame.height
        let anchor = CGPoint(x: frame.midX - x*w/2, y: frame.midY - y*h/2)
        let dx = x*w, dy = y*h
        // Project diagonal drags onto the original aspect ratio.
        let scale = 1 + ((point.x - start.x)*dx + (point.y - start.y)*dy) / (dx*dx + dy*dy)
        func room(_ anchor: CGFloat, _ direction: CGFloat, _ minEdge: CGFloat, _ maxEdge: CGFloat) -> CGFloat {
            if direction < 0 { return anchor - minEdge }
            if direction > 0 { return maxEdge - anchor }
            return maxEdge - minEdge
        }
        let upper = min(room(anchor.x, x, screen.minX, screen.maxX) / w,
                        room(anchor.y, y, screen.minY, screen.maxY) / h)
        let factor = min(max(1, upper), max(min(1, 48 / max(w, h)), scale))
        var result = CGRect(x: anchor.x - (1-x)*w*factor/2, y: anchor.y - (1-y)*h*factor/2,
                            width: w*factor, height: h*factor)
        // An edge touching the top of the screen can still grow sideways.
        if x == 0 { result.origin.x = max(screen.minX, min(result.minX, screen.maxX - result.width)) }
        if y == 0 { result.origin.y = max(screen.minY, min(result.minY, screen.maxY - result.height)) }
        return result
    }
}

private class PinButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// An inactive app can't always change the system cursor. Keep the cue
// independent of the cursor and let the pin receive every drag.
private final class ResizeHint: NSImageView {
    private var symbol: String?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(for handle: PinResize) {
        let bounds = handle.frame
        let diameter = min(14, bounds.width, bounds.height)
        func center(_ position: CGFloat, _ length: CGFloat) -> CGFloat {
            let inset = min(diameter / 2 + 5, length / 2)
            return max(inset, min(position, length - inset))
        }
        let x = center(handle.start.x, bounds.width)
        let y = center(handle.start.y, bounds.height)
        frame = CGRect(x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter)
        layer?.cornerRadius = diameter / 2
        if symbol != handle.directionSymbol {
            symbol = handle.directionSymbol
            image = NSImage(systemSymbolName: handle.directionSymbol, accessibilityDescription: nil)
        }
        isHidden = false
    }
}

private final class PinView: NSView {
    private let image: NSImage
    private let controls = NSStackView()
    private let hint = ResizeHint()
    private var panel: PinWindow? { window as? PinWindow }
    private var drag: PinResize?
    private var resizeCursor: NSCursor?

    init(image: NSImage) {
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: image.size))
        // A pin never becomes key. Track motion even while another app is
        // active. AppKit doesn't support .cursorUpdate with .activeAlways.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect,
            .mouseEnteredAndExited, .mouseMoved], owner: self))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .inVisibleRect,
            .cursorUpdate], owner: self))
        hint.wantsLayer = true
        hint.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.8).cgColor
        hint.contentTintColor = .white
        hint.symbolConfiguration = .init(pointSize: 8, weight: .bold)
        hint.isHidden = true
        addSubview(hint)
        controls.wantsLayer = true
        controls.layer?.backgroundColor = NSColor(white: 0.09, alpha: 0.88).cgColor
        controls.layer?.cornerRadius = 9
        controls.edgeInsets = NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        controls.spacing = 2
        controls.isHidden = true
        addSubview(controls)
        for (symbol, tip, action) in [
            ("pencil.tip", "继续标注", #selector(edit)),
            ("doc.on.doc", "复制图片", #selector(copyImage)),
            ("ellipsis", "更多操作", #selector(more)),
            ("xmark", "关闭贴图 (Esc)", #selector(dismiss))
        ] {
            let button = PinButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: action)
            button.isBordered = false
            button.toolTip = tip
            button.contentTintColor = .white
            button.widthAnchor.constraint(equalToConstant: 25).isActive = true
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
            controls.addArrangedSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds)
        NSColor.black.withAlphaComponent(0.16).setStroke()
        NSBezierPath(rect: bounds).stroke()
    }

    override func layout() {
        super.layout()
        controls.frame = CGRect(x: bounds.maxX - 121, y: bounds.maxY - 37, width: 114, height: 30)
        if bounds.width < 128 || bounds.height < 46 { controls.isHidden = true }
    }

    override func mouseEntered(with event: NSEvent) {
        updateCursor(at: event.locationInWindow)
        panel?.hoverChanged?()
    }

    override func mouseExited(with event: NSEvent) {
        controls.isHidden = true
        if drag == nil { clearResizeCursor() }
        panel?.hoverChanged?()
    }

    override func mouseMoved(with event: NSEvent) { updateCursor(at: event.locationInWindow) }
    override func cursorUpdate(with event: NSEvent) { updateCursor(at: event.locationInWindow) }

    func resetHover() {
        drag = nil
        controls.isHidden = true
        clearResizeCursor()
    }

    func refreshHover() {
        guard let panel else { return }
        updateCursor(at: panel.mouseLocationOutsideOfEventStream)
    }

    private func updateCursor(at location: CGPoint) {
        let point = convert(location, from: nil)
        let inside = bounds.contains(point)
        let handle = drag ?? (inside ? PinResize(frame: bounds, point: point) : nil)
        let hideControls = !inside || handle != nil || bounds.width < 128 || bounds.height < 46
        if controls.isHidden != hideControls { controls.isHidden = hideControls }
        guard let handle else { clearResizeCursor(); return }
        if drag == nil { hint.show(for: handle) }
        else { hint.isHidden = true }
        resizeCursor = handle.cursor
        resizeCursor?.set()
    }

    private func clearResizeCursor() {
        hint.isHidden = true
        guard let resizeCursor else { return }
        if NSCursor.current === resizeCursor { NSCursor.arrow.set() }
        self.resizeCursor = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let panel else { return }
        if event.clickCount > 1 {
            drag = nil
            dismiss()
            return
        }
        drag = PinResize(frame: panel.frame, point: panel.convertPoint(toScreen: event.locationInWindow))
        updateCursor(at: event.locationInWindow)
        if drag != nil { return }
        window?.performDrag(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let panel, let screen = panel.screen else { return }
        let point = panel.convertPoint(toScreen: event.locationInWindow)
        panel.setFrame(drag.resized(to: point, on: screen.frame), display: true)
        updateCursor(at: panel.convertPoint(fromScreen: point))
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        updateCursor(at: event.locationInWindow)
        panel?.hoverChanged?()
    }

    override func scrollWheel(with event: NSEvent) {
        guard let panel else { return }
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.006 : 0.09)
        if event.modifierFlags.contains(.option) {
            panel.alphaValue = min(1, max(0.2, panel.alphaValue + step))
        } else {
            panel.resize(panel.frame.width / panel.original.width * exp(step))
        }
    }

    override func magnify(with event: NSEvent) {
        guard let panel else { return }
        panel.resize(panel.frame.width / panel.original.width * (1 + event.magnification))
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(convert(event.locationInWindow, from: nil)) }
    @objc private func more() { showMenu(CGPoint(x: bounds.maxX - 60, y: bounds.maxY - 40)) }

    private func showMenu(_ point: CGPoint) {
        let menu = NSMenu()
        func add(_ name: String, _ action: Selector, tag: Int = 0) {
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
            item.target = self
            item.tag = tag
        }
        add("继续标注", #selector(edit))
        add("复制图片", #selector(copyImage))
        add("导出图片…", #selector(save))
        menu.addItem(.separator())
        add("恢复原始大小", #selector(resetSize))
        for percent in [100, 75, 50, 25] {
            add("不透明度  \(percent)%", #selector(opacity(_:)), tag: percent)
            if Int((window?.alphaValue ?? 1) * 100) == percent { menu.items.last?.state = .on }
        }
        menu.addItem(.separator())
        add("关闭贴图", #selector(dismiss))
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func resetSize() { panel?.resize(1) }
    @objc private func opacity(_ sender: NSMenuItem) { window?.alphaValue = CGFloat(sender.tag) / 100 }
    @objc private func edit() { panel?.onAction?(.edit) }
    @objc private func copyImage() { panel?.onAction?(.copy) }
    @objc private func save() { panel?.onAction?(.save) }
    @objc private func dismiss() { panel?.onAction?(.close) }
}
