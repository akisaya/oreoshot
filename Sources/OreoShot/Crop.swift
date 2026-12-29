import SwiftUI

// Geometry is always in the current image's pixel space, including on Retina displays.
struct CropSelection {
    let extent: CGRect
    private(set) var rect: CGRect
    private var drag: Drag?

    private enum Drag {
        case draw(CGPoint)
        case move(CGRect, CGPoint)
        case resize(CGRect, CGPoint, horizontal: Int, vertical: Int)
    }

    init(extent: CGRect) {
        self.extent = extent
        rect = extent
    }

    private func edge(_ value: CGFloat, _ min: CGFloat, _ max: CGFloat, _ radius: CGFloat) -> Int {
        if abs(value - min) <= radius && value < (min + max) / 2 { return -1 }
        if abs(value - max) <= radius { return 1 }
        return 0
    }

    mutating func begin(at point: CGPoint, scale: CGFloat) {
        let radius = 7 / scale
        guard extent.insetBy(dx: -radius, dy: -radius).contains(point) else { return }
        if rect.insetBy(dx: -radius, dy: -radius).contains(point) {
            let x = edge(point.x, rect.minX, rect.maxX, min(radius, rect.width / 3))
            let y = edge(point.y, rect.minY, rect.maxY, min(radius, rect.height / 3))
            if x != 0 || y != 0 {
                drag = .resize(rect, point, horizontal: x, vertical: y)
                return
            }
            if rect != extent && rect.contains(point) {
                drag = .move(rect, point)
                return
            }
        }
        drag = .draw(point.limited(to: extent))
    }

    mutating func update(to point: CGPoint) {
        switch drag {
        case .draw(let anchor):
            let end = point.limited(to: extent)
            guard abs(end.x - anchor.x) >= 1, abs(end.y - anchor.y) >= 1 else { return }
            rect = CGRect(between: CGPoint(x: anchor.x.rounded(), y: anchor.y.rounded()),
                          and: CGPoint(x: end.x.rounded(), y: end.y.rounded()))
        case .move(let initial, let start):
            let limits = CGRect(x: 0, y: 0, width: extent.width - initial.width, height: extent.height - initial.height)
            let moved = initial.offsetBy(dx: (point.x - start.x).rounded(), dy: (point.y - start.y).rounded())
            rect = CGRect(origin: moved.origin.limited(to: limits), size: initial.size)
        case .resize(let initial, let start, let x, let y):
            let dx = (point.x - start.x).rounded(), dy = (point.y - start.y).rounded()
            var a = initial.origin, b = CGPoint(x: initial.maxX, y: initial.maxY)
            if x < 0 { a.x = min(b.x - 1, max(0, a.x + dx)) }
            if x > 0 { b.x = max(a.x + 1, min(extent.maxX, b.x + dx)) }
            if y < 0 { a.y = min(b.y - 1, max(0, a.y + dy)) }
            if y > 0 { b.y = max(a.y + 1, min(extent.maxY, b.y + dy)) }
            rect = CGRect(between: a, and: b)
        case nil: break
        }
    }

    mutating func end() { drag = nil }

    func frame(in picture: CGRect, scale: CGFloat) -> CGRect {
        rect.applying(CGAffineTransform(scaleX: scale, y: scale)).offsetBy(dx: picture.minX, dy: picture.minY)
    }

    func draw(in picture: CGRect, scale: CGFloat) {
        let box = frame(in: picture, scale: scale)
        let shade = NSBezierPath(rect: picture)
        shade.windingRule = .evenOdd
        shade.appendRect(box)
        NSColor.black.withAlphaComponent(0.48).setFill()
        shade.fill()

        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        defer { context.restoreGState() }
        context.setShadow(offset: .zero, blur: 2, color: NSColor.black.withAlphaComponent(0.75).cgColor)
        context.setLineWidth(1)
        if min(box.width, box.height) >= 48 {
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.46).cgColor)
            for i in 1...2 {
                let x = box.minX + box.width * CGFloat(i) / 3
                let y = box.minY + box.height * CGFloat(i) / 3
                context.move(to: CGPoint(x: x, y: box.minY))
                context.addLine(to: CGPoint(x: x, y: box.maxY))
                context.move(to: CGPoint(x: box.minX, y: y))
                context.addLine(to: CGPoint(x: box.maxX, y: y))
            }
            context.strokePath()
        }
        context.setStrokeColor(NSColor.white.cgColor)
        context.stroke(box.insetBy(dx: 0.5, dy: 0.5))
        guard min(box.width, box.height) >= 6 else { return }
        let handle = min(15, min(box.width, box.height) / 4)
        let rim = box.insetBy(dx: 1.5, dy: 1.5)
        context.setLineWidth(3)
        context.setLineJoin(.round)
        for x in [rim.minX, rim.maxX] {
            for y in [rim.minY, rim.maxY] {
                context.move(to: CGPoint(x: x + (x == rim.minX ? handle : -handle), y: y))
                context.addLine(to: CGPoint(x: x, y: y))
                context.addLine(to: CGPoint(x: x, y: y + (y == rim.minY ? handle : -handle)))
            }
            if rim.height > 64 {
                context.move(to: CGPoint(x: x, y: rim.midY - 8))
                context.addLine(to: CGPoint(x: x, y: rim.midY + 8))
            }
        }
        if rim.width > 64 {
            for y in [rim.minY, rim.maxY] {
                context.move(to: CGPoint(x: rim.midX - 8, y: y))
                context.addLine(to: CGPoint(x: rim.midX + 8, y: y))
            }
        }
        context.strokePath()
    }
}

struct CropControls: View {
    @ObservedObject var editor: Editor
    var move: ((CGSize) -> Void)?

    var body: some View {
        if let crop = editor.crop {
            HStack(spacing: 10) {
                if let move {
                    BarGrip(move: move).frame(width: 15, height: 28).help("拖动工具栏 · Tab 隐藏或显示")
                }
                Image(systemName: "crop").font(.system(size: 15, weight: .semibold))
                Text(verbatim: "\(Int(crop.rect.width)) × \(Int(crop.rect.height)) px")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .frame(width: 120)
                Divider().frame(height: 16)
                Button { editor.crop = CropSelection(extent: crop.extent) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 24, height: 28)
                }.buttonStyle(.plain).disabled(crop.rect == crop.extent)
                    .help("重置裁切框").accessibilityLabel("重置裁切框")
                Button("取消") { editor.cancelCrop() }.buttonStyle(.plain).help("取消裁切 (Esc)")
                Button { editor.applyCrop() } label: {
                    Label("完成", systemImage: "checkmark").fontWeight(.semibold)
                        .padding(.horizontal, 10).frame(height: 28)
                        .foregroundStyle(.white)
                        .background(Color(red: 0.385, green: 0.324, blue: 0.937), in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).help("完成裁切 (↩)")
            }
            .font(.system(size: 13, weight: .medium))
            .fixedSize().padding(.leading, move == nil ? 13 : 7).padding(.trailing, 7).padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.13)))
        }
    }
}
