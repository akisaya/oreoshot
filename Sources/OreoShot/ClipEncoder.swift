import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum RecordingFormat: String, CaseIterable {
    case gif, mp4

    static let defaultFormat: Self = .gif
    var fps: Int { self == .gif ? 8 : 24 }
    var type: UTType { self == .gif ? .gif : .mpeg4Movie }

    func dimensions(_ region: CaptureRegion) -> (width: Int, height: Int) {
        let maxEdge = self == .gif ? 720 : 1600
        let ratio = min(1, Double(maxEdge) / Double(max(region.width, region.height)))
        func even(_ value: Int) -> Int { Int((Double(value) * ratio / 2).rounded()) * 2 }
        return (even(region.width), even(region.height))
    }
}

enum RecordingError: LocalizedError {
    case tooSmall, encoding, noFrames
    var errorDescription: String? {
        switch self {
        case .tooSmall: "录制区域过小，请扩大选区。"
        case .encoding: "无法编码录屏，请检查磁盘空间后重试。"
        case .noFrames: "还没有收到画面，请稍后再停止录制。"
        }
    }
}

// Called exclusively on the stream output queue. Preserve idle time even when
// ScreenCaptureKit omits unchanged frames for several seconds.
final class ClipEncoder {
    private let format: RecordingFormat
    private var gif: GIFWriter?
    private var writer: AVAssetWriter?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var lastBuffer: CVPixelBuffer?
    private var lastTime: Double = -1

    init(url: URL, format: RecordingFormat, width: Int, height: Int) throws {
        guard width >= 16, height >= 16 else { throw RecordingError.tooSmall }
        self.format = format
        if format == .gif {
            gif = try GIFWriter(url: url, width: width, height: height)
            return
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: min(2_400_000, max(180_000, width * height * 2)),
            AVVideoExpectedSourceFrameRateKey: format.fps,
            AVVideoMaxKeyFrameIntervalKey: format.fps * 3,
            AVVideoAllowFrameReorderingKey: false
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecordingError.encoding }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                                                         sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? RecordingError.encoding }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.adaptor = adaptor
    }

    func append(_ buffer: CVPixelBuffer, seconds: Double) throws {
        guard seconds.isFinite, seconds >= 0, seconds > lastTime else { return }
        if let gif {
            try gif.append(buffer, seconds: seconds)
        } else if let writer, let adaptor {
            guard writer.status == .writing else { throw writer.error ?? RecordingError.encoding }
            guard adaptor.assetWriterInput.isReadyForMoreMediaData else { return }
            guard adaptor.append(buffer, withPresentationTime: CMTime(seconds: seconds, preferredTimescale: 60000))
            else { throw writer.error ?? RecordingError.encoding }
            lastBuffer = buffer
        }
        lastTime = seconds
    }

    func finish(seconds: Double, completion: @escaping (Error?) -> Void) {
        guard lastTime >= 0 else {
            cancel()
            completion(RecordingError.noFrames)
            return
        }
        let interval = 1 / Double(format.fps)
        let end = max(seconds, lastTime + interval)
        if let gif {
            do { try gif.finish(seconds: end); completion(nil) }
            catch { completion(error) }
        } else if let writer, let adaptor {
            // A final sample gives a completely static recording a playable duration.
            if let lastBuffer, end - lastTime > interval * 2, adaptor.assetWriterInput.isReadyForMoreMediaData {
                _ = adaptor.append(lastBuffer, withPresentationTime: CMTime(seconds: end - interval, preferredTimescale: 60000))
            }
            self.lastBuffer = nil
            guard writer.status == .writing else { completion(writer.error ?? RecordingError.encoding); return }
            writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 60000))
            adaptor.assetWriterInput.markAsFinished()
            writer.finishWriting { completion(writer.status == .completed ? nil : writer.error ?? RecordingError.encoding) }
        }
    }

    func cancel() {
        if writer?.status == .writing { writer?.cancelWriting() }
        lastBuffer = nil
        gif = nil
    }
}

// Keep only the previous pixels and one pending compressed frame. ImageIO handles
// quantisation and LZW. Store each changed rectangle with its own GIF palette.
private final class GIFWriter {
    private let file: FileHandle
    private let width: Int
    private let height: Int
    private var previous: Data?
    private var pending = Data()
    private var startTick = 0

