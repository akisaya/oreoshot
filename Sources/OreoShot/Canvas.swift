import SwiftUI

@MainActor
final class Editor: ObservableObject {
    static let inks = [0xFF4C50, 0xFF942E, 0xFFD534, 0x32C777, 0x3589FE, 0x9F61ED, 0x24252F, 0xFFFFFF]
    static let inkNames = ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "黑色", "白色"]

    @Published var tool: Tool = .arrow
    @Published var ink = NSColor(rgb: 0xFF4C50)
    @Published var thickness: CGFloat = 4
    @Published var zoom: CGFloat = 1
    @Published var crop: CropSelection? {
        didSet {
            canvas?.needsDisplay = true
            if let canvas, oldValue?.rect != crop?.rect {
                canvas.window?.invalidateCursorRects(for: canvas)
            }
        }
    }
    weak var canvas: DrawingView?

    func beginCrop() {
        guard let canvas, crop == nil else { return }
        canvas.commitText()
        canvas.cancelGesture()
        crop = CropSelection(extent: canvas.extent)
        canvas.window?.makeFirstResponder(canvas)
        canvas.cropModeChanged?()
    }

    func cancelCrop() {
        guard crop != nil else { return }
        canvas?.applyCropOnLoad = false
        crop = nil
        canvas?.cropModeChanged?()
    }

    @discardableResult
    func applyCrop() -> Bool {
        guard let canvas, let crop else { return false }
        if crop.rect != crop.extent {
            guard let photo = canvas.photo else {
                canvas.applyCropOnLoad = true
                return false
            }
            guard canvas.markup.crop(to: crop.rect, in: photo) else { NSSound.beep(); return false }
            setZoom(1)
        }
        cancelCrop()
        return true
    }

    func choose(_ value: Tool) {
        canvas?.commitText()
        canvas?.markup.selected = nil
        tool = value
        if value == .highlighter { ink = NSColor(rgb: 0xFFD534) }
    }

    func changeInk(_ color: NSColor) {
        canvas?.commitText()
        ink = color
        if let shot = canvas?.markup, var item = shot.selectedMark {
            item.color = color
            shot.put(item)
        }
    }

    func changeWidth(_ value: CGFloat) {
        canvas?.commitText()
        thickness = value
        if let canvas, var item = canvas.markup.selectedMark {
            item.width = canvas.lineWidth
            canvas.markup.put(item)
        }
    }

    func setZoom(_ value: CGFloat) {
        canvas?.commitText()
        zoom = min(12, max(0.25, value))
        if zoom <= 1 { canvas?.pan = .zero }
    }
}

struct DrawingSurface: NSViewRepresentable {
    @ObservedObject var shot: Shot
    @ObservedObject var editor: Editor

    func makeNSView(context: Context) -> DrawingView {
        let view = DrawingView(shot: shot, editor: editor)
        editor.canvas = view
        return view
    }

    func updateNSView(_ view: DrawingView, context: Context) {
        if view.markup !== shot {
            view.reset(to: shot)
        }
        view.needsDisplay = true
        view.updateField()
        view.window?.invalidateCursorRects(for: view)
    }
}

final class DrawingView: NSView, NSTextFieldDelegate {
    private(set) var markup: Markup
    private var background: Photo?
    var photo: Photo? { markup.croppedPhoto ?? background }
    var cropModeChanged: (() -> Void)?
    var applyCropOnLoad = false
    private let region: CaptureRegion?
    private var isExample = false
    let editor: Editor
    var pan = CGPoint.zero
    private var startPan: CGPoint?
    private var anchor: CGPoint?
    private var draft: Mark?
    private var edit: Mark?
    private var field: NSTextField?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(shot: Shot, editor: Editor) {
        markup = shot
        background = shot.original
        region = nil
        isExample = shot.title == "标注示例"
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("图片标注画布")
    }
    // The live canvas has no margins or zoom. Input remains available while the
    // selected pixels are loading, including the very first stroke.
    init(region: CaptureRegion, markup: Markup, editor: Editor) {
        self.markup = markup
        self.editor = editor
        self.region = region
        super.init(frame: region.sourceRect)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("选区标注画布")
    }

