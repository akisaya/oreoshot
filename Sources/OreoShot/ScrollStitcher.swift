import CoreGraphics
import CoreVideo
import Foundation

enum ScrollError: LocalizedError {
    case size, pixels, noFrame

    var errorDescription: String? {
        switch self {
        case .size: "请重新框选可滚动的正文区域，宽度至少 64 像素，高度至少 120 像素。"
        case .pixels: "画面尺寸或像素格式发生变化，请重新选择区域。"
        case .noFrame: "还没有收到画面，请重新开始长截图。"
        }
    }
}

enum ScrollStatus: Equatable {
    case ready, added, revisiting, lost, limit
}

// Samples keep every scan line, including odd Retina pixels. Horizontal
// subsampling and ignoring the scrollbar only affect registration, never output.
private struct ScrollSample {
    private static let columns = 128
    private let values: [UInt32]
    private let height: Int

    init(_ base: UnsafeRawPointer, width: Int, height: Int, stride: Int) {
        self.height = height
        let inset = min(36, width / 16)
        let xs = (0..<Self.columns).map { inset + (width - 2 * inset) * $0 / Self.columns }
        var samples = [UInt32]()
        samples.reserveCapacity(height * Self.columns)
        for y in 0..<height {
            let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
            for x in xs { samples.append(row[x]) }
        }
        values = samples
    }

    // Positive offset means the document has scrolled down. seam is the
    // first row below the cut, measured in the incoming frame.
    enum Match {
        case stationary, uncertain
        case aligned(offset: Int, seam: Int)
    }

    private func distance(_ a: UInt32, _ b: UInt32) -> Int {
        if a == b { return 0 }
        return max(abs(Int(a & 255) - Int(b & 255)),
                   abs(Int((a >> 8) & 255) - Int((b >> 8) & 255)),
                   abs(Int((a >> 16) & 255) - Int((b >> 16) & 255)))
    }

    func match(_ next: ScrollSample) -> Match {
        let n = Self.columns
        let old = values, new = next.values
        var first = height, end = 0
        var changedRows = 0
        for y in 0..<height {
            let row = y * n
            var changed = 0
            for i in row..<(row + n) where distance(old[i], new[i]) > 8 {
                changed += 1
                if changed == 2 { break }
            }
            if changed >= 2 {
                first = min(first, y)
                end = y + 1
                changedRows += 1
            }
        }
        // A caret, a hover highlight or a clock should not advance the image.
        guard changedRows >= max(6, height / 80), end - first >= height / 6 else { return .stationary }
        let overlap = max(36, height / 5)
        let limit = end - first - overlap
        guard limit > 0 else { return .uncertain }

        // Vote for translations, using two distinctive vertical edges per
        // sampled row. Scan both directions so that a reverse scroll can't
        // masquerade as the next copy of a repeating line.
        var votes = [Int](repeating: 0, count: limit * 2 + 1)
        for y in stride(from: first, to: end - 2, by: max(1, changedRows / 200)) {
            let row = y * n
            var left = 0, right = 0, l = 0, r = 0
            for x in 0..<n {
                let i = row + x
                let contrast = distance(new[i], new[i + n * 2])
                guard contrast > min(l, r), distance(new[i], old[i]) > 8 else { continue }
                if x < n / 2 {
                    if contrast > l { left = x; l = contrast }
                } else if contrast > r { right = x; r = contrast }
            }
            guard max(l, r) > 8 else { continue }
            let a = row + (l > r ? left : right)
            let b = row + (l > r ? right : left)
            let low = max(-limit, first - y)
            let high = min(limit, end - 3 - y)
            for dy in low...high where dy != 0 {
                let d = dy * n
                guard distance(new[a], old[a+d]) <= 8,
                      distance(new[a+2*n], old[a+d+2*n]) <= 8 else { continue }
                if min(l, r) > 8 && (distance(new[b], old[b+d]) > 8 ||
                                     distance(new[b+2*n], old[b+d+2*n]) > 8) { continue }
                votes[dy + limit] += 1
            }
        }
        guard let peak = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[peak] >= 5 else {
            return .uncertain
        }
        let offset = peak - limit
        // Verify the entire moving region, independently of the sparse votes.
        // Exact repeating patterns have several equally valid alignments.
        guard let best = verify(next, offset: offset, range: first..<end) else { return .uncertain }
        votes[peak] = 0
        if let other = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[other] >= 5,
           let alternative = verify(next, offset: other - limit, range: first..<end),
           alternative.score >= best.score - 0.01 {
            return .uncertain
        }
        return .aligned(offset: offset, seam: best.seam)
    }

