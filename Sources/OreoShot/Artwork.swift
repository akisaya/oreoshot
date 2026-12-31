import AppKit
import ImageIO
import UniformTypeIdentifiers

extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16 & 255) / 255,
                  green: CGFloat(rgb >> 8 & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension CGRect {
    init(between a: CGPoint, and b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

extension CGPoint {
    func limited(to rect: CGRect) -> CGPoint {
        CGPoint(x: max(rect.minX, min(rect.maxX, x)), y: max(rect.minY, min(rect.maxY, y)))
    }
}

enum ToolbarIcon: ExpressibleByStringLiteral {
    case system(String), text, mosaic

    init(stringLiteral value: String) { self = .system(value) }
}

enum Tool: String, CaseIterable {
    case select, rectangle, ellipse, arrow, pen, highlighter, text, badge, mosaic

    var info: (symbol: ToolbarIcon, title: String, key: String) {
        switch self {
        case .select: return ("cursorarrow", "选择与移动", "V")
        case .rectangle: return ("rectangle", "矩形", "R")
        case .ellipse: return ("circle", "椭圆", "O")
        case .arrow: return ("arrow.up.right", "箭头", "A")
        case .pen: return ("pencil.tip", "画笔", "P")
        case .highlighter: return ("highlighter", "荧光笔", "H")
        case .text: return (.text, "文字", "T")
        case .badge: return ("1.circle", "序号", "N")
        case .mosaic: return (.mosaic, "马赛克", "M")
        }
    }
}

enum MosaicStyle: String, CaseIterable {
    case pixelated = "像素"
    case solid = "纯色"
}

struct Mark: Identifiable {
    let id = UUID()
    var tool: Tool
    var color: NSColor
    var width: CGFloat
    var points: [CGPoint]
    var text = ""
    var labelOrientation = CGAffineTransform.identity
    var mosaicStyle: MosaicStyle = .pixelated
    var fontSize: CGFloat { max(10, width * 6.5) }
    var start: CGPoint { points[0] }
    var end: CGPoint { points.last! }

    var textStyle: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: color]
    }

    var bounds: CGRect {
        switch tool {
        case .text:
            return CGRect(origin: .zero, size: (text as NSString).size(withAttributes: textStyle))
                .applying(labelOrientation).offsetBy(dx: start.x, dy: start.y)
        case .badge:
            let r = fontSize * 0.89
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        case .pen, .highlighter:
            let r = tool == .highlighter ? width * 2.5 : width / 2
            return points.reduce(CGRect(origin: start, size: .zero)) {
                $0.union(CGRect(origin: $1, size: .zero))
            }.insetBy(dx: -r, dy: -r)
        default: return CGRect(between: start, and: end)
        }
    }

    func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        let hit = bounds.insetBy(dx: -tolerance, dy: -tolerance)
        guard hit.contains(p) else { return false }
        if [.pen, .highlighter, .arrow].contains(tool) {
            let r = tolerance + width * (tool == .highlighter ? 2.5 : 1)
            return zip(points, points.dropFirst()).contains { a, b in
                let x = b.x - a.x, y = b.y - a.y
                let t = min(1, max(0, ((p.x - a.x) * x + (p.y - a.y) * y) / max(0.01, x*x + y*y)))
                return hypot(a.x + x*t - p.x, a.y + y*t - p.y) <= r
            }
        }
        return true
    }

    func moving(by offset: CGSize, in area: CGRect) -> Mark {
        let box = bounds
        // Partially cropped marks must not jump back inside the image on first drag.
        let dx = min(max(offset.width, min(0, area.minX - box.minX)), max(0, area.maxX - box.maxX))
        let dy = min(max(offset.height, min(0, area.minY - box.minY)), max(0, area.maxY - box.maxY))
        return translated(dx: dx, dy: dy)
    }

    func translated(dx: CGFloat, dy: CGFloat) -> Mark {
        var moved = self
        moved.points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        return moved
    }

    func draw(on photo: Photo, protectedAreas: [CGRect]) {
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        defer { context.restoreGState() }
        color.set()
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        if tool != .highlighter && tool != .mosaic {
            context.setShadow(offset: CGSize(width: 0, height: -width / 5), blur: width * 0.72,
                              color: NSColor.black.withAlphaComponent(0.24).cgColor)
        }

        if tool == .text || tool == .badge {
            context.translateBy(x: start.x, y: start.y)
            context.concatenate(labelOrientation)
            context.translateBy(x: -start.x, y: -start.y)
        }

        switch tool {
        case .select: break
        case .rectangle: context.stroke(bounds)
        case .ellipse: context.strokeEllipse(in: bounds)
        case .arrow:
            let dx = end.x - start.x, dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > 0 else { return }
            let head = min(width * 4.6, length * 0.44)
            context.translateBy(x: start.x, y: start.y)
            context.rotate(by: atan2(dy, dx))
            context.move(to: CGPoint(x: 0, y: -width * 0.36))
            context.addLine(to: CGPoint(x: length - head * 0.8, y: -width * 0.6))
            context.addLine(to: CGPoint(x: length - head, y: -head * 0.48))
            context.addLine(to: CGPoint(x: length, y: 0))
            context.addLine(to: CGPoint(x: length - head, y: head * 0.48))
            context.addLine(to: CGPoint(x: length - head * 0.8, y: width * 0.6))
            context.addLine(to: CGPoint(x: 0, y: width * 0.36))
            context.closePath()
            context.fillPath()
        case .pen, .highlighter:
            if tool == .highlighter {
                context.setAlpha(0.42)
                context.setLineWidth(width * 5)
            }
            context.addLines(between: points)
            context.strokePath()
        case .text:
            (text as NSString).draw(at: start, withAttributes: textStyle)
        case .badge:
            context.fillEllipse(in: bounds)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            let foreground: NSColor = color.usingColorSpace(.sRGB).map {
                ($0.redComponent * 0.3 + $0.greenComponent * 0.6 + $0.blueComponent * 0.1) > 0.75 ? .black : .white
            } ?? .white
            let style: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize * (text.count > 2 ? 0.68 : 1), weight: .bold),
                .foregroundColor: foreground
            ]
            let size = (text as NSString).size(withAttributes: style)
            (text as NSString).draw(at: CGPoint(x: start.x - size.width/2, y: start.y - size.height/2), withAttributes: style)
        case .mosaic:
            if mosaicStyle == .solid {
                // Cover every touched source pixel, including fractional drag edges.
                color.withAlphaComponent(1).setFill()
                context.fill(bounds.integral)
                return
            }
            context.clip(to: bounds)
            // Pixelation samples the original. Never restore those pixels over
            // a solid mask, even when a later pixelated patch overlaps it.
            for area in protectedAreas where area.intersects(bounds) {
                context.addRect(bounds)
                context.addRect(area)
                context.clip(using: .evenOdd)
            }
            NSGraphicsContext.current?.imageInterpolation = .none
            photo.pixelated.draw(in: photo.extent, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

// Copying an unmodified capture and caching its original can use the same
// PNG. Only the in-flight consumers own this work and its encoded buffer.
final class PNGEncoding: @unchecked Sendable {
    let pixels: CGImage
    private let lock = NSLock()
    private var encoded: Data?

    init(_ pixels: CGImage) { self.pixels = pixels }

    func data() -> Data? {
        lock.withLock {
            if encoded == nil { encoded = pixels.encoded(as: .png) }
            return encoded
        }
    }
}

extension CGImage {
    func encoded(as type: UTType) -> Data? {
        autoreleasepool {
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, type.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, self, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return Data(referencing: buffer)
        }
    }
}

// All mark coordinates, preview and output use the original image's top-left pixel as the origin.
final class Photo {
    let pixels: CGImage
    let image: NSImage
    let extent: CGRect
    var size: CGSize { extent.size }
    var dimensions: String { "\(pixels.width) × \(pixels.height) px" }

    init(_ pixels: CGImage) {
        self.pixels = pixels
        extent = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        image = NSImage(cgImage: pixels, size: extent.size)
    }

    lazy var pixelated: NSImage = {
        let w = max(1, pixels.width / 22), h = max(1, pixels.height / 22)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return NSImage(size: size) }
        ctx.interpolationQuality = .high
        ctx.draw(pixels, in: CGRect(x: 0, y: 0, width: w, height: h))
        return NSImage(cgImage: ctx.makeImage()!, size: CGSize(width: w, height: h))
    }()

    func draw(_ marks: [Mark]) {
        image.draw(in: extent, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        drawMarks(marks)
    }

    func drawMarks(_ marks: [Mark]) {
        var protectedAreas = [CGRect]()
        for mark in marks {
            mark.draw(on: self, protectedAreas: protectedAreas)
            if mark.tool == .mosaic && mark.mosaicStyle == .solid {
                protectedAreas.append(mark.bounds.integral)
            }
        }
    }

    func render(_ marks: [Mark], maxDimension: Int? = nil) -> CGImage? {
        if marks.isEmpty && maxDimension == nil { return pixels }
        // Render thumbnails directly at their target size. Even a small crop
        // needs an independent buffer so it doesn't retain the original image.
        let scale = maxDimension.map { min(1, CGFloat($0) / max(size.width, size.height)) } ?? 1
        let w = max(1, Int((size.width * scale).rounded()))
        let h = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: CGFloat(w) / size.width, y: -CGFloat(h) / size.height)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(marks)
        return ctx.makeImage()
    }
}

class Markup: ObservableObject {
    // A cropped CGImage retains its source buffer. Undo steps and recent
    // images therefore keep absolute crop rectangles, never cropped pixels.
    fileprivate struct Revision {
        let id = UUID()
        var marks: [Mark]
        var crop: CGRect?
        var orientation = CGAffineTransform.identity
    }
    struct Snapshot {
        fileprivate let revision: Revision
        var revisionID: UUID { revision.id }
        fileprivate let past: [Revision]
        fileprivate let future: [Revision]
    }
    var snapshot: Snapshot { Snapshot(revision: revision, past: past, future: future) }

    @Published private var revision: Revision
    var marks: [Mark] { revision.marks }
    var cropRect: CGRect? { revision.crop }
    var swapsAxes: Bool { revision.orientation.a == 0 }
    private var cropSource: Photo?
    private(set) var croppedPhoto: Photo?
    @Published var selected: UUID?
    private var past = [Revision]()
    private var future = [Revision]()
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var selectedMark: Mark? { marks.first { $0.id == selected } }

    init(marks: [Mark] = []) { revision = Revision(marks: marks) }

    init(copying markup: Markup) {
        revision = markup.revision
        past = markup.past
        future = markup.future
        cropSource = markup.cropSource
        croppedPhoto = markup.croppedPhoto
    }

    init(restoring snapshot: Snapshot, original: Photo) {
        revision = snapshot.revision
        past = snapshot.past
        future = snapshot.future
        cropSource = original
        if revision.crop != nil || !revision.orientation.isIdentity {
            croppedPhoto = Self.renderBase(revision, from: original)
        }
    }

    func commit(_ updated: [Mark]) {
        commit(Revision(marks: updated, crop: revision.crop, orientation: revision.orientation))
    }

    private func commit(_ updated: Revision) {
        past.append(revision)
        if past.count > 80 { past.removeFirst() }
        future.removeAll()
        revision = updated
    }

    @discardableResult
    func crop(to selection: CGRect, in photo: Photo) -> Bool {
        guard !selection.standardized.isEmpty, !selection.isInfinite else { return false }
        let rect = selection.standardized.integral.intersection(photo.extent)
        guard !rect.isEmpty, rect != photo.extent, let pixels = photo.pixels.cropping(to: rect) else { return false }
        let offset = cropRect?.origin ?? .zero
        let unrotated = revision.orientation.inverted().fitting(photo.size)
        let absolute = rect.applying(unrotated).offsetBy(dx: offset.x, dy: offset.y)
        let remaining = marks.compactMap { mark -> Mark? in
            let margin = mark.tool == .arrow ? 3 * mark.width : 1.5 * mark.width
            guard mark.bounds.insetBy(dx: -margin, dy: -margin).intersects(rect) else { return nil }
            return mark.translated(dx: -rect.minX, dy: -rect.minY)
        }
        selected = nil
        if cropSource == nil { cropSource = photo }
        croppedPhoto = Photo(pixels)
        commit(Revision(marks: remaining, crop: absolute, orientation: revision.orientation))
        return true
    }

    // Keep one original plus a crop and a matrix per revision, never a bitmap per undo.
    private static func renderBase(_ step: Revision, from original: Photo) -> Photo? {
        var base = original
        if let rect = step.crop {
            guard let pixels = original.pixels.cropping(to: rect) else { return nil }
            base = Photo(pixels)
        }
        return base.oriented(step.orientation)
    }

    fileprivate func transform(_ operation: ImageTransform, in photo: Photo, original: Photo) -> Bool {
        let matrix = operation.matrix
        let change = matrix.fitting(photo.size)
        let marks = marks.map { mark in
            var result = mark
            result.points = mark.points.map { $0.applying(change) }
            result.labelOrientation = mark.labelOrientation.concatenating(matrix)
            return result
        }
        let next = Revision(marks: marks, crop: cropRect, orientation: revision.orientation.concatenating(matrix))
        guard let base = Self.renderBase(next, from: original) else { return false }
        selected = nil
        cropSource = original
        croppedPhoto = base === original ? nil : base
        commit(next)
        return true
    }

    func put(_ mark: Mark) {
        var updated = marks
        if let index = updated.firstIndex(where: { $0.id == mark.id }) {
            updated[index] = mark
        } else {
            updated.append(mark)
        }
        commit(updated)
    }

    func deleteSelection() {
        guard let selected else { return }
        commit(marks.filter { $0.id != selected })
        self.selected = nil
    }

    func undo() {
        guard let previous = past.last, restoreBase(previous) else { return }
        past.removeLast()
        future.append(revision)
        revision = previous
        selected = nil
    }

    func redo() {
        guard let next = future.last, restoreBase(next) else { return }
        future.removeLast()
        past.append(revision)
        revision = next
        selected = nil
    }

    private func restoreBase(_ step: Revision) -> Bool {
        if step.crop == cropRect && step.orientation == revision.orientation { return true }
        guard let original = cropSource, let base = Self.renderBase(step, from: original) else { return false }
        croppedPhoto = base === original ? nil : base
        return true
    }

    var hasValidBase: Bool { croppedPhoto != nil || (cropRect == nil && revision.orientation.isIdentity) }
}

final class Shot: Markup, Identifiable {
    let id: UUID
    let title: String
    let original: Photo
    let originalPlacement: CGRect?
    var photo: Photo { croppedPhoto ?? original }
    var placement: CGRect? {
        guard let box = originalPlacement else { return nil }
        let cropRect = cropRect ?? original.extent
        let sx = box.width / original.size.width, sy = box.height / original.size.height
        // Screen coordinates start at the bottom left, image pixels at the top left.
        let rect = CGRect(x: box.minX + cropRect.minX * sx, y: box.maxY - cropRect.maxY * sy,
                          width: cropRect.width * sx, height: cropRect.height * sy)
        guard swapsAxes else { return rect }
        return CGRect(x: rect.midX - rect.height/2, y: rect.midY - rect.width/2, width: rect.height, height: rect.width)
    }

    func transform(_ operation: ImageTransform) -> Bool {
        transform(operation, in: photo, original: original)
    }

    init(_ title: String, photo: Photo, marks: [Mark] = [], placement: CGRect? = nil) {
        id = UUID()
        self.title = title
        original = photo
        originalPlacement = placement
        super.init(marks: marks)
    }

    init(_ title: String, photo: Photo, edits: Markup, placement: CGRect) {
        id = UUID()
        self.title = title
        original = photo
        originalPlacement = placement
        super.init(copying: edits)
    }

    init(id: UUID, title: String, original: Photo, placement: CGRect?, snapshot: Snapshot) {
        self.id = id
        self.title = title
        self.original = original
        originalPlacement = placement
        super.init(restoring: snapshot, original: original)
    }

    func duplicate() -> Shot { Shot(title, photo: photo, marks: marks, placement: placement) }
}
