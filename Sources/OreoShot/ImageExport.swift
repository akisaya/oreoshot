import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageFormat: String, CaseIterable {
    case png = "PNG", jpeg = "JPEG", heic = "HEIC", tiff = "TIFF"

    var type: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .tiff: .tiff
        }
    }

    var lossy: Bool { self == .jpeg || self == .heic }
    var suffix: String { type.preferredFilenameExtension ?? rawValue.lowercased() }
}

struct ImageExport {
    var format = ImageFormat.png
    var quality = 85
    var percent = 100

    func size(of image: CGImage) -> CGSize {
        let scale = CGFloat(min(100, max(1, percent))) / 100
        return CGSize(width: max(1, (CGFloat(image.width) * scale).rounded()),
                      height: max(1, (CGFloat(image.height) * scale).rounded()))
    }

    func encode(_ source: CGImage) -> Data? {
        autoreleasepool {
            let size = size(of: source)
            var image = source
            if percent != 100 || format.lossy {
                let alpha: CGImageAlphaInfo = format.lossy ? .noneSkipLast : .premultipliedLast
                guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                              bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: alpha.rawValue) else { return nil }
                let bounds = CGRect(origin: .zero, size: size)
                if format.lossy {
                    context.setFillColor(gray: 1, alpha: 1)
                    context.fill(bounds)
                }
                context.interpolationQuality = .high
                context.draw(source, in: bounds)
                guard let scaled = context.makeImage() else { return nil }
                image = scaled
            }
            if !format.lossy { return image.encoded(as: format.type) }
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, format.type.identifier as CFString, 1, nil)
            else { return nil }
            let options = [kCGImageDestinationLossyCompressionQuality: Double(max(1, min(100, quality))) / 100]
            CGImageDestinationAddImage(destination, image, options as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return Data(referencing: buffer)
        }
    }
}

// One native save panel is shared by screenshot, editor and pin exports.
@MainActor
final class ExportPanel: NSObject {
    let panel = NSSavePanel()
    let format = NSPopUpButton()
    let quality = NSSlider(value: 85, minValue: 1, maxValue: 100, target: nil, action: nil)
    let scale = NSSlider(value: 100, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let qualityLabel = NSTextField(labelWithString: "")
    private let pixelLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let image: CGImage
    private let formats: [ImageFormat]
    private let queue = DispatchQueue(label: "studio.oreoshot.export", qos: .userInitiated)
    private var preview: DispatchWorkItem?
    private var revision = 0
    private(set) var data: Data?
    private(set) var options = ImageExport()

    init(image: CGImage, compress: Bool = false) {
        self.image = image
        formats = compress ? [.jpeg, .heic] : ImageFormat.allCases
        super.init()
        panel.nameFieldStringValue = Studio.exportFilename(suffix: formats[0].suffix, compressed: compress)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.prompt = compress ? "保存压缩副本" : "导出"
        if compress { panel.message = "图片压缩" }
        format.addItems(withTitles: formats.map(\.rawValue))
        let controls: [NSControl] = [format, scale, quality]
        let labels = ["图片格式", "缩放比例", "压缩质量"]
        for (index, control) in controls.enumerated() {
            control.setAccessibilityLabel(labels[index])
            control.target = self
            control.action = #selector(update)
        }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "格式"), format, sizeLabel],
            [NSTextField(labelWithString: "尺寸"), scale, pixelLabel],
            [NSTextField(labelWithString: "质量"), quality, qualityLabel]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 150
        grid.column(at: 2).width = 190
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.translatesAutoresizingMaskIntoConstraints = false
        let box = NSView(frame: CGRect(x: 0, y: 0, width: 440, height: 110))
        box.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        panel.accessoryView = box
        update()
    }

    @objc func update() {
        let next = formats[format.indexOfSelectedItem]
        let name = panel.nameFieldStringValue as NSString
        if next != options.format {
            let stem = ImageFormat.allCases.contains { $0.type.tags[.filenameExtension]?.contains(name.pathExtension.lowercased()) == true }
                ? name.deletingPathExtension : name as String
            panel.allowedContentTypes = [next.type]
            panel.nameFieldStringValue = stem + "." + next.suffix
        } else if panel.allowedContentTypes != [next.type] {
            panel.allowedContentTypes = [next.type]
        }
        options = ImageExport(format: next, quality: quality.integerValue, percent: scale.integerValue)
        let size = options.size(of: image)
        pixelLabel.stringValue = "\(options.percent)% · \(Int(size.width)) × \(Int(size.height)) px"
        quality.isEnabled = next.lossy
        qualityLabel.stringValue = next.lossy ? "\(options.quality)% · 透明处填白" : "无损编码"
        sizeLabel.stringValue = "正在计算大小…"
        data = nil
        revision += 1
        preview?.cancel()
        let job = DispatchWorkItem { [weak self, revision, options, image] in
            let result = options.encode(image)
            RunLoop.main.perform(inModes: [.default, .modalPanel]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.revision == revision else { return }
                    self.data = result
                    self.sizeLabel.stringValue = result.map {
                        ByteCountFormatter.string(fromByteCount: Int64($0.count), countStyle: .file)
                    } ?? "格式或尺寸不支持"
                }
            }
        }
        preview = job
        queue.asyncAfter(deadline: .now() + .milliseconds(160), execute: job)
    }

    func save() throws -> URL? {
        guard panel.runModal() == .OK, let url = panel.url else { preview?.cancel(); return nil }
        preview?.cancel()
        guard let encoded = data ?? options.encode(image) else { throw CocoaError(.fileWriteUnknown) }
        try encoded.write(to: url, options: .atomic)
        return url
    }
}