    required init?(coder: NSCoder) { fatalError() }

    func installBackground(_ photo: Photo) {
        background = photo
        if applyCropOnLoad { editor.applyCrop() }
        needsDisplay = true
    }

    var extent: CGRect {
        if let photo { return photo.extent }
        if let region { return CGRect(x: 0, y: 0, width: region.width, height: region.height) }
        return .zero
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { region != nil }

    override func rightMouseDown(with event: NSEvent) {
        if editor.crop != nil { editor.cancelCrop() }
        else if region != nil { superview?.rightMouseDown(with: event) }
        else { super.rightMouseDown(with: event) }
    }

    func reset(to shot: Shot) {
        commitText()
        markup = shot
        background = shot.original
        isExample = shot.title == "标注示例"
        draft = nil
        pan = .zero
        anchor = nil
        startPan = nil
    }

    var fit: CGFloat {
        max(0.001, min(1, (bounds.width - 80) / extent.size.width, (bounds.height - 38) / extent.size.height))
    }
    var scale: CGFloat { region.map { 1 / $0.display.scale } ?? fit * editor.zoom }
    var lineWidth: CGFloat { max(1, editor.thickness / max(0.08, scale)) }

    var picture: CGRect {
        if region != nil { return bounds }
        let w = extent.size.width * scale, h = extent.size.height * scale
        let dx = max(0, (w - bounds.width) / 2 + 16), dy = max(0, (h - bounds.height) / 2 + 16)
        let position = pan.limited(to: CGRect(x: -dx, y: -dy, width: 2*dx, height: 2*dy))
        return CGRect(x: bounds.midX + position.x - w / 2, y: bounds.midY + position.y - h / 2, width: w, height: h)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let crop = editor.crop {
            let box = crop.frame(in: picture, scale: scale)
            registerCursor(.crosshair, in: picture)
            if box.width > 14 && box.height > 14 {
                if crop.rect != crop.extent { registerCursor(.openHand, in: box.insetBy(dx: 7, dy: 7)) }
                for x in [box.minX, box.maxX] {
                    registerCursor(.resizeLeftRight, in: CGRect(x: x - 7, y: box.minY + 7, width: 14, height: box.height - 14))
                }
                for y in [box.minY, box.maxY] {
                    registerCursor(.resizeUpDown, in: CGRect(x: box.minX + 7, y: y - 7, width: box.width - 14, height: 14))
                }
            }
            return
        }
        let cursor: NSCursor = editor.tool == .select ? .arrow : (editor.tool == .text ? .iBeam : .crosshair)
        registerCursor(cursor, in: picture)
    }

    override func layout() {
        super.layout()
        updateField()
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = picture
        let context = NSGraphicsContext.current!.cgContext
        let radius: CGFloat = region == nil && editor.crop == nil ? (isExample ? 9 : 2) : 0
        let edge = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if region == nil {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -5), blur: 15,
                              color: NSColor.black.withAlphaComponent(0.16).cgColor)
            context.setFillColor(NSColor.controlBackgroundColor.cgColor)
            context.addPath(edge)
            context.fillPath()
            context.restoreGState()
        }
        context.saveGState()
        context.addPath(edge)
        context.clip()
        context.translateBy(x: box.minX, y: box.minY)
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = scale > 2 ? .none : .high
        var marks = markup.marks.filter { $0.id != edit?.id }
        if let draft {
            if let i = marks.firstIndex(where: { $0.id == draft.id }) { marks[i] = draft }
            else { marks.append(draft) }
        }
        // Inline markup stays transparent over SelectionOverlay's frozen image.
        // Mosaic still needs the original pixels to draw its patch.
        if region == nil, let photo { photo.draw(marks) }
        else { marks.forEach { $0.draw(on: photo) } }
        context.restoreGState()

