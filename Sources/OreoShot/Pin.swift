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
        let screen = screens.first(where: { $0.frame.containsScreenPoint(pointer) }) ?? NSScreen.main!
        let visible = screen.visibleFrame
        let origin = shot.placement.flatMap { place in screens.contains { $0.frame.intersects(place) } ? place : nil }
        let ratio = min(1 / screen.backingScaleFactor, visible.width * 0.64 / CGFloat(pixels.width),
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

    @objc private func visibilityChanged() { hoverChanged?() }

    func resize(_ factor: CGFloat) {
        guard let screen else { return }
        let maxScale = min(screen.frame.width / original.width, screen.frame.height / original.height)
        let minScale = min(1, 48 / max(original.width, original.height))
        let scale = max(minScale, min(factor, maxScale))
        let w = original.width * scale, h = original.height * scale
        let x = max(screen.frame.minX, min(frame.midX - w / 2, screen.frame.maxX - w))
        let y = max(screen.frame.minY, min(frame.midY - h / 2, screen.frame.maxY - h))
        setFrame(CGRect(x: x, y: y, width: w, height: h), display: true)
    }
}

private class PinButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PinView: NSView {
    private let image: NSImage
    private let controls = NSStackView()
    private var panel: PinWindow? { window as? PinWindow }
    private var tracking: NSTrackingArea?

    init(image: NSImage) {
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: image.size))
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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let region = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self)
        addTrackingArea(region)
        tracking = region
    }

    override func layout() {
        super.layout()
        controls.frame = CGRect(x: bounds.maxX - 121, y: bounds.maxY - 37, width: 114, height: 30)
        if bounds.width < 128 || bounds.height < 46 { controls.isHidden = true }
    }

    override func mouseEntered(with event: NSEvent) {
        controls.isHidden = bounds.width < 128 || bounds.height < 46
        panel?.hoverChanged?()
    }

    override func mouseExited(with event: NSEvent) {
        controls.isHidden = true
        panel?.hoverChanged?()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount > 1 { dismiss() }
        else { window?.performDrag(with: event) }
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
        add("保存为 PNG…", #selector(save))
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
