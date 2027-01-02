import AppKit
import ImageIO

extension Regression {
    @MainActor static func testFeatures(photo: Photo) async {
        testPinEdges(photo)
        await testTransforms(photo)
        testExport(photo)
        testFitWidth()
        await testCaptureCommands(photo)
    }

    @MainActor private static func testPinEdges(_ photo: Photo) {
        let screen = CGRect(x: -1800, y: -800, width: 1800, height: 1200)
        let box = CGRect(x: -1100, y: -300, width: 320, height: 160)
        for dx: CGFloat in [-1, 0, 1] {
            for dy: CGFloat in [-1, 0, 1] {
                let start = CGPoint(x: box.midX + 159*dx, y: box.midY + 79*dy)
                let drag = PinResize(frame: box, point: start)
                guard dx != 0 || dy != 0 else { precondition(drag == nil); continue }
                let next = drag!.resized(to: CGPoint(x: start.x + dx * 160, y: start.y + dy * 80), on: screen)
                precondition(next.width == 480 && next.height == 240)
                precondition(next.midX - dx*240 == box.midX - dx*160)
                precondition(next.midY - dy*120 == box.midY - dy*80)
                let max = drag!.resized(to: CGPoint(x: start.x + dx * 4000, y: start.y + dy * 4000), on: screen)
                precondition(screen.contains(max))
                let min = drag!.resized(to: CGPoint(x: start.x - dx * 4000, y: start.y - dy * 4000), on: screen)
                precondition(min.width == 48 && min.height == 24)
            }
        }
        let touching = CGRect(x: -800, y: screen.maxY-100, width: 200, height: 100)
        let edge = PinResize(frame: touching, point: CGPoint(x: touching.maxX, y: touching.midY))!
        let grown = edge.resized(to: CGPoint(x: touching.maxX+200, y: touching.midY), on: screen)
        precondition(grown.width == 400 && grown.maxY == screen.maxY && grown.minX == touching.minX)
        let frame = NSScreen.main!.visibleFrame
        let pin = PinWindow(shot: Shot("Edge", photo: photo, placement: CGRect(x: frame.midX - 100, y: frame.midY - 60,
                                                                              width: 200, height: 120)),
                            pixels: photo.pixels, offset: 0)
        pin.orderFrontRegardless()
        defer { pin.close() }
        let view = pin.contentView!
        let initial = pin.frame
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: pin.convertPoint(fromScreen: point), modifierFlags: [],
                               timestamp: 0, windowNumber: pin.windowNumber, context: nil, eventNumber: 1,
                               clickCount: 1, pressure: 1)!
        }
        precondition(!pin.isKeyWindow && pin.acceptsMouseMovedEvents)
        precondition(view.trackingAreas.contains { $0.options.contains([.activeAlways, .mouseMoved, .inVisibleRect]) })
        let center = CGPoint(x: initial.midX, y: initial.midY)
        let hint = view.subviews.compactMap { $0 as? NSImageView }.first!
        precondition(hint.isHidden)
        for dx: CGFloat in [-1, 0, 1] {
            for dy: CGFloat in [-1, 0, 1] where dx != 0 || dy != 0 {
                let p = CGPoint(x: center.x + dx*98, y: center.y + dy*58)
                let handle = PinResize(frame: initial, point: p)!
                view.mouseMoved(with: event(.mouseMoved, p))
                precondition(NSCursor.current === handle.cursor && NSCursor.current !== NSCursor.arrow)
                if dy == 0 { precondition(NSCursor.current === NSCursor.resizeLeftRight) }
                if dx == 0 { precondition(NSCursor.current === NSCursor.resizeUpDown) }
                if dx != 0 && dy != 0 {
                    precondition(NSCursor.current !== NSCursor.resizeUpDown && NSCursor.current !== NSCursor.resizeLeftRight)
                }
                precondition(!hint.isHidden && hint.image != nil && view.bounds.contains(hint.frame))
                precondition(hint.frame.size == CGSize(width: 14, height: 14))
                precondition(hint.hitTest(CGPoint(x: hint.frame.midX, y: hint.frame.midY)) == nil)
                precondition(view.subviews.allSatisfy { $0 === hint || $0.isHidden })
                view.mouseMoved(with: event(.mouseMoved, center))
                precondition(hint.isHidden && NSCursor.current === NSCursor.arrow && view.subviews.contains { !$0.isHidden })
            }
        }
        let corner = CGPoint(x: initial.maxX-2, y: initial.minY+2)
        view.mouseEntered(with: event(.mouseMoved, corner))
        precondition(!hint.isHidden && hint.frame.maxX == view.bounds.maxX - 5 && hint.frame.minY == 5)
        view.mouseExited(with: event(.mouseMoved, corner))
        precondition(hint.isHidden && NSCursor.current === NSCursor.arrow)
        view.mouseMoved(with: event(.mouseMoved, corner))
        let diagonal = NSCursor.current
        view.mouseDown(with: event(.leftMouseDown, corner))
        precondition(hint.isHidden)
        view.mouseMoved(with: event(.mouseMoved, center))
        precondition(hint.isHidden && NSCursor.current === diagonal)
        view.mouseUp(with: event(.leftMouseUp, center))
        precondition(NSCursor.current === NSCursor.arrow && !pin.isKeyWindow)
        print("PASS compact resize hints on all eight handles, unobstructed dragging and hover reset")
        view.mouseDown(with: event(.leftMouseDown, CGPoint(x: initial.minX+1, y: initial.midY)))
        for delta: CGFloat in [20, 50, 80] {
            view.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: initial.minX+1-delta, y: initial.midY)))
        }
        view.mouseUp(with: event(.leftMouseUp, CGPoint(x: initial.minX-79, y: initial.midY)))
        precondition(pin.frame.maxX == initial.maxX && pin.frame.width == 280 && pin.frame.height == 168)
        var closed = 0
        pin.onAction = { if case .close = $0 { closed += 1 } }
        let handlePoint = CGPoint(x: pin.frame.maxX - 2, y: pin.frame.midY)
        let doubleClick = NSEvent.mouseEvent(with: .leftMouseDown, location: pin.convertPoint(fromScreen: handlePoint),
                                            modifierFlags: [], timestamp: 0, windowNumber: pin.windowNumber, context: nil,
                                            eventNumber: 1, clickCount: 2, pressure: 1)!
        view.mouseDown(with: doubleClick)
        precondition(closed == 1)
        print("PASS eight pin handles, anchored aspect ratio, limits, negative display coordinates and repeated drags")
        print("PASS double-clicking a resize handle dismisses the pin")
    }

    @MainActor private static func testTransforms(_ photo: Photo) async {
        let shot = Shot("turn", photo: photo, placement: CGRect(x: 30, y: 50, width: 200, height: 120))
        let box = CGRect(x: 20, y: 10, width: 80, height: 20)
        var mask = Mark(tool: .mosaic, color: .red, width: 4, points: [box.origin, CGPoint(x: 100, y: 30)])
        mask.mosaicStyle = .solid
        shot.put(mask)
        let label = Mark(tool: .text, color: .black, width: 4, points: [CGPoint(x: 140, y: 60)], text: "ABC")
        shot.put(label)
        for transform in ImageTransform.allCases {
            let change = transform.matrix.fitting(photo.size)
            precondition(shot.transform(transform))
            precondition(shot.marks[0].bounds == box.applying(change))
            precondition(shot.marks[1].bounds == label.bounds.applying(change))
            let rendered = NSBitmapImageRep(cgImage: shot.photo.render(shot.marks)!)
            let center = CGPoint(x: 40, y: 15).applying(change)
            let color = rendered.colorAt(x: Int(center.x), y: Int(center.y))!.usingColorSpace(.sRGB)!
            precondition(color.redComponent > 0.9 && color.blueComponent < 0.1)
            let blue = CGPoint(x: 200, y: 12).applying(change)
            let pixel = rendered.colorAt(x: Int(blue.x), y: Int(blue.y))!.usingColorSpace(.sRGB)!
            precondition(pixel.redComponent < 0.1 && pixel.blueComponent > 0.9)
            shot.undo()
            precondition(shot.photo === photo && shot.marks[0].bounds == box)
        }
        precondition(shot.transform(.right))
        precondition(shot.placement == CGRect(x: 70, y: 10, width: 120, height: 200))
        precondition(shot.crop(to: CGRect(x: 140, y: 10, width: 100, height: 130), in: shot.photo))
        precondition(shot.cropRect == CGRect(x: 10, y: 0, width: 130, height: 100))
        precondition(shot.transform(.vertical))
        let entry = RecentImage(shot)
        let restored = await entry.load()!
        precondition(restored.photo.size == CGSize(width: 100, height: 130) && restored.marks.first?.id == mask.id)
        restored.undo()
        precondition(restored.photo.size == CGSize(width: 100, height: 130))
        restored.undo()
        precondition(restored.photo.size == CGSize(width: 240, height: 400))
        restored.undo()
        precondition(restored.photo.size == photo.size)
        restored.redo()
        restored.redo()
        restored.redo()
        precondition(restored.marks[0].bounds == shot.marks[0].bounds && restored.photo.size == shot.photo.size)
        print("PASS turns, flips, editable text and solid masks, crop coordinates, pin placement, history undo and redo")
    }

    @MainActor private static func testExport(_ photo: Photo) {
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(
            year: 2026, month: 12, day: 31, hour: 15, minute: 4, second: 5))!
        let stem = "OreoShot_2026-12-31_15.04.05"
        precondition(Studio.exportFilename(suffix: "png", at: date) == stem + ".png")
        for format in RecordingFormat.allCases {
            precondition(Studio.exportFilename(suffix: format.rawValue, at: date) == stem + "." + format.rawValue)
        }
        print("PASS GIF and MP4 recording names match the whitespace-free image timestamp")
        let exporter = ExportPanel(image: photo.pixels)
        let compression = ExportPanel(image: photo.pixels, compress: true)
        precondition(compression.format.itemTitles == ["JPEG", "HEIC"])
        precondition(compression.options.format == .jpeg && compression.quality.isEnabled)
        precondition(compression.options.quality == 85 && compression.options.percent == 100)
        let compressedName = compression.panel.nameFieldStringValue
        precondition(!compressedName.contains(where: \.isWhitespace))
        precondition(compressedName.hasSuffix("_压缩." + ImageFormat.jpeg.suffix))
        compression.format.selectItem(at: 1)
        compression.quality.integerValue = 60
        compression.scale.integerValue = 75
        compression.update()
        precondition(compression.options.format == .heic && compression.panel.allowedContentTypes == [.heic])
        precondition(compression.panel.nameFieldStringValue == (compressedName as NSString).deletingPathExtension + ".heic")
        precondition(compression.options.quality == 60 && compression.options.percent == 75)
        precondition(exporter.options.format == .png && !exporter.quality.isEnabled)
        print("PASS compression opens with quality enabled, switches to HEIC and keeps normal PNG export independent")
        let transparent = CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        transparent.clear(CGRect(x: 0, y: 0, width: 200, height: 120))
        for (index, format) in ImageFormat.allCases.enumerated() {
            exporter.format.selectItem(at: index)
            exporter.scale.integerValue = 50
            exporter.quality.integerValue = 67
            exporter.update()
            precondition(exporter.panel.allowedContentTypes == [format.type])
            let name = exporter.panel.nameFieldStringValue
            precondition(name.hasPrefix("OreoShot_") && !name.contains(where: \.isWhitespace))
            precondition(name.hasSuffix("." + format.suffix))
            precondition(exporter.quality.isEnabled == format.lossy)
            let encoded = exporter.options.encode(photo.pixels)!
            let source = CGImageSourceCreateWithData(encoded as CFData, nil)!
            precondition(CGImageSourceGetType(source) as String? == format.type.identifier)
            let result = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            precondition(result.width == 200 && result.height == 120)
            let color = NSBitmapImageRep(cgImage: result).colorAt(x: 20, y: 5)!.usingColorSpace(.sRGB)!
            precondition(color.blueComponent > 0.8 && color.redComponent < 0.2)
            let empty = exporter.options.encode(transparent.makeImage()!)!
            let fill = NSBitmapImageRep(data: empty)!.colorAt(x: 20, y: 10)!.usingColorSpace(.sRGB)!
            if format.lossy {
                precondition(fill.alphaComponent == 1 && fill.redComponent > 0.95 && fill.blueComponent > 0.95)
            } else { precondition(fill.alphaComponent == 0) }
        }
        exporter.panel.nameFieldStringValue = "My photo.tiff"
        exporter.format.selectItem(at: 0)
        exporter.update()
        precondition(exporter.panel.nameFieldStringValue == "My photo.png")
        print("PASS whitespace-free default image names and preserved custom names across format changes")
        let sample = Studio.load(URL(fileURLWithPath: "Resources/Fuji.png"))!.pixels
        let small = ImageExport(format: .jpeg, quality: 20).encode(sample)!
        let large = ImageExport(format: .jpeg, quality: 95).encode(sample)!
        precondition(small.count < large.count)
        print("PASS export accessory, PNG, JPEG, HEIC, TIFF, scaled dimensions, orientation and JPEG compression")
    }

    @MainActor private static func testFitWidth() {
        let bitmap = CGContext(data: nil, width: 288, height: 5400, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let editor = Editor()
        let canvas = DrawingView(shot: Shot("Tall image", photo: Photo(bitmap.makeImage()!)), editor: editor)
        editor.canvas = canvas
        canvas.frame = CGRect(x: 0, y: 0, width: 420, height: 360)
        editor.fitWidth()
        precondition(editor.zoom > 12 && abs(canvas.picture.minY - 16) < 0.01 && abs(canvas.picture.width - 288) < 0.01)
        editor.setZoom(1)
        precondition(canvas.pan == .zero)
        print("PASS fit tall images to width from the top and reset pan")
    }

    @MainActor private static func testCaptureCommands(_ photo: Photo) async {
        let session = CaptureSession()
        let offscreen = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 1024
        let display = CaptureDisplay(id: 9, frame: CGRect(x: offscreen, y: 0, width: 400, height: 240), scale: 1)
        for key in ["\r", "e"] {
            var outcome: CaptureOutcome?
            session.show([display], readScreens: { _ in [display.id: photo.pixels] }) { outcome = $0 }
            let panel = await visiblePanel(on: display)
            _ = session.activate(panel.selector)
            panel.selector.selectAllArea()
            func press(_ key: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> Bool {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                                             windowNumber: panel.windowNumber, context: nil, characters: key,
                                             charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
                return session.handleKey(event)
            }
            precondition(!press("l", code: 37) && outcome == nil && panel.isVisible)
            for flags: NSEvent.ModifierFlags in [.option, .control] {
                precondition(!press("p", code: 35, flags: flags) && outcome == nil && panel.isVisible, "Modified P should not pin")
                precondition(!press("s", code: 1, flags: flags) && outcome == nil && panel.isVisible, "Modified S should not save")
                precondition(!press("e", code: 14, flags: flags) && outcome == nil && panel.isVisible, "Modified E should not edit")
                precondition(!press("r", code: 15, flags: flags) && outcome == nil && panel.isVisible, "Modified R should not select tool")
            }
            precondition(press(key, code: key == "\r" ? 36 : 14))
            guard case .completed(let shot, let destination) = outcome else { fatalError("Screenshot shortcut") }
            precondition(destination == (key == "\r" ? .copy : .edit))
            precondition(shot.photo.pixels === photo.pixels && !panel.isVisible)
        }
        print("PASS L leaves selection intact, Return copies and E opens the editor")
    }
}