        if let crop = editor.crop {
            crop.draw(in: box, scale: scale)
            return
        }
        if let selected = marks.first(where: { $0.id == markup.selected }) {
            let b = selected.bounds.applying(CGAffineTransform(scaleX: scale, y: scale))
                .offsetBy(dx: box.minX, dy: box.minY).insetBy(dx: -5, dy: -5)
                .intersection(box.insetBy(dx: -5, dy: -5))
            guard !b.isEmpty else { return }
            context.setLineWidth(1.25)
            context.setStrokeColor(NSColor.white.cgColor)
            context.stroke(b)
            context.setStrokeColor(NSColor(rgb: 0x6359E8).cgColor)
            context.setLineDash(phase: 0, lengths: [5, 3])
            context.stroke(b)
        }
        if let field {
            // Outline only. Keep the image underneath visible, even on a light desktop.
            let edge = field.frame.insetBy(dx: -5, dy: -3)
            let path = CGPath(roundedRect: edge, cornerWidth: 5, cornerHeight: 5, transform: nil)
            context.saveGState()
            context.setLineDash(phase: 0, lengths: [])
            context.setShadow(offset: .zero, blur: 2, color: NSColor.black.withAlphaComponent(0.55).cgColor)
            context.addPath(path)
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.94).cgColor)
            context.setLineWidth(1.25)
            context.strokePath()
            context.restoreGState()
        }
    }

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: (p.x - picture.minX) / scale, y: (p.y - picture.minY) / scale)
    }

    override func mouseDown(with event: NSEvent) {
        commitText()
        window?.makeFirstResponder(self)
        let p = point(event)
        if let crop = editor.crop {
            if event.clickCount == 2 && crop.rect.contains(p) { editor.applyCrop() }
            else { editor.crop?.begin(at: p, scale: scale) }
            return
        }
        markup.selected = nil
        guard extent.contains(p) else { return }
        anchor = p
        if editor.tool == .select {
            if let hit = markup.marks.last(where: { $0.contains(p, tolerance: 6 / scale) }) {
                if event.clickCount == 2 && hit.tool == .text {
                    beginText(hit)
                    return
                }
                markup.selected = hit.id
                editor.ink = hit.color
            } else {
                startPan = pan
            }
            return
        }
        var item = Mark(tool: editor.tool, color: editor.ink, width: lineWidth, points: [p, p])
        switch editor.tool {
        case .badge:
            item.text = String((markup.marks.filter { $0.tool == .badge }.compactMap { Int($0.text) }.max() ?? 0) + 1)
            markup.put(item)
        case .text: beginText(item)
        default: draft = item
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if editor.crop != nil {
            let p = point(event)
            editor.crop?.update(to: p)
            return
        }
        guard let anchor else { return }
        let p = point(event).limited(to: extent)
        if let startPan {
            let mouse = convert(event.locationInWindow, from: nil)
            pan = CGPoint(x: mouse.x - bounds.midX + (extent.size.width / 2 - anchor.x) * scale,
                          y: mouse.y - bounds.midY + (extent.size.height / 2 - anchor.y) * scale)
            if editor.zoom <= 1 { pan = startPan }
        } else if let hit = markup.selectedMark {
            draft = hit.moving(by: CGSize(width: p.x - anchor.x, height: p.y - anchor.y), in: extent)
        } else if draft?.tool == .pen || draft?.tool == .highlighter {
            draft?.points.append(p)
        } else {
            draft?.points[1] = p
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if editor.crop != nil { editor.crop?.end(); return }
        defer { draft = nil; anchor = nil; startPan = nil; needsDisplay = true }
        guard var item = draft else { return }
        if markup.selected == nil && item.points.count == 2 && item.start == item.end {
            if item.tool == .pen || item.tool == .highlighter {
                item.points[1].x += 0.01
            } else { return }
        }
        markup.put(item)
    }

    override func scrollWheel(with event: NSEvent) {
        guard region == nil else { return }
        if event.modifierFlags.contains(.command) {
            editor.setZoom(editor.zoom * exp(event.scrollingDeltaY * 0.01))
        } else if editor.zoom > 1 {
            commitText()
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 14
            pan.x += event.scrollingDeltaX * factor
            pan.y += event.scrollingDeltaY * factor
            pan = CGPoint(x: picture.midX - bounds.midX, y: picture.midY - bounds.midY)
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    override func magnify(with event: NSEvent) {
        if region == nil { editor.setZoom(editor.zoom * (1 + event.magnification)) }
    }

    private func beginText(_ mark: Mark) {
        let input = NSTextField(string: mark.text)
        input.isBezeled = false
        input.isBordered = false
        input.focusRingType = .none
        input.drawsBackground = false
        input.backgroundColor = .clear
        input.textColor = mark.color
        input.setAccessibilityLabel("输入标注文字")
        input.wantsLayer = true
        input.layer?.shadowColor = NSColor.black.cgColor
        input.layer?.shadowRadius = 1.5
        input.layer?.shadowOffset = CGSize(width: 0, height: -0.5)
        input.layer?.shadowOpacity = 0.32
        input.usesSingleLineMode = true
        input.delegate = self
        input.cell?.isScrollable = true
        field = input
        edit = mark
        addSubview(input)
        updateField()
        window?.makeFirstResponder(input)
        if let textView = input.currentEditor() as? NSTextView {
            textView.drawsBackground = false
            textView.insertionPointColor = mark.color
        }
        needsDisplay = true
    }

    func updateField() {
        guard let field, let edit, bounds.width > 16, bounds.height > 16 else { return }
        let size = max(13, edit.fontSize * scale)
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        if field.font != font { field.font = font }
        // While an input method is composing text, the field editor holds the live value.
        let value = field.currentEditor()?.string ?? field.stringValue
        let measured = (value as NSString).size(withAttributes: [.font: font])
        let minimum = min(64, max(38, ceil(size * 1.8)))
        let box = picture
        let visible = box.intersection(bounds)
        guard !visible.isEmpty else { return }
        let width = min(bounds.width - 16, max(minimum, min(ceil(measured.width) + 9, visible.width + 9)))
        let height = min(bounds.height - 12, ceil(max(measured.height, font.ascender - font.descender + font.leading)) + 2)
        // Grow to the right until the edge of the image, then move left to keep the caret visible.
        let x = min(box.minX + edit.start.x * scale - 2, visible.maxX + 7 - width, bounds.maxX - 8 - width)
        let y = min(box.minY + edit.start.y * scale - 1, visible.maxY + 1 - height, bounds.maxY - 6 - height)
        let next = CGRect(x: max(8, floor(x)), y: max(6, floor(y)), width: width, height: height)
        guard next != field.frame else { return }
        let previous = field.frame
        field.frame = next
        setNeedsDisplay(previous.union(next).insetBy(dx: -9, dy: -7))
    }

    func controlTextDidChange(_ obj: Notification) { updateField() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(cancelOperation(_:)) {
            edit = nil
            commitText()
            return true
        }
        if commandSelector == #selector(insertNewline(_:)) {
            commitText()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    func commitText() {
        guard let field else { return }
        let value = field.currentEditor()?.string ?? field.stringValue
        self.field = nil
        field.delegate = nil
        field.removeFromSuperview()
        if var mark = edit, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            mark.text = value
            if mark.bounds.width > extent.size.width {
                mark.width *= extent.size.width / mark.bounds.width
            }
            markup.put(mark.moving(by: .zero, in: extent))
        }
        edit = nil
        needsDisplay = true
    }

    func cancelGesture() {
        draft = nil
        anchor = nil
        startPan = nil
        markup.selected = nil
        needsDisplay = true
    }
}
