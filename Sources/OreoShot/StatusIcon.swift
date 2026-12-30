import AppKit

extension NSImage {
    // AppKit tints the entire viewfinder and cat as one menu-bar template.
    static func oreoStatusIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Mirror a short, rounded viewfinder corner around the icon center.
            ctx.translateBy(x: 10, y: 9)
            ctx.setLineWidth(1.1)
            let arm: CGFloat = 3.1
            for sx: CGFloat in [-1, 1] {
                for sy: CGFloat in [-1, 1] {
                    let corner = CGPoint(x: 9 * sx, y: 8 * sy)
                    let side = CGPoint(x: corner.x, y: corner.y - arm * sy)
                    ctx.move(to: CGPoint(x: corner.x - arm * sx, y: corner.y))
                    ctx.addArc(tangent1End: corner, tangent2End: side, radius: 1.7)
                    ctx.addLine(to: side)
                }
            }
            ctx.strokePath()

            // Use points relative to the center. Keep the ears clear of the frame.
            ctx.setLineWidth(1)
            for direction: CGFloat in [-1, 1] {
                ctx.saveGState()
                ctx.scaleBy(x: direction, y: 1)
                ctx.move(to: .init(x: 0, y: -3.8))
                ctx.addQuadCurve(to: .init(x: 2.1, y: -3.5), control: .init(x: 1, y: -3.8))
                ctx.addCurve(to: .init(x: 4.95, y: -5.35),
                             control1: .init(x: 3.3, y: -4.75), control2: .init(x: 4.35, y: -5.8))
                ctx.addCurve(to: .init(x: 5.22, y: -0.9),
                             control1: .init(x: 5.65, y: -4.8), control2: .init(x: 5.58, y: -2.45))
                ctx.addCurve(to: .init(x: 0, y: 5.45),
                             control1: .init(x: 7.65, y: 2.72), control2: .init(x: 4.25, y: 5.45))
                ctx.strokePath()

                ctx.move(to: .init(x: 1.25, y: 0.9))
                ctx.addQuadCurve(to: .init(x: 3.25, y: 0.9), control: .init(x: 2.25, y: -0.65))
                ctx.strokePath()
                ctx.restoreGState()
            }

            // Oreo's parted forehead and longer patch on the viewer's right.
            ctx.move(to: .init(x: -2.35, y: -3.76))
            ctx.addLine(to: .init(x: -0.55, y: -3.8))
            ctx.addCurve(to: .init(x: -4.35, y: -1.7),
                         control1: .init(x: -1.35, y: -1.5), control2: .init(x: -2.55, y: -2.7))
            ctx.addQuadCurve(to: .init(x: -2.35, y: -3.76), control: .init(x: -3.85, y: -2.85))
            ctx.fillPath()

            ctx.move(to: .init(x: 0.55, y: -3.8))
            ctx.addCurve(to: .init(x: 5.95, y: 1.25),
                         control1: .init(x: 1.48, y: -1.1), control2: .init(x: 4.05, y: -1.59))
            ctx.addQuadCurve(to: .init(x: 5.18, y: -0.96), control: .init(x: 5.97, y: 0.24))
            ctx.addQuadCurve(to: .init(x: 2.32, y: -3.72), control: .init(x: 4.35, y: -2.5))
            ctx.fillPath()

            // Keep the small W-shaped smile legible at 18 pt.
            ctx.setLineWidth(0.9)
            ctx.move(to: .init(x: -1.4, y: 2.72))
            ctx.addQuadCurve(to: .init(x: 0, y: 2.72), control: .init(x: -0.7, y: 3.74))
            ctx.addQuadCurve(to: .init(x: 1.4, y: 2.72), control: .init(x: 0.7, y: 3.74))
            ctx.strokePath()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "OreoShot"
        return icon
    }
}
