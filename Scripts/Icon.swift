import AppKit
import SwiftUI

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let source = root.appendingPathComponent("Resources/Oreo.png")
guard let file = CGImageSourceCreateWithURL(source as CFURL, nil),
      let artwork = CGImageSourceCreateImageAtIndex(file, 0, nil),
      artwork.width == artwork.height, artwork.width >= 1024 else {
    fatalError("Expected a square Resources/Oreo.png at least 1024 px wide")
}

// Scale the full-bleed master directly for each size. Keep the outline aligned
// to whole pixels and give the smallest Finder icons a little more room.
func renderIcon(pixels: Int) -> Data {
    let side = CGFloat(pixels)
    let inset = floor(side * 100 / 1024)
    let bounds = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: inset, dy: inset)
    let mask = RoundedRectangle(cornerRadius: bounds.width * 0.225, style: .continuous).path(in: bounds)
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setShadow(offset: CGSize(width: 0, height: -side * 0.014), blur: side * 0.024,
                      color: NSColor.black.withAlphaComponent(0.27).cgColor)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.addPath(mask.cgPath)
    context.clip()
    context.interpolationQuality = .high
    context.draw(artwork, in: bounds)
    context.endTransparencyLayer()
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("OreoShot.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 1 ? "" : "@2x").png"
        try renderIcon(pixels: points * scale).write(to: folder.appendingPathComponent(name))
    }
}