    private func verify(_ next: ScrollSample, offset: Int, range: Range<Int>) -> (seam: Int, score: Double)? {
        let n = Self.columns
        let old = values, new = next.values
        let low = range.lowerBound + max(0, -offset)
        let high = range.upperBound - max(0, offset)
        let middle = (low + high) / 2
        var total = 0, matches = 0, first = high, last = low
        var best = Int.max, seam = middle
        for y in low..<high {
            let row = y * n, d = offset * n
            var errors = 0, support = 0
            for i in row..<(row + n) {
                let aligned = distance(new[i], old[i+d]) <= 10
                if !aligned { errors += 1 }
                // Large areas of slightly different background (e.g. zebra
                // striping) mustn't outvote the actual text and line numbers.
                let change = max(distance(new[i], old[i]), distance(new[i+d], old[i+d]))
                guard change > 8 else { continue }
                let weight = min(96, change - 8)
                total += weight
                if aligned { matches += weight; support += 1 }
            }
            if support >= 2 { first = min(first, y); last = y }
            // Put the cut inside the overlap, away from pinned headers and
            // footers. Prefer an unbroken scan line near the middle.
            let cost = errors * (high - low) + abs(y - middle)
            if abs(y - middle) <= (high - low) / 4 && cost < best {
                best = cost
                seam = y
            }
        }
        guard last - first >= (high - low) / 4, total >= 512, matches * 100 >= total * 88 else { return nil }
        return (seam, Double(matches) / Double(total))
    }
}

// Used only on the stream's serial output queue. Keep the result and one
// small registration sample, never a list of screen-sized video buffers.
final class ScrollStitcher {
    let width: Int
    let viewport: Int
    let maxHeight: Int
    private(set) var height = 0
    private var bottom: ScrollSample?
    private var pixels = Data()
    private var rowBytes: Int { width * 4 }

    static func supports(width: Int, height: Int) -> Bool {
        width >= 64 && height >= 120 && height <= 65_000 && width <= 64_000_000 / height
    }

    init(width: Int, height: Int, pixelLimit: Int = 64_000_000) throws {
        guard Self.supports(width: width, height: height), pixelLimit / width >= height else { throw ScrollError.size }
        self.width = width
        viewport = height
        maxHeight = min(65_000, pixelLimit / width)
    }

