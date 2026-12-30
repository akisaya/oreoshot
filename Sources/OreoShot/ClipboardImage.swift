import AppKit
import ImageIO

/// Register an immutable image immediately. Only a reader asking for TIFF pays
/// for that representation. PNG is prepared off the UI thread for other apps.
final class ClipboardImage: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private static let queue = DispatchQueue(label: "studio.oreoshot.clipboard", qos: .userInitiated)
    // The pasteboard can retain its provider until the next copy. Once the
    // PNG is ready, even a deferred TIFF request needs no persistent bitmap.
    private enum Source {
        case original(PNGEncoding)
        case png(Data)
    }
    private let lock = NSLock()
    private var source: Source
    @MainActor private var generation: Int?

    init(_ encoding: PNGEncoding) {
        source = .original(encoding)
    }

    @MainActor
    func write(to board: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        guard item.setDataProvider(self, forTypes: [.png, .tiff]) else { return false }
        board.clearContents()
        guard board.writeObjects([item]) else { return false }
        generation = board.changeCount
        let publish: @MainActor @Sendable (Data) -> Void = { [weak self] data in
            // Don't replace a later copy (including one made in another app).
            guard let self, board.changeCount == self.generation else { return }
            if board.setData(data, forType: .png) { self.generation = nil }
        }
        Self.queue.async { [weak self] in
            guard let self, let data = self.preparePNG() else { return }
            DispatchQueue.main.async { publish(data) }
        }
        return true
    }

    // Finish the promise before a quick quit, even if the main-queue publication
    // hasn't run yet. Never read a different application's clipboard contents.
    @MainActor
    func finishIfPending(on board: NSPasteboard) {
        guard let generation, board.changeCount == generation else { return }
        _ = board.data(forType: .png)
        self.generation = nil
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        let data: Data?
        switch type {
        case .png: data = preparePNG()
        case .tiff:
            switch lock.withLock({ source }) {
            case .original(let encoding):
                data = encoding.pixels.encoded(as: .tiff)
            case .png(let png):
                guard let decoder = CGImageSourceCreateWithData(png as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(decoder, 0, nil) else { return }
                data = image.encoded(as: .tiff)
            }
        default: return
        }
        if let data { item.setData(data, forType: type) }
    }

    private func preparePNG() -> Data? {
        switch lock.withLock({ source }) {
        case .png(let data): return data
        case .original(let encoding):
            guard let data = encoding.data() else { return nil }
            lock.withLock { source = .png(data) }
            return data
        }
    }
}