    init(url: URL, width: Int, height: Int) throws {
        self.width = width
        self.height = height
        var header = Data("GIF89a".utf8)
        header.word(width)
        header.word(height)
        header.append(contentsOf: [0x70, 0, 0, 0x21, 0xff, 11])
        header.append(contentsOf: "NETSCAPE2.0".utf8)
        header.append(contentsOf: [3, 1, 0, 0, 0])
        try header.write(to: url, options: .withoutOverwriting)
        file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
    }

    func append(_ buffer: CVPixelBuffer, seconds: Double) throws {
        guard CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw RecordingError.encoding }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw RecordingError.encoding }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let count = stride * height
        var rect = CGRect(x: 0, y: 0, width: width, height: height)
        if let previous, previous.count == count {
            rect = previous.withUnsafeBytes { old in
                var left = width, top = height, right = -1, bottom = -1
                for row in 0..<height {
                    let a = old.baseAddress!.advanced(by: row * stride).assumingMemoryBound(to: UInt32.self)
                    let b = base.advanced(by: row * stride).assumingMemoryBound(to: UInt32.self)
                    if memcmp(a, b, width * 4) == 0 { continue }
                    top = min(top, row)
                    bottom = row
                    var x = 0
                    while x < left && a[x] == b[x] { x += 1 }
                    left = min(left, x)
                    x = width - 1
                    while x > right && a[x] == b[x] { x -= 1 }
                    right = max(right, x)
                }
                guard right >= left else { return .zero }
                return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            }
        }
        guard !rect.isEmpty else { return }
        let pixels = Data(bytes: base, count: count)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent)?.cropping(to: rect)
        else { throw RecordingError.encoding }
        let frame = try Self.encode(image, origin: rect.origin)
        let tick = Int((seconds * 100).rounded())
        if !pending.isEmpty { try flush(until: tick) }
        startTick = tick
        pending = frame
        previous = pixels
    }

    private static func encode(_ image: CGImage, origin: CGPoint) throws -> Data {
        let compressed = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(compressed, UTType.gif.identifier as CFString, 1, nil)
        else { throw RecordingError.encoding }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw RecordingError.encoding }
        let bytes = compressed as Data
        guard bytes.count > 13, bytes.last == 0x3b else { throw RecordingError.encoding }
        func paletteLength(_ flags: UInt8) -> Int {
            flags & 0x80 == 0 ? 0 : 6 << Int(flags & 7)
        }
        var flags = bytes[10]
        var palette = 13
        var i = palette + paletteLength(flags)
        // Skip ImageIO's optional extension sub-blocks before the image descriptor.
        while i < bytes.count && bytes[i] == 0x21 {
            i += 2
            while i < bytes.count && bytes[i] != 0 { i += 1 + Int(bytes[i]) }
            i += 1
        }
        guard i + 10 < bytes.count, bytes[i] == 0x2c else { throw RecordingError.encoding }
        let descriptor = bytes[i + 9]
        i += 10
        if descriptor & 0x80 != 0 {
            flags = descriptor
            palette = i
            i += paletteLength(flags)
        }
        guard paletteLength(flags) > 0, i < bytes.count - 1 else { throw RecordingError.encoding }
        var result = Data([0x2c])
        for value in [Int(origin.x), Int(origin.y), image.width, image.height] { result.word(value) }
        result.append(0x80 | (descriptor & 0x40) | (flags & 7))
        result.append(bytes[palette..<(palette + paletteLength(flags))])
        result.append(bytes[i..<(bytes.count - 1)])
        return result
    }

    private func flush(until tick: Int) throws {
        var remaining = max(2, tick - startTick)
        while remaining > 0 {
            let delay = min(65535, remaining)
            var control = Data([0x21, 0xf9, 4, 4]) // Keep this rectangle for the next frame.
            control.word(delay)
            control.append(contentsOf: [0, 0])
            try file.write(contentsOf: control)
            try file.write(contentsOf: pending)
            remaining -= delay
        }
    }

    func finish(seconds: Double) throws {
        try flush(until: Int((seconds * 100).rounded()))
        try file.write(contentsOf: Data([0x3b]))
        try file.close()
    }
}

private extension Data {
    mutating func word(_ value: Int) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }
}
