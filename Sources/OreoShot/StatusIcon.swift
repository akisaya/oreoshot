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

            // Leave space between the ears and the brackets.
            ctx.scaleBy(x: 0.65, y: 0.65)
            ctx.translateBy(x: -10, y: -8.75)
            ctx.setLineWidth(1.55)

            // Head and ears.
            let face = NSBezierPath()
            face.move(to: NSPoint(x: 1.9, y: 7.7))
            face.curve(to: NSPoint(x: 2.3, y: 1.9), controlPoint1: NSPoint(x: 1.6, y: 5.8), controlPoint2: NSPoint(x: 1.7, y: 3.6))
            face.curve(to: NSPoint(x: 7.3, y: 4.1), controlPoint1: NSPoint(x: 2.7, y: 0.5), controlPoint2: NSPoint(x: 5.4, y: 2.5))
            face.curve(to: NSPoint(x: 12.4, y: 3.9), controlPoint1: NSPoint(x: 9, y: 3.6), controlPoint2: NSPoint(x: 10.7, y: 3.5))
            face.curve(to: NSPoint(x: 17.2, y: 1.4), controlPoint1: NSPoint(x: 14.1, y: 2.2), controlPoint2: NSPoint(x: 16.7, y: 0.2))
            face.curve(to: NSPoint(x: 18, y: 7.2), controlPoint1: NSPoint(x: 18, y: 3.1), controlPoint2: NSPoint(x: 18.2, y: 5.3))
            face.curve(to: NSPoint(x: 10, y: 16.7), controlPoint1: NSPoint(x: 21, y: 12.9), controlPoint2: NSPoint(x: 17.1, y: 16.7))
            face.curve(to: NSPoint(x: 1.9, y: 7.7), controlPoint1: NSPoint(x: 3, y: 16.7), controlPoint2: NSPoint(x: -0.7, y: 13.6))
            face.close()
            face.lineWidth = 1.55
            face.lineJoinStyle = .round
            face.stroke()

            // Forehead patch.
            ctx.move(to: CGPoint(x: 9, y: 3.5))
            ctx.addCurve(to: CGPoint(x: 12.5, y: 5.7), control1: CGPoint(x: 8.6, y: 5.5), control2: CGPoint(x: 10.6, y: 7.3))
            ctx.addQuadCurve(to: CGPoint(x: 11.9, y: 3.6), control: CGPoint(x: 13.2, y: 5))
            ctx.fillPath()

            // Matching curved eyes and smile.
            for x: CGFloat in [6.35, 13.65] {
                ctx.move(to: CGPoint(x: x - 1.65, y: 9.8))
                ctx.addQuadCurve(to: CGPoint(x: x + 1.65, y: 9.8), control: CGPoint(x: x, y: 7.5))
            }
            ctx.strokePath()
            ctx.setLineWidth(1.4)
            ctx.move(to: CGPoint(x: 7.9, y: 12.4))
            ctx.addQuadCurve(to: CGPoint(x: 10, y: 12.4), control: CGPoint(x: 8.95, y: 14))
            ctx.addQuadCurve(to: CGPoint(x: 12.1, y: 12.4), control: CGPoint(x: 11.05, y: 14))
            ctx.strokePath()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "OreoShot"
        return icon
    }
}
