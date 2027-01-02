import AppKit
import ImageIO
import UniformTypeIdentifiers

// Only immutable data or a local file URL crosses to the decoder.
enum ImageInput: Sendable {
    case file(URL)
    case bitmap(Data)
    case pdf(Data)

    private static let maxPixels = 100_000_000

    func decode() -> CGImage? {
        let source: CGImageSource?
        switch self {
        case .file(let file):
            guard file.isFileURL else { return nil }
            let url = file.resolvingSymlinksInPath()
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            if url.pathExtension.lowercased() == "pdf" { return Self.render(CGPDFDocument(url as CFURL)) }
            source = CGImageSourceCreateWithURL(url as CFURL, nil)
        case .bitmap(let data):
            source = CGImageSourceCreateWithData(data as CFData, nil)
        case .pdf(let data):
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return Self.render(CGPDFDocument(provider))
        }
        guard let source, CGImageSourceGetCount(source) > 0,
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= Self.maxPixels / height else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func render(_ document: CGPDFDocument?) -> CGImage? {
        guard let document, document.isUnlocked, let page = document.page(at: 1) else { return nil }
        // Rasterize the first page at Retina resolution. Validate the scaled
        // dimensions before converting to Int or allocating a bitmap.
        let box = page.getBoxRect(.cropBox)
        let rotated = !page.rotationAngle.isMultiple(of: 180)
        let scale: CGFloat = 2
        let w = ceil((rotated ? box.height : box.width) * scale)
        let h = ceil((rotated ? box.width : box.height) * scale)
        guard w >= 1, h >= 1, w * h <= CGFloat(maxPixels),
              let context = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // The PDF transform fits the page in points without enlarging it.
        context.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: 0, width: w / scale, height: h / scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

@MainActor
struct ClipboardImageReader {
    private let board: NSPasteboard
    private let generation: Int
    private var types: [NSPasteboard.PasteboardType]

    init(_ board: NSPasteboard) {
        self.board = board
        generation = board.changeCount
        // board.types can advertise a synthesized TIFF for PNG-only data.
        // Requesting it after a size rejection would decode the PNG in AppKit.
        let offered = board.pasteboardItems?.first?.types ?? board.types ?? []
        let ranked = offered.compactMap { type -> (Int, NSPasteboard.PasteboardType)? in
            if type == .png { return (0, type) }
            if type == .tiff { return (1, type) }
            if type == .pdf || UTType(type.rawValue)?.conforms(to: .image) == true { return (2, type) }
            if type == .fileURL { return (3, type) }
            return nil
        }
        types = ranked.sorted { $0.0 > $1.0 }.map(\.1)
    }

    // Don't force a promised TIFF when the PNG works, or read a later copy
    // as a fallback if the pasteboard changed while decoding.
    mutating func next() -> ImageInput? {
        while board.changeCount == generation, let type = types.popLast() {
            if type == .fileURL {
                guard let string = board.string(forType: type), let url = URL(string: string),
                      url.isFileURL, board.changeCount == generation else { continue }
                return .file(url)
            }
            guard let data = board.data(forType: type), !data.isEmpty, board.changeCount == generation else { continue }
            return type == .pdf ? .pdf(data) : .bitmap(data)
        }
        return nil
    }
}