    func append(_ buffer: CVPixelBuffer) throws -> ScrollStatus {
        guard CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == viewport,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw ScrollError.pixels }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw ScrollError.pixels }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let sample = ScrollSample(base, width: width, height: viewport, stride: stride)
        guard let bottom else {
            height = viewport
            pixels.count = height * rowBytes
            write(base, stride: stride, rows: 0..<viewport, to: 0)
            self.bottom = sample
            return .ready
        }

        // Compare with the last accepted viewport, even after a bounce or
        // manual backtrack. Only new rows below the original selection count.
        switch bottom.match(sample) {
        case .stationary: return height == viewport ? .ready : .added
        case .uncertain: return .lost
        case .aligned(let offset, let seam):
            guard offset > 0 else { return .revisiting }
            guard height + offset <= maxHeight else { return .limit }
            pixels.count += offset * rowBytes
            height += offset
            write(base, stride: stride, rows: seam..<viewport, to: height - viewport + seam)
            self.bottom = sample
            return height == maxHeight ? .limit : .added
        }
    }

    private func write(_ base: UnsafeRawPointer, stride: Int, rows: Range<Int>, to destination: Int) {
        let bytes = rowBytes
        pixels.withUnsafeMutableBytes { buffer in
            var out = buffer.baseAddress!.advanced(by: destination * bytes)
            for row in rows {
                out.copyMemory(from: base.advanced(by: row * stride), byteCount: bytes)
                out += bytes
            }
        }
    }

    private func image(_ data: CFData, width: Int, height: Int) -> CGImage? {
        guard let source = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                       provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    func result() throws -> CGImage {
        guard height > 0 else { throw ScrollError.noFrame }
        guard let output = image(pixels as CFData, width: width, height: height) else { throw ScrollError.pixels }
        return output
    }

    func preview() -> CGImage? {
        guard height > 0 else { return nil }
        // Bound work for very long documents and keep the newest joins legible.
        let rows = min(height, width * 6)
        let scale = min(1, 288 / Double(width), 1120 / Double(rows))
        if scale == 1 {
            // Copy only the visible tail. Sharing the growing buffer with a
            // preview would force a full copy on the next append.
            return pixels.withUnsafeBytes { source in
                guard let base = source.bindMemory(to: UInt8.self).baseAddress,
                      let data = CFDataCreate(nil, base + (height - rows) * rowBytes, rows * rowBytes) else { return nil }
                return image(data, width: width, height: rows)
            }
        }
        let w = max(1, Int(Double(width) * scale)), h = max(1, Int(Double(rows) * scale))
        // In a cell at most two pixels wide and tall, the 4x4 grid would
        // repeat each sample four times. A 2x2 grid gives the same average.
        if width <= 2 * w && rows <= 2 * h {
            return sampledPreview(w: w, h: h, rows: rows, samplesPerAxis: 2)
        }
        return sampledPreview(w: w, h: h, rows: rows, samplesPerAxis: 4)
    }

    // Keep the two grid sizes constant inside the hot loops.
    @inline(__always)
    private func sampledPreview(w: Int, h: Int, rows: Int, samplesPerAxis n: Int) -> CGImage? {
        let start = height - rows
        let shift = n == 2 ? 2 : 4
        var xs = [Int](repeating: 0, count: w * n)
        for ox in 0..<w {
            let low = ox * width / w
            let high = max(low + 1, (ox + 1) * width / w)
            for s in 0..<n {
                xs[ox * n + s] = min(high - 1, width - 1, low + (high - low) * (2 * s + 1) / (2 * n))
            }
        }
        var ys = [Int](repeating: 0, count: h * n)
        for oy in 0..<h {
            let low = start + oy * rows / h
            let high = max(low + 1, start + (oy + 1) * rows / h)
            for s in 0..<n {
                let y = min(high - 1, height - 1, low + (high - low) * (2 * s + 1) / (2 * n))
                ys[oy * n + s] = y * width
            }
        }
        var data = Data(count: w * h * 4)
        let ok = pixels.withUnsafeBytes { source -> Bool in
            guard let base = source.baseAddress?.assumingMemoryBound(to: UInt32.self) else { return false }
            return data.withUnsafeMutableBytes { destination in
                guard let out = destination.baseAddress?.assumingMemoryBound(to: UInt32.self) else { return false }
                for oy in 0..<h {
                    let yBase = oy * n
                    for ox in 0..<w {
                        let xBase = ox * n
                        // Up to 16 samples need 12 bits per channel, so the
                        // red and blue sums fit in separate 16-bit halves.
                        var redBlue: UInt32 = 0, green: UInt32 = 0
                        for sy in 0..<n {
                            let row = base + ys[yBase + sy]
                            for sx in 0..<n {
                                let pixel = row[xs[xBase + sx]]
                                redBlue &+= pixel & 0x00ff_00ff
                                green &+= pixel & 0x0000_ff00
                            }
                        }
                        out[oy * w + ox] = 0xff00_0000
                            | ((redBlue >> shift) & 0x00ff_00ff) | ((green >> shift) & 0x0000_ff00)
                    }
                }
                return true
            }
        }
        guard ok else { return nil }
        return image(data as CFData, width: w, height: h)
    }
}
