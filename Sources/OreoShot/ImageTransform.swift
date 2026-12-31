import AppKit

enum ImageTransform: String, CaseIterable {
    case left = "向左旋转 90°"
    case right = "向右旋转 90°"
    case horizontal = "水平翻转"
    case vertical = "垂直翻转"

    var symbol: String {
        switch self {
        case .left: "rotate.left"
        case .right: "rotate.right"
        case .horizontal: "arrow.left.and.right"
        case .vertical: "arrow.up.and.down"
        }
    }

    // Integral coefficients keep pixel edges exact through repeated turns.
    var matrix: CGAffineTransform {
        switch self {
        case .left: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
        case .right: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        case .horizontal: CGAffineTransform(scaleX: -1, y: 1)
        case .vertical: CGAffineTransform(scaleX: 1, y: -1)
        }
    }
}

extension CGAffineTransform {
    func fitting(_ size: CGSize) -> CGAffineTransform {
        let box = CGRect(origin: .zero, size: size).applying(self)
        return concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
    }
}

extension Photo {
    func oriented(_ matrix: CGAffineTransform) -> Photo? {
        if matrix.isIdentity { return self }
        let box = extent.applying(matrix)
        let rgb = pixels.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.translateBy(x: 0, y: box.height)
        context.scaleBy(x: 1, y: -1)
        context.concatenate(matrix.fitting(size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(pixels, in: extent)
        return context.makeImage().map(Photo.init)
    }
}

extension Studio {
    func transform(_ operation: ImageTransform) {
        guard !busy, let shot = current, editor.prepareForOutput() else { return }
        guard shot.transform(operation) else {
            warn("无法变换图片", "图片过大或可用内存不足。")
            return
        }
        editor.setZoom(1)
        syncCurrentHistory()
    }
}
