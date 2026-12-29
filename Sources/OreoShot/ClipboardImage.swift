import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Register an immutable image immediately. Only a reader asking for TIFF pays
/// for that representation. PNG is prepared off the UI thread for other apps.
final class ClipboardImage: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private static let queue = DispatchQueue(label: "studio.oreoshot.clipboard", qos: .userInitiated)
    private let image: CGImage
    // CGImage is immutable. Only the serial encoder touches the cache, including
    // when the pasteboard requests an image before the background job finishes.
    private var png: Data?
    @MainActor private var generation: Int?

    init(_ image: CGImage) { self.image = image }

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
            if board.setData(data, forType: .png) {
                self.generation = nil
                Self.queue.async { [weak self] in self?.png = nil }
            }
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
        case .png: data = Self.queue.sync { preparePNG() }
        case .tiff: data = encode(.tiff)
        default: return
        }
        if let data { item.setData(data, forType: type) }
    }

    private func preparePNG() -> Data? {
        if png == nil { png = encode(.png) }
        return png
    }

    private func encode(_ type: UTType) -> Data? {
        autoreleasepool {
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, type.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return Data(referencing: buffer)
        }
    }
}
