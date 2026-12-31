import AppKit

/// Solid color layers are composited by the window server. Changing the
/// selection moves their edges without allocating a screen-sized bitmap.
@MainActor
final class SelectionOverlay {
    private let shades = (0..<4).map { _ in CALayer() }
    private let interior = CALayer()
    private let border = CALayer()
    private let handles = (0..<4).map { _ in CALayer() }
    private let badge = CALayer()
    private let text = CATextLayer()
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)

    init() {
        for handle in handles {
            handle.backgroundColor = NSColor.white.cgColor
            handle.cornerRadius = 4
            handle.bounds.size = CGSize(width: 8, height: 8)
        }
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        badge.cornerRadius = 7
        badge.masksToBounds = true
        badge.addSublayer(text)
        text.actions = ["contents": NSNull(), "string": NSNull()]
        text.font = font
        text.fontSize = font.pointSize
        text.foregroundColor = NSColor.white.cgColor
        text.alignmentMode = .center
    }

    func update(in root: CALayer, hole: CGRect, selected: Bool, adjustable: Bool,
                label: String, scale: CGFloat, appearance: NSAppearance) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if badge.superlayer !== root {
            for (index, layer) in (shades + [interior, border] + handles + [badge]).enumerated() {
                root.insertSublayer(layer, at: UInt32(index))
            }
        }

        let bounds = root.bounds
        let clipped = hole.intersection(bounds)
        let rect = clipped.isEmpty ? CGRect.zero : clipped
        // Gray can disappear against dark app backgrounds. Black dims both
        // light and dark content, with a little more contrast in Dark Mode.
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let opacity: CGFloat = selected ? (dark ? 0.58 : 0.48) : (dark ? 0.52 : 0.42)
        let color = CGColor(gray: 0, alpha: opacity)
        let strips = [
            CGRect(x: 0, y: 0, width: bounds.width, height: rect.minY),
            CGRect(x: 0, y: rect.maxY, width: bounds.width, height: bounds.maxY - rect.maxY),
            CGRect(x: 0, y: rect.minY, width: rect.minX, height: rect.height),
            CGRect(x: rect.maxX, y: rect.minY, width: bounds.maxX - rect.maxX, height: rect.height)
        ]
        for (shade, frame) in zip(shades, strips) {
            shade.frame = frame
            shade.backgroundColor = color
        }
        // A hovered window can fill the display. Dim it until confirmed, then
        // keep only the minimal hit-test tint needed for live recording.
        interior.isHidden = selected && root.contents != nil
        interior.backgroundColor = CGColor(gray: 0, alpha: selected ? 0.01 : (dark ? 0.24 : 0.16))
        interior.frame = rect
        let width: CGFloat = selected ? 1.5 : 3
        border.isHidden = rect.isEmpty
        border.borderWidth = width
        border.borderColor = selected ? NSColor.white.cgColor : NSColor(srgbRed: 0.41, green: 0.51, blue: 1, alpha: 1).cgColor
        border.frame = rect.insetBy(dx: -width / 2, dy: -width / 2)
        for (index, handle) in handles.enumerated() {
            handle.isHidden = !selected || !adjustable
            handle.position = CGPoint(x: index == 0 || index == 3 ? rect.minX : rect.maxX,
                                      y: index < 2 ? rect.minY : rect.maxY)
        }

        if text.string as? String != label || text.contentsScale != scale {
            let size = (label as NSString).size(withAttributes: [.font: font])
            badge.bounds.size = CGSize(width: ceil(size.width) + 22, height: ceil(size.height) + 12)
            text.frame = badge.bounds.insetBy(dx: 6, dy: 5)
            text.contentsScale = scale
            text.string = label
        }
        let w = badge.bounds.width
        let x = selected ? min(rect.minX, bounds.width - w - 5) : floor((bounds.width - w) / 2)
        badge.frame.origin = CGPoint(x: x, y: selected ? max(6, rect.minY - 35) : 70)
    }
}
