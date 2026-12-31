import SwiftUI

@MainActor
final class Editor: ObservableObject {
    static let inks = [0xFF4C50, 0xFF942E, 0xFFD534, 0x32C777, 0x3589FE, 0x9F61ED, 0x24252F, 0xFFFFFF]
    static let inkNames = ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "黑色", "白色"]

    @Published var tool: Tool = .arrow
    @Published var ink = NSColor(rgb: 0xFF4C50)
    @Published var mosaicStyle: MosaicStyle = .pixelated
    @Published var mosaicInk = NSColor(rgb: 0)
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
    var fitWidthOnOpen: UUID?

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
        crop = nil
        canvas?.cropModeChanged?()
    }

    @discardableResult
    func applyCrop() -> Bool {
        guard let canvas, let crop else { return false }
        if crop.rect != crop.extent {
            guard canvas.markup.crop(to: crop.rect, in: canvas.photo) else { NSSound.beep(); return false }
            setZoom(1)
        }
        cancelCrop()
        return true
    }

    // Keyboard output can arrive before mouseUp. Commit the same drawing or
    // move that is visible on the canvas, including an in-progress mosaic.
    func prepareForOutput() -> Bool {
        canvas?.commitText()
        canvas?.commitGesture()
        return crop == nil || applyCrop()
    }

    func choose(_ value: Tool) {
        canvas?.commitText()
        canvas?.markup.selected = nil
        tool = value
        if value == .highlighter { ink = NSColor(rgb: 0xFFD534) }
    }

    var editingMosaic: Bool {
        tool == .mosaic || (tool == .select && canvas?.markup.selectedMark?.tool == .mosaic)
    }

    var activeInk: NSColor { editingMosaic ? mosaicInk : ink }

    func isInkSelected(_ color: NSColor) -> Bool {
        (!editingMosaic || mosaicStyle == .solid) && activeInk.isEqual(color)
    }

    func swatch(at index: Int) -> NSColor {
        // Use true black for redaction, keeping the drawing palette unchanged.
        NSColor(rgb: editingMosaic && Self.inks[index] == 0x24252F ? 0 : Self.inks[index])
    }

    func changeMosaic(_ style: MosaicStyle, color: NSColor? = nil) {
        mosaicStyle = style
        if let color { mosaicInk = color.withAlphaComponent(1) }
        guard let markup = canvas?.markup, var mark = markup.selectedMark, mark.tool == .mosaic,
              mark.mosaicStyle != style || !mark.color.isEqual(mosaicInk) else { return }
        mark.mosaicStyle = style
        mark.color = mosaicInk
        markup.put(mark)
    }

    func changeInk(_ color: NSColor) {
        if editingMosaic {
            changeMosaic(.solid, color: color)
            return
        }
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

    var maxZoom: CGFloat { max(12, canvas?.widthZoom ?? 1) }

    func fitWidth() {
        guard let canvas else { return }
        setZoom(canvas.widthZoom)
        canvas.pan = CGPoint(x: 0, y: max(0, (canvas.extent.height * canvas.scale - canvas.bounds.height) / 2 + 16))
        canvas.needsDisplay = true
    }

    func setZoom(_ value: CGFloat) {
        canvas?.commitText()
        zoom = min(maxZoom, max(0.25, value))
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
        if editor.fitWidthOnOpen == shot.id {
            // The reused canvas may still have the previous shot's bounds
            // until SwiftUI has finished laying out the editor controls.
            DispatchQueue.main.async { [weak view] in
                guard let view, view.markup === shot, editor.fitWidthOnOpen == shot.id,
                      view.bounds.width > 80, view.bounds.height > 38 else { return }
                editor.fitWidthOnOpen = nil
                editor.fitWidth()
            }
        }
    }
}

final class DrawingView: NSView, NSTextFieldDelegate {
    private(set) var markup: Markup
    private(set) var original: Photo
    var photo: Photo { markup.croppedPhoto ?? original }
    var cropModeChanged: (() -> Void)?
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
        original = shot.original
        region = nil
        isExample = shot.title == "标注示例"
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("图片标注画布")
    }
    // The inline canvas draws only marks over the frozen display.
    init(region: CaptureRegion, photo: Photo, markup: Markup, editor: Editor) {
        self.markup = markup
        original = photo
        self.editor = editor
        self.region = region
        super.init(frame: region.sourceRect)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("选区标注画布")
    }

    required init?(coder: NSCoder) { fatalError() }

    var extent: CGRect { photo.extent }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { region != nil }

    override func rightMouseDown(with event: NSEvent) {
        if editor.crop != nil { editor.cancelCrop() }
        else if region != nil { superview?.rightMouseDown(with: event) }
        else { super.rightMouseDown(with: event) }
    }

    func reset(to shot: Shot) {
        commitText()
        markup = shot
        original = shot.original
        isExample = shot.title == "标注示例"
        draft = nil
        pan = .zero
        anchor = nil
        startPan = nil
    }

    var fit: CGFloat {
        max(0.001, min(1, (bounds.width - 80) / extent.size.width, (bounds.height - 38) / extent.size.height))
    }
    var widthZoom: CGFloat { max(1, min(1, (bounds.width - 80) / extent.width) / fit) }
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
        // Inline markup stays transparent over the frozen display.
        if region == nil { photo.draw(marks) }
        else { photo.drawMarks(marks) }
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
                if hit.tool == .mosaic {
                    editor.mosaicStyle = hit.mosaicStyle
                    editor.mosaicInk = hit.color
                } else {
                    editor.ink = hit.color
                }
            } else {
                startPan = pan
            }
            return
        }
        var item = Mark(tool: editor.tool, color: editor.activeInk, width: lineWidth, points: [p, p])
        switch editor.tool {
        case .mosaic:
            item.mosaicStyle = editor.mosaicStyle
            draft = item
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
        commitGesture()
    }

    fileprivate func commitGesture() {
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
        let x = min(box.minX + edit.bounds.minX * scale - 2, visible.maxX + 7 - width, bounds.maxX - 8 - width)
        let y = min(box.minY + edit.bounds.minY * scale - 1, visible.maxY + 1 - height, bounds.maxY - 6 - height)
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
            // Preserve the position of labels deliberately clipped by a crop.
            let clipped = markup.marks.contains { $0.id == mark.id && !extent.contains($0.bounds) }
            mark.text = value
            if !clipped {
                let size = mark.bounds.size
                mark.width *= min(1, extent.width / size.width, extent.height / size.height)
                let box = mark.bounds
                let x = max(0, min(box.minX, extent.width - box.width))
                let y = max(0, min(box.minY, extent.height - box.height))
                mark = mark.translated(dx: x - box.minX, dy: y - box.minY)
            }
            markup.put(mark)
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
