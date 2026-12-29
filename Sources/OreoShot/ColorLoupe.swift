import AppKit

/// All coordinates in the lens are backing pixels, measured from the top left.
/// Only the small patch underneath the pointer needs conversion to sRGB.
struct ColorPatch {
    static let columns = 15, rows = 9
    let pixels: CGImage
    let value: PickedColor

    init?(image: CGImage, x: Int, y: Int) {
        let w = Self.columns, h = Self.rows
        guard (0..<image.width).contains(x), (0..<image.height).contains(y) else { return nil }
        let box = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
        let clipped = box.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let tile = image.cropping(to: clipped),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        if clipped != box { context.clear(CGRect(x: 0, y: 0, width: w, height: h)) }
        context.draw(tile, in: CGRect(x: clipped.minX - box.minX, y: box.maxY - clipped.maxY,
                                      width: clipped.width, height: clipped.height))
        guard let pixels = context.makeImage() else { return nil }
        self.pixels = pixels
        let center = data.assumingMemoryBound(to: UInt8.self) + (w * h / 2) * 4
        value = PickedColor(rgb: Int(center[0]) << 16 | Int(center[1]) << 8 | Int(center[2]))
    }
}

enum PickerPalette {
    static let background = NSColor(name: nil) { style in
        style.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(rgb: 0x23242A) : .white
    }
    static let border = NSColor(name: nil) { style in
        style.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .white.withAlphaComponent(0.22) : .black.withAlphaComponent(0.12)
    }
}

/// Position the readout beside the target, flipping it to the left near the right edge.
func colorPanelFrame(near point: CGPoint, size: CGSize, in area: CGRect) -> CGRect {
    let bounds = area.insetBy(dx: 12, dy: 12)
    let gap: CGFloat = 22
    let x = point.x + gap + size.width <= bounds.maxX ? point.x + gap : point.x - gap - size.width
    return CGRect(x: max(bounds.minX, min(bounds.maxX - size.width, x.rounded())),
                  y: max(bounds.minY, min(bounds.maxY - size.height, (point.y - size.height / 2).rounded())),
                  width: size.width, height: size.height)
}

final class ColorLoupe: NSView {
    private static let pitch: CGFloat = 11
    private static let grid = CGRect(x: 5, y: 5, width: CGFloat(ColorPatch.columns) * pitch,
                                     height: CGFloat(ColorPatch.rows) * pitch)
    static let size = CGSize(width: grid.maxX + 5, height: grid.maxY + 54)
    override var isFlipped: Bool { true }

    var patch: ColorPatch? { didSet { needsDisplay = true } }

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowOffset = CGSize(width: 0, height: -4)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
        shadow.shadowBlurRadius = 14
        self.shadow = shadow
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let patch, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        PickerPalette.background.setFill()
        card.fill()
        PickerPalette.border.setStroke()
        card.stroke()

        let grid = Self.grid, pitch = Self.pitch
        let edge = NSBezierPath(roundedRect: grid, xRadius: 11.5, yRadius: 11.5)
        ctx.saveGState()
        edge.addClip()
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: grid.minX, y: grid.maxY)
        ctx.scaleBy(x: pitch, y: -pitch)
        ctx.draw(patch.pixels, in: CGRect(x: 0, y: 0, width: ColorPatch.columns, height: ColorPatch.rows))
        ctx.restoreGState()

        let lines = NSBezierPath()
        for i in 1..<ColorPatch.columns {
            let x = grid.minX + CGFloat(i) * pitch
            lines.move(to: CGPoint(x: x, y: grid.minY))
            lines.line(to: CGPoint(x: x, y: grid.maxY))
        }
        for i in 1..<ColorPatch.rows {
            let y = grid.minY + CGFloat(i) * pitch
            lines.move(to: CGPoint(x: grid.minX, y: y))
            lines.line(to: CGPoint(x: grid.maxX, y: y))
        }
        lines.lineWidth = 0.75
        NSColor.black.withAlphaComponent(0.16).setStroke()
        lines.stroke()
        lines.transform(using: AffineTransform(translationByX: 0.5, byY: 0.5))
        lines.lineWidth = 0.5
        NSColor.white.withAlphaComponent(0.18).setStroke()
        lines.stroke()
        PickerPalette.border.setStroke()
        edge.stroke()
        ctx.restoreGState()

        // Two contrasting rings keep the target visible on both black and white.
        let cell = CGRect(x: grid.midX - pitch / 2, y: grid.midY - pitch / 2, width: pitch, height: pitch)
        let focus = NSBezierPath(roundedRect: cell.insetBy(dx: -1, dy: -1), xRadius: 3, yRadius: 3)
        focus.lineWidth = 3.5
        NSColor.black.withAlphaComponent(0.85).setStroke()
        focus.stroke()
        focus.lineWidth = 2
        NSColor.white.setStroke()
        focus.stroke()

        let swatch = NSBezierPath(roundedRect: CGRect(x: 13, y: grid.maxY + 11, width: 32, height: 32),
                                  xRadius: 9, yRadius: 9)
        patch.value.color.setFill()
        swatch.fill()
        PickerPalette.border.setStroke()
        swatch.stroke()
        (patch.value.hex as NSString).draw(at: CGPoint(x: 56, y: grid.maxY + 8), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 16, weight: .semibold), .foregroundColor: NSColor.labelColor
        ])
        (patch.value.label as NSString).draw(at: CGPoint(x: 56, y: grid.maxY + 30), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(0.68)
        ])
    }
}
