import AppKit
import Darwin
import ImageIO

// Serialize image encoding and decoding off the main actor. A file has no
// directory entry by the time the first pixel is written. Even on a crash
// the system closes the last descriptor and reclaims the file.
private actor HistoryStorage {
    static let shared = HistoryStorage()

    func write(_ encoding: PNGEncoding) -> FileHandle? {
        guard !Task.isCancelled else { return nil }
        var path = Array(FileManager.default.temporaryDirectory
            .appendingPathComponent("OreoShot-XXXXXX").path.utf8CString)
        let fd = mkstemp(&path)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard unlink(&path) == 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              let data = encoding.data(), !Task.isCancelled else { return nil }
        do {
            try file.write(contentsOf: data)
            return file
        } catch { return nil }
    }

    func read(_ file: FileHandle) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            do {
                try file.seek(toOffset: 0)
                guard let data = try file.readToEnd(),
                      let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                return CGImageSourceCreateImageAtIndex(source, 0, options)
            } catch { return nil }
        }
    }
}

@MainActor
final class RecentImage: Identifiable {
    let id: UUID
    let title: String
    let originalBytes: Int
    private let placement: CGRect?
    private var snapshot: Markup.Snapshot
    private var cropRect: CGRect?
    private(set) var dimensions: String
    private(set) var thumbnail: NSImage
    private(set) weak var pendingPNG: PNGEncoding?
    private(set) var storage: Task<FileHandle?, Never>?

    init(_ shot: Shot) {
        id = shot.id
        title = shot.title
        placement = shot.originalPlacement
        snapshot = shot.snapshot
        cropRect = shot.cropRect
        dimensions = shot.photo.dimensions
        thumbnail = Self.preview(shot.photo.pixels)
        let pixels = shot.original.pixels
        originalBytes = pixels.bytesPerRow * pixels.height
        let encoding = PNGEncoding(pixels)
        pendingPNG = encoding
        storage = Task(priority: .utility) { await HistoryStorage.shared.write(encoding) }
    }

    deinit { storage?.cancel() }

    func discard() {
        storage?.cancel()
        storage = nil
    }

    func update(from shot: Shot) {
        snapshot = shot.snapshot
        if cropRect != shot.cropRect {
            cropRect = shot.cropRect
            dimensions = shot.photo.dimensions
            thumbnail = Self.preview(shot.photo.pixels)
        }
    }

    func load() async -> Shot? {
        guard let file = await storage?.value, !Task.isCancelled, storage != nil,
              let pixels = await HistoryStorage.shared.read(file), !Task.isCancelled, storage != nil
        else { return nil }
        return Shot(id: id, title: title, original: Photo(pixels), placement: placement, snapshot: snapshot)
    }

    // NSImage(cgImage:size:) alone would keep the full resolution backing.
    private static func preview(_ pixels: CGImage) -> NSImage {
        let scale = min(1, 160 / CGFloat(max(pixels.width, pixels.height)))
        let w = max(1, Int(CGFloat(pixels.width) * scale))
        let h = max(1, Int(CGFloat(pixels.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return NSImage(size: NSSize(width: w, height: h)) }
        context.interpolationQuality = .low
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: w, height: h))
        let size = NSSize(width: w, height: h)
        guard let image = context.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: image, size: size)
    }
}
