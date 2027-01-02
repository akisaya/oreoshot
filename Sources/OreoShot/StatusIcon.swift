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
            ctx.setLineWidth(1.2)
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

            // Fill both halves together so there's no seam down the face.
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            for direction: CGFloat in [-1, 1] {
                ctx.saveGState()
                ctx.scaleBy(x: direction, y: 1)
                ctx.move(to: .init(x: 0, y: -4.05))
                ctx.addQuadCurve(to: .init(x: 2.05, y: -3.78), control: .init(x: 1.1, y: -4.05))
                ctx.addCurve(to: .init(x: 5.3, y: -5.95),
                             control1: .init(x: 3.05, y: -4.9), control2: .init(x: 4.63, y: -6.4))
                ctx.addCurve(to: .init(x: 5.95, y: -0.95),
                             control1: .init(x: 6.15, y: -5.42), control2: .init(x: 6.3, y: -2.95))
                ctx.addCurve(to: .init(x: 0, y: 6.05),
                             control1: .init(x: 8.45, y: 3.4), control2: .init(x: 4.6, y: 6.05))
                ctx.closePath()
                ctx.restoreGState()
            }
            ctx.fillPath()

            // Reduce template opacity for Oreo's markings, then cut out the smile.
            ctx.setBlendMode(.destinationOut)
            ctx.setAlpha(0.4)
            ctx.move(to: .init(x: -0.55, y: -4.25))
            ctx.addCurve(to: .init(x: -5.05, y: -1.78),
                         control1: .init(x: -1.05, y: -1.8), control2: .init(x: -3.22, y: -2.95))
            ctx.addQuadCurve(to: .init(x: -2, y: -3.85), control: .init(x: -4.47, y: -3.32))
            ctx.move(to: .init(x: 0.55, y: -4.25))
            ctx.addCurve(to: .init(x: 6.85, y: 1.8),
                         control1: .init(x: 1.37, y: -1.22), control2: .init(x: 3.89, y: -3.29))
            ctx.addQuadCurve(to: .init(x: 5.92, y: -1), control: .init(x: 6.57, y: 0.14))
            ctx.addQuadCurve(to: .init(x: 2, y: -3.85), control: .init(x: 5.16, y: -2.87))
            ctx.fillPath()

            ctx.setAlpha(1)
            ctx.setLineWidth(1.06)
            for side: CGFloat in [-1, 1] {
                ctx.move(to: .init(x: 1.2 * side, y: 0.68))
                ctx.addCurve(to: .init(x: 3.8 * side, y: 0.68),
                             control1: .init(x: 1.86 * side, y: -0.55), control2: .init(x: 3.14 * side, y: -0.55))
            }
            ctx.strokePath()
            ctx.setLineWidth(0.96)
            ctx.move(to: .init(x: -1.63, y: 2.65))
            ctx.addQuadCurve(to: .init(x: 0, y: 2.65), control: .init(x: -0.82, y: 4.16))
            ctx.addQuadCurve(to: .init(x: 1.63, y: 2.65), control: .init(x: 0.82, y: 4.16))
            ctx.strokePath()
            ctx.endTransparencyLayer()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "OreoShot"
        return icon
    }
}
