import AppKit
import AVFoundation
import ServiceManagement

@main
struct Regression {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        let canvas = CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.setFillColor(NSColor.white.cgColor)
        canvas.fill(CGRect(x: 0, y: 0, width: 400, height: 240))
        canvas.setFillColor(NSColor.blue.cgColor)
        canvas.fill(CGRect(x: 0, y: 200, width: 400, height: 40))
        let photo = Photo(canvas.makeImage()!)
        let display = CaptureDisplay(id: 7, frame: CGRect(x: -200, y: 90, width: 200, height: 120), scale: 2)
        let rectInPoints = CGRect(x: 10, y: 5, width: 30, height: 10)
        let cut = display.region(rectInPoints)!
        precondition(cut.placement == CGRect(x: -190, y: 195, width: 30, height: 10))
        let config = cut.configuration(cursor: false)
        precondition(config.sourceRect == rectInPoints && config.width == 60 && config.height == 20)
        precondition(!config.showsCursor && cut.display.id == 7)
        precondition(display.region(.zero) == nil)
        precondition(display.region(CGRect(x: -5, y: 0, width: 10, height: 10))?.width == 10)
        precondition(display.region(CGRect(x: 201, y: 5, width: 30, height: 10)) == nil)
        let full = display.region(display.bounds)!
        precondition(full.configuration(cursor: true).showsCursor && full.placement == display.frame)
        precondition(full.width == 400 && full.height == 240)
        let standard = CaptureDisplay(id: 8, frame: CGRect(x: 0, y: -900, width: 1600, height: 900), scale: 1)
        precondition(standard.region(rectInPoints)?.width == 30)
        precondition(standard.region(rectInPoints)?.placement == CGRect(x: 10, y: -15, width: 30, height: 10))
        print("PASS exact ScreenCaptureKit source rectangles, 1x/2x output and multi-display coordinates")

        // Every edge can independently land on a half point. Reconstruct the
        // original pixels from the padded request without scaling or shifting.
        for bits in 0..<16 {
            func half(_ mask: Int) -> CGFloat { bits & mask == 0 ? 0 : 0.5 }
            let rect = CGRect(between: CGPoint(x: 10 + half(1), y: 5 + half(2)),
                              and: CGPoint(x: 200 - half(4), y: 120 - half(8)))
            let region = display.region(rect)!
            let request = region.screenshotRequest
            let config = request.region.configuration(cursor: false)
            precondition(config.sourceRect == rect.integral && config.width == 380 && config.height == 230)
            precondition((request.crop == nil) == (bits == 0))
            let crop = request.crop ?? CGRect(x: 0, y: 0, width: config.width, height: config.height)
            precondition(crop == crop.integral && crop.width == CGFloat(region.width) && crop.height == CGFloat(region.height))
            precondition(crop.offsetBy(dx: 20, dy: 10) == rect.applying(CGAffineTransform(scaleX: 2, y: 2)))
        }
        precondition(standard.region(rectInPoints)!.screenshotRequest.crop == nil)
        print("PASS all 16 Retina edge alignments preserve screenshot pixels and placement")

        let shot = Shot("test", photo: photo)
        let rect = Mark(tool: .rectangle, color: NSColor(rgb: 0xFF4C50), width: 6, points: [CGPoint(x: 130, y: 110), CGPoint(x: 30, y: 65)])
        shot.put(rect)
        let moved = rect.moving(by: CGSize(width: -100, height: 10), in: photo.extent)
        precondition(moved.bounds.minX == 0 && moved.bounds.minY == 75)
        shot.put(moved)
        precondition(shot.marks.count == 1)
        shot.undo()
        precondition(shot.canRedo && shot.marks[0].bounds.minX == 30)
        shot.redo()
        precondition(shot.marks[0].bounds.minX == 0)
        shot.undo()
        let duplicate = shot.duplicate()
        shot.selected = rect.id
        shot.deleteSelection()
        precondition(shot.marks.isEmpty && !shot.canRedo && duplicate.marks.count == 1)
        print("PASS move, undo, redo, deletion, independent pin snapshot")

        let output = photo.render(duplicate.marks)!
        let rep = NSBitmapImageRep(cgImage: output)
        let top = rep.colorAt(x: 40, y: 20)!.usingColorSpace(.sRGB)!
        let bottom = rep.colorAt(x: 40, y: 220)!.usingColorSpace(.sRGB)!
        precondition(top.blueComponent > 0.9 && top.redComponent < 0.1)
        var sample = [Int](repeating: 0, count: rep.samplesPerPixel)
        rep.getPixel(&sample, atX: 50, y: 65)
        precondition(sample == [255, 76, 80, 255])
        precondition(bottom.redComponent > 0.9)
        precondition(output.width == 400 && output.height == 240)
        let png = rep.representation(using: .png, properties: [:])!
        let file = URL(fileURLWithPath: ".build/roundtrip.png")
        try png.write(to: file)
        precondition(Studio.load(file)?.size == photo.size)
        print("PASS top-left orientation and pixel-accurate PNG round trip")

        for tool in Tool.allCases where tool != .select {
            let mark = Mark(tool: tool, color: .orange, width: 5, points: [CGPoint(x: 55, y: 15), CGPoint(x: 160, y: 80)], text: "1")
            let image = photo.render([mark])!
            precondition(image.width == 400)
            let pixels = NSBitmapImageRep(cgImage: image)
            var modified = false
            for y in stride(from: 5, through: 110, by: 2) {
                for x in stride(from: 20, through: 170, by: 2) {
                    let c = pixels.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                    if abs(c.redComponent - (y < 40 ? 0 : 1)) > 0.1 || c.blueComponent < 0.9 {
                        modified = true
                        break
                    }
                }
                if modified { break }
            }
            precondition(modified, "No pixels changed for \(tool)")
        }
        print("PASS all eight drawing tools")
        testStartup(photo: photo)
        try await testHistory(photo: photo)
        let studio = Studio()
        studio.example()
        let example = studio.current!
        testCrop(photo: photo)
        await testInlineCrop(photo: example.photo)
        try await testClipboard(photo: photo)
        await testColorPicker()
        await testColorLoupe()
        await testSelection(photo: example.photo)
        testTextEntry(photo: example.photo)
        testShortcuts()
        try testLaunchAtLogin()
        testSettings()
        await testWindows(photo: example.photo)
        try await testPinDismissal(photo: photo)
        try await testClips()
        let preview = example.photo.render(example.marks)!
        try NSBitmapImageRep(cgImage: preview).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: ".build/annotated.png"))
        for i in 0..<14 { studio.remember(Shot("test \(i)", photo: photo)) }
        precondition(studio.recent.count == 10 && studio.recent[0].title == "test 13")
        studio.clearHistory()
        precondition(studio.recent.isEmpty)
        print("PASS sample artwork, history limit and clear")

        let pin = PinWindow(shot: example, pixels: preview, offset: 0)
        let width = pin.frame.width
        pin.resize(0.5)
        precondition(abs(pin.frame.width - width/2) <= 1)
        precondition(pin.level == .floating && pin.collectionBehavior.contains(.canJoinAllSpaces))
        precondition(pin.shot.marks.count == 3 && pin.shot !== example)
        pin.close()
        print("PASS floating pin size, window level, spaces and editable layers")
    }

    @MainActor
    static func testStartup(photo: Photo) {
        let studio = Studio()
        var presentations = 0
        studio.start { presentations += 1 }
        precondition(presentations == 0 && studio.window == nil && studio.current == nil && studio.editor.canvas == nil)
        precondition(studio.settingsPanel == nil)
        studio.show()
        precondition(presentations == 1 && studio.current?.title == "标注示例")
        let shot = Shot("已打开图片", photo: photo)
        studio.deliver(shot, to: .edit)
        precondition(presentations == 2 && studio.current === shot)
        studio.show()
        precondition(presentations == 3 && studio.current === shot)
        print("PASS quiet startup, on-demand example and reopening the current image")

        studio.example()
        let exampleID = studio.current!.id
        weak var original: Photo?
        original = studio.current?.original
        studio.current?.commit([])
        studio.parkEditor()
        precondition(original == nil && studio.current == nil)
        studio.show()
        precondition(studio.current?.id == exampleID && studio.current?.marks.isEmpty == true)
        studio.current?.undo()
        precondition(studio.current?.marks.count == 3 && studio.recent.count == 1)
        print("PASS closing the example releases its bitmap and preserves edits and undo on reopen")
    }

    @MainActor
    static func testHistory(photo: Photo) async throws {
        let studio = Studio()
        let placement = CGRect(x: 120, y: 500, width: 200, height: 120)
        let crop = CGRect(x: 20, y: 10, width: 200, height: 110)
        let mark = Mark(tool: .text, color: .black, width: 5, points: [CGPoint(x: 65, y: 45)], text: "记录")
        weak var original: Photo?
        weak var cropped: Photo?
        weak var edited: Shot?
        do {
            let shot = Shot("history", photo: Photo(photo.pixels), placement: placement)
            original = shot.original
            edited = shot
            studio.deliver(shot, to: .edit)
            shot.put(mark)
            precondition(shot.crop(to: crop, in: shot.photo))
            cropped = shot.photo
            precondition(shot.crop(to: CGRect(x: 10, y: 10, width: 90, height: 65), in: shot.photo))
            shot.undo()
            studio.parkEditor()
        }
        let entry = studio.recent[0]
        precondition(entry.dimensions == "200 × 110 px")
        precondition(entry.thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)!.width <= 160)
        let descriptor = await entry.storage!.value!.fileDescriptor
        var info = stat()
        precondition(fstat(descriptor, &info) == 0 && info.st_nlink == 0 && info.st_size > 0)
        precondition(fcntl(descriptor, F_GETFD) & FD_CLOEXEC != 0)
        for _ in 0..<100 where studio.current != nil { await Task.yield() }
        precondition(studio.current == nil && original == nil && cropped == nil && edited == nil)
        studio.show()
        await studio.loading?.value
        do {
            let shot = studio.current!
            precondition(shot.id == entry.id && shot.cropRect == crop && shot.marks.first?.id == mark.id)
            precondition(shot.placement == CGRect(x: 130, y: 560, width: 100, height: 55))
            let pixels = NSBitmapImageRep(cgImage: shot.photo.pixels)
            precondition(pixels.colorAt(x: 5, y: 29)!.usingColorSpace(.sRGB)!.redComponent < 0.1)
            precondition(pixels.colorAt(x: 5, y: 30)!.usingColorSpace(.sRGB)!.redComponent > 0.9)
            shot.redo()
            precondition(shot.cropRect == CGRect(x: 30, y: 20, width: 90, height: 65))
            precondition(shot.photo.size == CGSize(width: 90, height: 65))
            shot.undo()
            shot.undo()
            precondition(shot.photo.size == photo.size && shot.marks.first?.start == mark.start)
            shot.undo()
            precondition(shot.marks.isEmpty)
        }
        studio.example()
        precondition(entry.dimensions == photo.dimensions)
        studio.switchTo(entry)
        await studio.loading?.value
        precondition(studio.current?.marks.isEmpty == true && studio.current?.canRedo == true)
        studio.clearHistory()
        precondition(studio.current?.title == "标注示例" && entry.storage == nil)
        for _ in 0..<100 where fcntl(descriptor, F_GETFD) != -1 { await Task.yield() }
        precondition(fcntl(descriptor, F_GETFD) == -1 && errno == EBADF)
        print("PASS anonymous disk history, bitmap release, thumbnails, exact pixels, nested crops and editable undo/redo")

        let second = Shot("second", photo: photo)
        studio.remember(second)
        let evicted = studio.recent[0]
        for i in 0..<10 { studio.remember(Shot("item \(i)", photo: photo)) }
        precondition(evicted.storage == nil && studio.recent.count == 10)
        studio.switchTo(studio.recent[1])
        let firstLoad = studio.loading
        studio.switchTo(studio.recent[2])
        await studio.loading?.value
        await firstLoad?.value
        precondition(studio.current?.id == studio.recent[2].id)
        studio.switchTo(studio.recent[0])
        let pending = studio.loading
        studio.clearHistory()
        await pending?.value
        precondition(studio.recent.isEmpty && studio.current?.title == "标注示例")

        studio.deliver(second, to: .edit)
        studio.parkEditor()
        studio.show()
        _ = await studio.recent[0].storage?.value
        try await Task.sleep(for: .milliseconds(10))
        precondition(studio.current === second)
        print("PASS history eviction, switching during reads, clear during load and immediate editor reopen")

        let broken = studio.recent[0]
        let file = await broken.storage!.value!
        try file.truncate(atOffset: 0)
        studio.example()
        let previous = studio.current
        studio.switchTo(broken)
        await studio.loading?.value
        precondition(studio.current === previous && studio.recent.isEmpty && broken.storage == nil)
        print("PASS unreadable history removes only the failed entry and preserves the open image")
    }

    @MainActor
    static func testCrop(photo: Photo) {
        let placement = CGRect(x: 120, y: 500, width: 200, height: 120)
        let line = Mark(tool: .rectangle, color: NSColor(rgb: 0xFF0000), width: 4, points: [CGPoint(x: 24, y: 65), CGPoint(x: 150, y: 110)])
        let outside = Mark(tool: .text, color: .white, width: 3, points: [CGPoint(x: 310, y: 65)], text: "外")
        let shot = Shot("crop", photo: photo, marks: [line, outside], placement: placement)
        let editor = Editor()
        let view = DrawingView(shot: shot, editor: editor)
        editor.canvas = view
        view.frame = CGRect(x: 0, y: 0, width: 520, height: 320)
        editor.setZoom(0.75)
        func drag(_ a: CGPoint, _ b: CGPoint) {
            func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
                let q = CGPoint(x: view.picture.minX + p.x * view.scale, y: view.picture.minY + p.y * view.scale)
                return NSEvent.mouseEvent(with: type, location: view.convert(q, to: nil), modifierFlags: [],
                    timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            view.mouseDown(with: event(.leftMouseDown, a))
            view.mouseDragged(with: event(.leftMouseDragged, b))
            view.mouseUp(with: event(.leftMouseUp, b))
        }
        let rect = CGRect(x: 40, y: 20, width: 240, height: 160)
        editor.beginCrop()
        drag(CGPoint(x: 280, y: 180), rect.origin)
        precondition(editor.crop?.rect == rect)
        drag(CGPoint(x: 120, y: 70), CGPoint(x: 900, y: 900))
        precondition(editor.crop?.rect == CGRect(x: 160, y: 80, width: 240, height: 160))
        drag(CGPoint(x: 160, y: 110), CGPoint(x: 90, y: 90))
        precondition(editor.crop?.rect == CGRect(x: 90, y: 80, width: 310, height: 160))
        editor.cancelCrop()
        precondition(shot.photo === photo && shot.marks.count == 2 && !shot.canUndo)
        editor.beginCrop()
        drag(CGPoint(x: 0, y: 0), rect.origin)
        drag(CGPoint(x: 400, y: 240), CGPoint(x: 280, y: 180))
        precondition(editor.crop?.rect == rect && editor.applyCrop())
        precondition(editor.crop == nil && view.extent.size == rect.size && editor.zoom == 1)
        precondition(shot.placement == CGRect(x: 140, y: 530, width: 120, height: 80))
        precondition(shot.marks.count == 1 && shot.marks[0].id == line.id && shot.marks[0].start == CGPoint(x: -16, y: 45))
        let image = shot.photo.render(shot.marks)!
        precondition(image.width == 240 && image.height == 160)
        let bitmap = NSBitmapImageRep(cgImage: image)
        precondition(bitmap.colorAt(x: 100, y: 10)!.usingColorSpace(.sRGB)!.redComponent < 0.1)
        precondition(bitmap.colorAt(x: 100, y: 30)!.usingColorSpace(.sRGB)!.redComponent > 0.9)
        var stroke = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        bitmap.getPixel(&stroke, atX: 20, y: 45)
        precondition(stroke == [255, 0, 0, 255], "Unexpected stroke \(stroke)")
        let pinned = shot.duplicate()
        editor.beginCrop()
        drag(CGPoint(x: 20, y: 25), CGPoint(x: 180, y: 125))
        precondition(editor.applyCrop() && shot.cropRect == CGRect(x: 60, y: 45, width: 160, height: 100))
        precondition(shot.placement == CGRect(x: 150, y: 547.5, width: 80, height: 50))
        precondition(pinned.photo.size == rect.size && pinned.placement?.width == 120 && pinned.marks[0].id == line.id)
        shot.undo()
        precondition(view.extent.size == rect.size && shot.marks[0].start == CGPoint(x: -16, y: 45))
        shot.undo()
        precondition(shot.photo === photo && shot.placement == placement && shot.marks.count == 2)
        shot.redo()
        shot.redo()
        precondition(view.photo === shot.photo && shot.photo.size == CGSize(width: 160, height: 100))
        shot.undo()
        shot.put(outside)
        precondition(!shot.canRedo && shot.photo.size == rect.size)
        precondition(!shot.crop(to: .zero, in: shot.photo) && !shot.crop(to: shot.photo.extent, in: shot.photo))
        print("PASS crop at zoom, move, resize, clipping, exact rendered pixels, layers, pin placement and undo history")
    }

    @MainActor
    static func frozenLayer(in view: SelectorView) -> CALayer {
        view.updateLayer()
        let pixels = (view.markup.croppedPhoto ?? view.background)!.pixels
        let layers = view.layer!.sublayers!.filter { ($0.contents as AnyObject?) === pixels }
        precondition(layers.count == 1 && layers[0].frame == view.visibleSelection)
        return layers[0]
    }

    @MainActor
    static func testInlineCrop(photo: Photo) async {
        let session = CaptureSession()
        let frame = CGRect(x: -5000, y: 150, width: 836, height: 470)
        let display = CaptureDisplay(id: 7, frame: frame, scale: 2)
        var reads = 0
        var result: CaptureOutcome?
        func start() -> SelectorView {
            result = nil
            session.show([display], readImage: { region in
                reads += 1
                return Photo(photo.pixels.cropping(to: CGRect(x: 0, y: 0, width: region.width, height: region.height))!)
            }) { result = $0 }
            let panel = NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible }!
            let view = panel.contentView as! SelectorView
            session.activate(view)
            view.selectAllArea()
            return view
        }
        func drag(_ canvas: DrawingView) {
            func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: canvas.convert(CGPoint(x: x, y: y), to: nil),
                    modifierFlags: [], timestamp: 1, windowNumber: canvas.window!.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            canvas.mouseDown(with: event(.leftMouseDown, 42.5, 21))
            canvas.mouseDragged(with: event(.leftMouseDragged, 412, 268.5))
            canvas.mouseUp(with: event(.leftMouseUp, 412, 268.5))
        }
        let view = start()
        func key(_ string: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                windowNumber: view.window!.windowNumber, context: nil, characters: string,
                charactersIgnoringModifiers: string, isARepeat: false, keyCode: code)!
            precondition(session.handleKey(event))
        }
        key("k", 40, .command)
        precondition(view.editor.crop != nil && view.isAnnotating)
        key("\u{1b}", 53)
        precondition(!view.isAnnotating && view.editor.crop == nil && result == nil)
        view.perform(.tool(.arrow))
        let canvas = view.editor.canvas!
        for _ in 0..<200 where view.background == nil { await Task.yield() }
        let frozen = frozenLayer(in: view)
        let arrow = Mark(tool: .arrow, color: .green, width: 4, points: [CGPoint(x: 115, y: 92), CGPoint(x: 300, y: 240)])
        view.markup.put(arrow)
        key("k", 40, .command)
        drag(canvas)
        let expected = CGRect(x: 42.5, y: 21, width: 369.5, height: 247.5)
        key("\r", 36)
        precondition(result == nil && view.visibleSelection == expected && canvas.frame == expected)
        precondition(canvas.photo?.size == CGSize(width: 739, height: 495) && canvas.scale == 0.5)
        precondition(frozenLayer(in: view) === frozen)
        precondition(view.markup.marks[0].start == CGPoint(x: 30, y: 50))
        key("z", 6, .command)
        precondition(canvas.frame == display.bounds && view.markup.marks[0].start == arrow.start)
        precondition(frozenLayer(in: view) === frozen)
        key("z", 6, [.shift, .command])
        precondition(canvas.frame == expected)
        precondition(frozenLayer(in: view) === frozen)
        session.finish(.pin)
        guard case .completed(let shot, .pin) = result else { fatalError("Expected cropped pin") }
        precondition(shot.placement == display.region(expected)?.placement && shot.photo.size == CGSize(width: 739, height: 495))
        precondition(shot.marks[0].id == arrow.id && reads == 1)
        shot.undo()
        precondition(shot.photo.size == CGSize(width: 1672, height: 940) && shot.marks[0].start == arrow.start)
        let quick = start()
        quick.perform(.crop)
        drag(quick.editor.canvas!)
        session.finish(.save)
        for _ in 0..<200 where result == nil { await Task.yield() }
        guard case .completed(let saved, .save) = result else { fatalError("Expected delayed crop") }
        precondition(saved.photo.size == CGSize(width: 739, height: 495) && reads == 2)
        print("PASS inline Retina crop, cancel, keyboard confirmation, unchanged frozen source and early export")
    }

    @MainActor
    static func testClipboard(photo: Photo) async throws {
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        let studio = Studio(imagePasteboard: board)
        func read(_ type: NSPasteboard.PasteboardType) -> NSBitmapImageRep {
            guard let data = board.data(forType: type), let rep = NSBitmapImageRep(data: data)
            else { fatalError("Missing clipboard image: \(type)") }
            return rep
        }

        // Readers can ask for either format as soon as the command returns.
        let mark = Mark(tool: .rectangle, color: NSColor(rgb: 0xFF4C50), width: 6,
                        points: [CGPoint(x: 40, y: 80), CGPoint(x: 180, y: 140)])
        studio.deliver(Shot("marked", photo: photo, marks: [mark]), to: .copy)
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            let rep = read(type)
            precondition(rep.pixelsWide == 400 && rep.pixelsHigh == 240)
            precondition(rep.colorAt(x: 10, y: 10)!.usingColorSpace(.sRGB)!.redComponent < 0.1)
            var pixel = [Int](repeating: 0, count: rep.samplesPerPixel)
            rep.getPixel(&pixel, atX: 90, y: 80)
            precondition(Array(pixel.prefix(3)) == [255, 76, 80], "Incorrect pixel \(pixel) in \(type)")
        }
        precondition(NSImage(pasteboard: board) != nil)
        print("PASS immediate PNG and TIFF reads preserve clipboard pixels, orientation and markup")

        studio.deliver(Shot("unmarked", photo: photo), to: .copy)
        let entry = studio.recent[0]
        let copied = board.data(forType: .png)!
        let file = await entry.storage!.value!
        try file.seek(toOffset: 0)
        let cached = try file.readToEnd()
        precondition(cached == copied)
        for _ in 0..<100 where studio.current != nil { await Task.yield() }
        precondition(studio.current == nil)
        studio.clearHistory()
        precondition(board.data(forType: .png) == copied)
        print("PASS direct copy and temporary history share identical PNG output, independent clipboard after clear")

        let crop = photo.pixels.cropping(to: CGRect(x: 10, y: 12, width: 125, height: 80))!
        studio.copy(photo.pixels)
        studio.copy(crop)
        studio.finishClipboardWrite()
        try? await Task.sleep(for: .milliseconds(100))
        precondition(read(.png).pixelsWide == 125 && read(.tiff).pixelsHigh == 80)
        studio.copy(photo.pixels)
        board.clearContents()
        board.setString("other copy", forType: .string)
        let count = board.changeCount
        studio.finishClipboardWrite()
        try? await Task.sleep(for: .milliseconds(100))
        precondition(board.changeCount == count && board.string(forType: .string) == "other copy")
        precondition(board.data(forType: .png) == nil)
        print("PASS quick quit, consecutive copies and preserving another application's later clipboard change")

        // Leave both promises unread until the encoder has given up its pixels.
        weak var pending: PNGEncoding?
        let provider = autoreleasepool { () -> ClipboardImage in
            let encoding = PNGEncoding(photo.render([mark])!)
            pending = encoding
            return ClipboardImage(encoding)
        }
        precondition(provider.write(to: board))
        for _ in 0..<200 where pending != nil { try await Task.sleep(for: .milliseconds(10)) }
        precondition(pending == nil)
        for type in [NSPasteboard.PasteboardType.tiff, .png] {
            let rep = read(type)
            precondition(rep.pixelsWide == 400 && rep.pixelsHigh == 240)
            var pixel = [Int](repeating: 0, count: rep.samplesPerPixel)
            rep.getPixel(&pixel, atX: 90, y: 80)
            precondition(Array(pixel.prefix(3)) == [255, 76, 80])
        }
        precondition(NSImage(pasteboard: board) != nil)
        print("PASS clipboard releases its original before delayed TIFF and PNG reads, retaining annotations")
    }

    @MainActor
    static func testColorPicker() async {
        precondition(PickedColor(.black)?.hex == "#000000")
        precondition(PickedColor(.white)?.hex == "#FFFFFF")
        let sample = NSColor(srgbRed: 0, green: 0.5, blue: 0.75, alpha: 1)
        let value = PickedColor(sample)!
        precondition(value.hex == "#0080BF" && PickedColor(value.color) == value)
        precondition(PickedColor(NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1))?.hex == "#FF0000")
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("original", forType: .string)
        let original = board.changeCount
        var next: NSColor?
        var calls = 0
        let picker = ScreenColorPicker(pasteboard: board) {
            calls += 1
            return next
        }
        let studio = Studio(colorPicker: picker)
        let ink = studio.editor.ink
        studio.pickColor()
        studio.pickColor()
        precondition(studio.busy)
        for _ in 0..<100 where studio.busy { await Task.yield() }
        precondition(!studio.busy && calls == 1 && board.changeCount == original && studio.editor.ink == ink)
        next = sample
        studio.pickColor()
        for _ in 0..<100 where studio.busy { await Task.yield() }
        precondition(!studio.busy && studio.window == nil && studio.current == nil && studio.editor.ink == ink)
        precondition(board.string(forType: .string) == value.hex)
        next = nil
        let copied = board.changeCount
        studio.pickColor()
        for _ in 0..<100 where studio.busy { await Task.yield() }
        precondition(!studio.busy && calls == 3 && board.changeCount == copied)
        print("PASS standalone sRGB picker, HEX clipboard, cancellation, re-entry and unchanged editor ink")
    }

    @MainActor
    static func testColorLoupe() async {
        // Each coordinate has a unique sRGB value. The first row is the top of the image.
        let width = 960, height = 560
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for i in 0..<(width * height) {
            bytes[i * 4] = UInt8(truncatingIfNeeded: i >> 16)
            bytes[i * 4 + 1] = UInt8(truncatingIfNeeded: i >> 8)
            bytes[i * 4 + 2] = UInt8(truncatingIfNeeded: i)
            bytes[i * 4 + 3] = 255
        }
        let image = context.makeImage()!
        for (x, y) in [(0, 0), (959, 0), (0, 559), (959, 559), (121, 57), (895, 558)] {
            let patch = ColorPatch(image: image, x: x, y: y)!
            precondition(patch.pixels.width == 15 && patch.pixels.height == 9)
            precondition(patch.value.rgb == y * width + x)
        }
        precondition(ColorPatch(image: image, x: -1, y: 5) == nil)
        let bounds = CGRect(x: -480, y: -60, width: 480, height: 280)
        for x in [-480, -240, -1] {
            for y in [-60, 80, 219] {
                let target = CGPoint(x: x, y: y)
                let frame = colorPanelFrame(near: target, size: ColorLoupe.size, in: bounds)
                precondition(bounds.contains(frame) && !frame.contains(target))
            }
        }
        print("PASS magnified sRGB pixel at edges and corners, unobstructed readout on offset displays")

        let offscreen = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 1024
        let left = PickerPanel(frame: CGRect(x: offscreen, y: 0, width: 960, height: 560), image: image)
        let right = PickerPanel(frame: CGRect(x: offscreen + 960, y: 60, width: 480, height: 280), image: image)
        let session = PickerSession(panels: [left, right])
        func sendKey(_ code: UInt16) {
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                windowNumber: left.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code)!)
        }
        let result = Task { await session.run() }
        for _ in 0..<100 where !right.isVisible { await Task.yield() }
        precondition(left.isVisible && right.isVisible)
        session.track(at: CGPoint(x: left.frame.minX + 20, y: left.frame.maxY - 10))
        precondition(left.pixel == CGPoint(x: 20, y: 10) && left.value?.rgb == 10 * width + 20)
        let pointer = CGPoint(x: right.frame.minX + 13.5, y: right.frame.maxY - 5)
        session.track(at: pointer)
        precondition(right.pixel == CGPoint(x: 27, y: 10) && right.value?.rgb == 10 * width + 27)
        sendKey(124)
        sendKey(126)
        session.track(at: pointer)
        precondition(right.pixel == CGPoint(x: 28, y: 9))
        sendKey(36)
        let color = await result.value
        precondition(color == NSColor(rgb: 9 * width + 28) && !left.isVisible && !right.isVisible)
        let cancel = PickerSession(panels: [left])
        let cancelled = Task { await cancel.run() }
        for _ in 0..<100 where !left.isVisible { await Task.yield() }
        cancel.track(at: CGPoint(x: left.frame.minX, y: left.frame.maxY))
        sendKey(123)
        precondition(left.pixel == .zero)
        sendKey(53)
        let empty = await cancelled.value
        precondition(empty == nil && !left.isVisible)
        print("PASS switching displays at 1x/2x, single-pixel arrow keys, Return, Escape and panel teardown")
    }

    // Exercise the real panel without taking a screenshot or requesting screen access.
    @MainActor
    static func testSelection(photo: Photo) async {
        let session = CaptureSession()
        let offscreen = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 1024
        let frame = CGRect(x: offscreen, y: 0, width: 836, height: 470)
        let display = CaptureDisplay(id: 2, frame: frame, scale: 2)
        var results = [CaptureOutcome]()
        var requests = [CGRect]()
        func start() -> OverlayPanel {
            session.show([display], readImage: { region in
                requests.append(region.sourceRect)
                let clip = region.sourceRect.applying(CGAffineTransform(scaleX: display.scale, y: display.scale))
                return Photo(photo.pixels.cropping(to: clip)!)
            }) { results.append($0) }
            return NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible }!
        }
        let window = start()
        let view = window.contentView as! SelectorView
        precondition(window.animationBehavior == .none && !window.isOpaque && !window.hasShadow)
        precondition(window.frame == frame && view.bounds == display.bounds)
        precondition(view.subviews.isEmpty && view.region == nil)
        let layer = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 836, pixelsHigh: 470, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        func drawOverlay() {
            let context = NSGraphicsContext(bitmapImageRep: layer)!.cgContext
            context.clear(view.bounds)
            context.translateBy(x: 0, y: frame.height)
            context.scaleBy(x: 1, y: -1)
            view.updateLayer()
            view.layer!.render(in: context)
        }
        drawOverlay()
        let initialAlpha = layer.colorAt(x: 150, y: 180)!.alphaComponent
        precondition(abs(initialAlpha - 0.20) < 1.0 / 255)
        let target = CGRect(x: 60, y: 60, width: 445, height: 240)
        view.hover = CaptureWindow(id: 51, pid: 10, name: "Test", frame: display.region(target)!.placement)
        drawOverlay()
        precondition(layer.colorAt(x: 150, y: 180)!.alphaComponent < 0.02)
        precondition(layer.colorAt(x: 700, y: 180)!.alphaComponent == initialAlpha)
        view.hover = nil
        print("PASS gray overlay and window hover with clear interior, no animation or eager toolbar")
        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            let point = view.convert(CGPoint(x: x, y: y), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                      clickCount: 1, pressure: 1)!
        }
        func drag(_ from: CGPoint, _ to: CGPoint) {
            view.mouseDown(with: event(.leftMouseDown, from.x, from.y))
            view.mouseDragged(with: event(.leftMouseDragged, to.x, to.y))
            view.mouseUp(with: event(.leftMouseUp, to.x, to.y))
        }
        // Rebuild tracking areas while the drag is still only a few points wide.
        for length: CGFloat in [0, 1, 2, 5, 11, 12, 13, 28] {
            for (dx, dy) in [(length, 75), (-80, -length), (length, -length)] {
                view.clear()
                view.mouseDown(with: event(.leftMouseDown, 215, 175))
                let x = 215 + dx, y = 175 + dy
                view.mouseDragged(with: event(.leftMouseDragged, x, y))
                window.resetCursorRects()
                view.mouseUp(with: event(.leftMouseUp, x, y))
                window.resetCursorRects()
                if length >= 2 { precondition(view.region != nil) }
            }
        }
        view.clear()
        print("PASS cursor registration during narrow and reversed drags across the 12 pt threshold")
        drag(CGPoint(x: 505, y: 300), CGPoint(x: 60, y: 60))
        precondition(view.selection == CGRect(x: 60, y: 60, width: 445, height: 240))
        drawOverlay()
        precondition(layer.colorAt(x: 150, y: 180)!.alphaComponent < 0.02)
        precondition((0.22...0.24).contains(layer.colorAt(x: 700, y: 180)!.alphaComponent))
        let bar = view.subviews[0]
        precondition(!bar.isHidden && bar.frame.width > 260 && bar.frame.height >= 30 && view.bounds.contains(bar.frame))
        let overlayLayers = view.layer!.sublayers!
        drag(CGPoint(x: 100, y: 120), CGPoint(x: 130, y: 90))
        precondition(view.selection.origin == CGPoint(x: 90, y: 30))
        drawOverlay()
        precondition(layer.colorAt(x: 72, y: 180)!.alphaComponent > 0.20)
        precondition(layer.colorAt(x: 519, y: 180)!.alphaComponent < 0.02)
        precondition(view.layer!.sublayers == overlayLayers && view.layer!.contents == nil)
        print("PASS moving the mask reuses layers, clears the new interior and shades the old area")
        drag(CGPoint(x: 90, y: 30), CGPoint(x: 35, y: 70))
        precondition(view.selection == CGRect(x: 35, y: 70, width: 500, height: 200))
        let result = view.region!.configuration(cursor: false)
        precondition(result.sourceRect == view.selection && result.width == 1000 && result.height == 400)
        precondition(results.isEmpty)

        // Retina pointer positions can fall between whole points on every event.
        let initial = view.selection
        view.mouseDown(with: event(.leftMouseDown, 180, 95))
        for i in 1...60 {
            let delta = CGFloat(i) + 0.5
            view.mouseDragged(with: event(.leftMouseDragged, 180 + delta, 95 + delta))
            precondition(view.selection == initial.offsetBy(dx: delta, dy: delta))
            precondition(view.region?.width == result.width && view.region?.height == result.height)
        }
        view.mouseDragged(with: event(.leftMouseDragged, -10, -10))
        precondition(view.selection == CGRect(origin: .zero, size: initial.size))
        view.mouseDragged(with: event(.leftMouseDragged, 900, 500))
        precondition(view.selection.size == initial.size && view.selection.maxX == view.bounds.maxX
                     && view.selection.maxY == view.bounds.maxY)
        view.mouseDragged(with: event(.leftMouseDragged, 180, 95))
        view.mouseUp(with: event(.leftMouseUp, 180, 95))
        precondition(view.selection == initial)
        drag(CGPoint(x: 180, y: 95), CGPoint(x: 180.6, y: 94.4))
        precondition(view.selection == initial.offsetBy(dx: 0.5, dy: -0.5))
        drag(view.selection.origin, CGPoint(x: 40, y: 75))
        precondition(view.selection.maxX == initial.maxX + 0.5 && view.selection.maxY == initial.maxY - 0.5)
        let resized = view.selection
        drag(CGPoint(x: 180, y: 95), CGPoint(x: 176.5, y: 100.5))
        precondition(view.selection == resized.offsetBy(dx: -3.5, dy: 5.5))
        precondition(view.region?.sourceRect == view.selection)
        print("PASS fractional movement, edge clamping and resizing with a fixed opposite corner")

        view.selectAllArea()
        precondition(view.selection == view.bounds && view.bounds.contains(bar.frame))
        drag(CGPoint(x: 180, y: 95), CGPoint(x: 220.5, y: 112.5))
        precondition(view.selection == view.bounds)
        view.clear()
        precondition(view.selection.isEmpty && bar.isHidden && view.region == nil)
        drawOverlay()
        precondition(layer.colorAt(x: 700, y: 180)!.alphaComponent == initialAlpha)
        print("PASS reverse drag, move, resize, selection toolbar, full display and cancel")
        session.finish(.pin)
        precondition(window.isVisible && results.isEmpty)
        drag(CGPoint(x: 100, y: 40), CGPoint(x: 300, y: 200))
        precondition(results.isEmpty)
        session.finish(.pin)
        for _ in 0..<100 where results.isEmpty { await Task.yield() }
        guard case .completed(let quick, .pin) = results.first else { fatalError("Quick pin failed") }
        precondition(!window.isVisible && results.count == 1 && quick.marks.isEmpty)
        precondition(requests == [CGRect(x: 100, y: 40, width: 200, height: 160)])
        let cancelWindow = start()
        let cancelView = cancelWindow.contentView as! SelectorView
        session.activate(cancelView)
        cancelView.selectAllArea()
        session.finish(nil)
        guard case .cancelled = results.last else { fatalError("Expected cancellation") }
        precondition(!cancelWindow.isVisible && results.count == 2 && requests.count == 1)
        print("PASS quick pin reads the exact selection once, cancellation before markup reads no pixels")

        let overlay = start()
        let selector = overlay.contentView as! SelectorView
        func mouse(_ target: NSView, _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: target.convert(CGPoint(x: x, y: y), to: nil),
                               modifierFlags: [], timestamp: 1, windowNumber: overlay.windowNumber, context: nil,
                               eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        func key(_ string: String, code: UInt16 = 0, flags: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 2,
                                         windowNumber: overlay.windowNumber, context: nil, characters: string,
                                         charactersIgnoringModifiers: string, isARepeat: false, keyCode: code)!
            return session.handleKey(event)
        }
        selector.mouseDown(with: mouse(selector, .leftMouseDown, 85, 60))
        selector.mouseDragged(with: mouse(selector, .leftMouseDragged, 525, 290))
        selector.mouseUp(with: mouse(selector, .leftMouseUp, 525, 290))
        let selected = selector.selection
        let toolbar = selector.subviews[0]
        let toolbarOrigin = toolbar.frame.origin
        precondition(key("a") && selector.isAnnotating)
        let canvas = selector.editor.canvas!
        precondition(toolbar.frame.origin == toolbarOrigin)
        precondition(selector.subviews.filter { $0 !== canvas }.allSatisfy { !selected.intersects($0.frame) })
        precondition(key("\t", code: 48) && toolbar.isHidden)
        precondition(key("\t", code: 48) && !toolbar.isHidden)
        precondition(canvas.frame == selected && canvas.picture == canvas.bounds && canvas.scale == 0.5)
        precondition(overlay.isVisible && overlay.contentView === selector)
        precondition(selector.hitTest(selector.convert(CGPoint(x: 300, y: 150), to: nil)) === canvas)
        // The first stroke must work even before the asynchronous capture resolves.
        canvas.mouseDown(with: mouse(canvas, .leftMouseDown, 30, 25))
        canvas.mouseDragged(with: mouse(canvas, .leftMouseDragged, 100, 90))
        canvas.mouseUp(with: mouse(canvas, .leftMouseUp, 100, 90))
        let arrow = selector.markup.marks[0]
        precondition(arrow.tool == .arrow && arrow.start == CGPoint(x: 60, y: 50))
        precondition(arrow.end == CGPoint(x: 200, y: 180))
        precondition(key("z", flags: .command) && selector.markup.marks.isEmpty)
        precondition(key("z", flags: [.command, .shift]) && selector.markup.marks.count == 1)
        precondition(key("b") && selector.editor.tool == .pen)
        for _ in 0..<100 where selector.background == nil { await Task.yield() }
        precondition(selector.background?.size == CGSize(width: 880, height: 460))
        precondition(requests.count == 2 && requests.last == selected)
        precondition(key("t"))
        canvas.mouseDown(with: mouse(canvas, .leftMouseDown, 135, 100))
        let input = canvas.subviews.compactMap { $0 as? NSTextField }.first!
        if let fieldEditor = input.currentEditor() {
            fieldEditor.string = "P S C 原地标注"
            precondition(!key("p") && !key("s") && !key("c"))
        } else { input.stringValue = "P S C 原地标注" }
        selector.perform(.output(.copy))
        guard case .completed(let annotated, .copy) = results.last else { fatalError("Inline output failed") }
        precondition(!overlay.isVisible && annotated.placement == display.region(selected)?.placement)
        precondition(annotated.marks.count == 2 && annotated.marks.last?.text == "P S C 原地标注")
        let composed = annotated.photo.render(annotated.marks)!
        let plainPixel = NSBitmapImageRep(cgImage: annotated.photo.pixels).colorAt(x: 730, y: 412)!
        let renderedPixel = NSBitmapImageRep(cgImage: composed).colorAt(x: 730, y: 412)!
        precondition(abs(plainPixel.usingColorSpace(.sRGB)!.redComponent - renderedPixel.usingColorSpace(.sRGB)!.redComponent) < 0.03)
        precondition(composed.width == 880 && requests.count == 2)
        print("PASS inline Retina canvas, first stroke, shortcuts, text, undo, redo and one-image export")

        let next = start()
        let fullView = next.contentView as! SelectorView
        session.activate(fullView)
        fullView.selectAllArea()
        fullView.perform(.tool(.mosaic))
        fullView.perform(.adjust)
        precondition(!fullView.isAnnotating && fullView.background == nil)
        fullView.perform(.tool(.rectangle))
        session.finish(.save)
        session.finish(.copy)
        fullView.perform(.adjust)
        for _ in 0..<100 where results.count < 4 { await Task.yield() }
        guard case .completed(let saved, .save) = results.last else { fatalError("Pending output failed") }
        precondition(saved.placement == display.frame && results.count == 4 && !next.isVisible)
        print("PASS readjustment cancels stale captures and early save waits for the current image")

        let cancelled = start()
        let cancelledView = cancelled.contentView as! SelectorView
        session.activate(cancelledView)
        cancelledView.selectAllArea()
        cancelledView.perform(.tool(.text))
        session.finish(nil)
        await Task.yield()
        guard case .cancelled = results.last else { fatalError("Late image after cancel") }
        precondition(results.count == 5 && !cancelled.isVisible)
        session.show([display], readImage: { _ in throw CaptureError.permission }) { results.append($0) }
        let failWindow = NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible }!
        let failView = failWindow.contentView as! SelectorView
        session.activate(failView)
        failView.selectAllArea()
        failView.perform(.tool(.arrow))
        for _ in 0..<100 where results.count < 6 { await Task.yield() }
        guard case .failed(CaptureError.permission) = results.last else { fatalError("Missing permission error") }
        precondition(!failWindow.isVisible && results.count == 6)
        print("PASS cancellation and permission failure close overlays without producing a shot")
    }

    @MainActor
    static func testTextEntry(photo: Photo) {
        let editor = Editor()
        editor.choose(.text)
        let shot = Shot("text", photo: photo)
        let view = DrawingView(shot: shot, editor: editor)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        func click(_ point: CGPoint, count: Int = 1) -> NSTextField {
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(point, to: nil),
                                            modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                                            context: nil, eventNumber: 2, clickCount: count, pressure: 1)!
            view.mouseDown(with: event)
            return view.subviews.compactMap { $0 as? NSTextField }.first!
        }
        func type(_ text: String, into input: NSTextField) {
            if let fieldEditor = input.currentEditor() { fieldEditor.string = text }
            else { input.stringValue = text }
            view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: input))
        }
        let field = click(CGPoint(x: 160, y: 130))
        precondition(!field.drawsBackground && !field.isBezeled && field.backgroundColor == .clear)
        precondition(field.textColor == editor.ink)
        let initial = field.frame
        precondition((35...65).contains(initial.width))
        type("湖面上的小船", into: field)
        precondition(field.frame.width > 130 && field.frame.minX == initial.minX)
        type("湖", into: field)
        precondition(field.frame == initial)
        view.commitText()
        precondition(shot.marks.count == 1 && shot.marks.first?.text == "湖")
        let nearEdge = click(CGPoint(x: view.picture.maxX - 2, y: view.picture.maxY - 2))
        type(String(repeating: "边缘测试", count: 20), into: nearEdge)
        precondition(view.bounds.contains(nearEdge.frame.insetBy(dx: -5, dy: -3)))
        type("", into: nearEdge)
        view.commitText()
        precondition(shot.marks.count == 1)
        editor.choose(.select)
        let existing = click(CGPoint(x: 161, y: 131), count: 2)
        type("山间的湖", into: existing)
        view.commitText()
        precondition(shot.marks.count == 1 && shot.marks.first?.text == "山间的湖")
        window.close()
        print("PASS transparent text entry, live sizing, edge containment and re-editing")
    }

    @MainActor
    static func testShortcuts() {
        let suite = "OreoShot-Regression-" + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        var settings = ShortcutSettings.load(store)
        precondition(settings.values[.capture]?.label == "⌃⌘2")
        precondition(settings.activeCombo(for: .pickColor)?.label == "⌃⌘5")
        precondition(settings.conflict(settings.values[.pickColor]!, for: .capture) != nil)
        precondition(settings.conflict(settings.values[.togglePins]!, for: .capture) != nil)
        func combination(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> KeyCombo? {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 2,
                                         windowNumber: 0, context: nil, characters: "s", charactersIgnoringModifiers: "s",
                                         isARepeat: false, keyCode: code)!
            return KeyCombo(event)
        }
        precondition(combination(1, []) == nil && combination(1, [.shift]) == nil)
        precondition(combination(1, [.command])?.reserved == true)
        precondition(combination(122, [.function])?.label == "F1")
        let custom = combination(1, [.option, .shift])!
        precondition(custom.label == "⌥⇧S")
        let capture = settings.values[.capture]!
        precondition(capture.menuKeyEquivalent == "2" && capture.menuModifiers == [.control, .command])
        precondition(custom.menuKeyEquivalent == "s" && custom.menuModifiers == [.option, .shift])
        let f1 = combination(122, [.function])!
        precondition(f1.menuKeyEquivalent == String(NSEvent.SpecialKey.f1.unicodeScalar) && f1.menuModifiers.isEmpty)
        precondition(combination(123, [.control])?.menuKeyEquivalent == String(NSEvent.SpecialKey.leftArrow.unicodeScalar))
        precondition(combination(36, [.option])?.menuKeyEquivalent == "\r")
        precondition(combination(48, [.option])?.menuKeyEquivalent == "\t")
        precondition(combination(49, [.option])?.menuKeyEquivalent == " ")
        print("PASS native menu shortcuts for defaults, shifted letters, function keys, arrows, return, tab and space")
        settings.values[.capture] = custom
        settings.values[.pinClipboard] = nil
        settings.values[.pickColor] = nil
        struct PreviousSettings: Encodable { let values: [Shortcut: KeyCombo] }
        let pickerKey = ShortcutSettings.standard.values[.pickColor]!
        let occupied = try! JSONEncoder().encode(PreviousSettings(values: [.capture: pickerKey]))
        store.set(occupied, forKey: "globalShortcuts")
        precondition(ShortcutSettings.load(store).values == [.capture: pickerKey])
        settings.save(store)
        precondition(ShortcutSettings.load(store).values[.pickColor] == nil)
        let previous = try! JSONEncoder().encode(PreviousSettings(values: settings.values))
        store.set(previous, forKey: "globalShortcuts")
        settings.values[.pickColor] = pickerKey
        precondition(ShortcutSettings.load(store) == settings)
        print("PASS picker shortcut migration, existing assignments and explicitly cleared bindings")
        let studio = Studio(shortcutStore: store)
        studio.setShortcutEnabled(.capture, false)
        precondition(studio.shortcutLabel(.capture).isEmpty && !studio.unavailable.contains(.capture))
        precondition(studio.shortcuts.values == settings.values && studio.shortcuts.activeCombo(for: .capture) == nil)
        precondition(studio.shortcuts.activeCombo(for: .togglePins) == settings.values[.togglePins])
        precondition(studio.shortcuts.conflict(custom, for: .togglePins) == nil)
        studio.editShortcut(.togglePins)
        studio.setShortcutsEnabled(false)
        precondition(studio.editingShortcut == nil && studio.unavailable.isEmpty)
        precondition(Shortcut.allCases.allSatisfy { studio.shortcutLabel($0).isEmpty })
        studio.editShortcut(.capture)
        precondition(studio.editingShortcut == nil)
        let reopened = Studio(shortcutStore: store)
        precondition(!reopened.shortcuts.enabled && reopened.shortcuts.disabled == [.capture])
        precondition(Shortcut.allCases.allSatisfy { reopened.shortcuts.activeCombo(for: $0) == nil })
        reopened.setShortcutsEnabled(true)
        precondition(reopened.shortcuts.values == settings.values && reopened.shortcuts.disabled == [.capture])
        precondition(reopened.shortcuts.activeCombo(for: .pinClipboard) == nil)
        precondition(reopened.shortcuts.activeCombo(for: .togglePins) == settings.values[.togglePins])
        precondition(ShortcutSettings.load(store) == reopened.shortcuts)
        var reused = reopened.shortcuts
        reused.values[.togglePins] = custom
        reused.save(store)
        let conflict = Studio(shortcutStore: store)
        conflict.setShortcutEnabled(.capture, true)
        precondition(conflict.shortcutError != nil && conflict.shortcuts == reused)
        print("PASS disabling individual or all global shortcuts, migration, restart, recording cancellation and key reuse")
        settings.save(store)
        precondition(ShortcutSettings.load(store) == settings)
        store.removeObject(forKey: "globalShortcuts")
        store.set(2, forKey: "hotKeys")
        precondition(ShortcutSettings.load(store).values[.capture]?.label == "⌥⇧2")
        store.set(3, forKey: "hotKeys")
        precondition(ShortcutSettings.load(store).values.isEmpty)
        print("PASS one default shortcut group, conflict detection, recording, clearing and persistence")
    }

    @MainActor
    static func testLaunchAtLogin() throws {
        final class LoginItem: LoginItemService {
            enum Failure: Error { case denied }
            var status: SMAppService.Status = .notRegistered
            var changes = [Bool]()
            var denyChange = false

            func register() throws {
                changes.append(true)
                if denyChange { throw Failure.denied }
                status = .enabled
            }

            func unregister() throws {
                changes.append(false)
                if denyChange { throw Failure.denied }
                status = .notRegistered
            }
        }
        let item = LoginItem()
        let studio = Studio(loginItem: item)
        defer { studio.settingsPanel?.close() }
        studio.showSettings()
        precondition(studio.loginStatus == .notRegistered && item.changes.isEmpty)
        try studio.setLaunchAtLogin(true)
        try studio.setLaunchAtLogin(true)
        precondition(studio.loginStatus == .enabled && item.changes == [true])
        studio.settingsPanel?.close()
        item.status = .requiresApproval
        studio.showSettings()
        precondition(studio.loginStatus == .requiresApproval)
        try studio.setLaunchAtLogin(true)
        precondition(item.changes == [true])
        studio.settingsPanel?.close()
        item.status = .enabled
        studio.showSettings()
        precondition(studio.loginStatus == .enabled)
        item.denyChange = true
        do {
            try studio.setLaunchAtLogin(false)
            preconditionFailure("Missing login item error")
        } catch LoginItem.Failure.denied {}
        precondition(studio.loginStatus == .enabled)
        item.denyChange = false
        try studio.setLaunchAtLogin(false)
        precondition(studio.loginStatus == .notRegistered && item.changes == [true, false, false])
        precondition(studio.window == nil && studio.current == nil)
        print("PASS launch at login toggle, external approval, failure recovery and no implicit registration")
    }

    @MainActor
    static func testSettings() {
        let studio = Studio()
        let editor = NSWindow(contentRect: CGRect(x: 40, y: 60, width: 320, height: 240),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        editor.isReleasedWhenClosed = false
        editor.animationBehavior = .none
        studio.window = editor
        precondition(studio.settingsPanel == nil)
        defer { studio.settingsPanel?.close(); editor.close() }
        let originalFrame = editor.frame
        studio.showSettings()
        let panel = studio.settingsPanel!
        precondition(panel.isVisible && panel.isKeyWindow && !editor.isVisible)
        precondition(panel.styleMask.contains(.nonactivatingPanel) && panel.collectionBehavior.contains(.moveToActiveSpace))
        let number = panel.windowNumber
        studio.showSettings()
        precondition(NSApp.keyWindow === panel && panel.windowNumber == number && !editor.isVisible)

        func escape() {
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53)!)
        }
        studio.editShortcut(.capture)
        escape()
        precondition(studio.editingShortcut == nil && panel.isVisible)
        escape()
        precondition(!panel.isVisible && !editor.isVisible && editor.frame == originalFrame)
        precondition(studio.settingsPanel == nil)

        editor.orderBack(nil)
        studio.showSettings()
        let reopened = studio.settingsPanel!
        precondition(reopened !== panel && reopened.isKeyWindow && editor.isVisible && !editor.isKeyWindow && editor.frame == originalFrame)
        studio.editShortcut(.capture)
        reopened.close()
        precondition(studio.settingsPanel == nil && studio.editingShortcut == nil && editor.isVisible)

        NSApp.hide(nil)
        precondition(NSApp.isHidden && !editor.isVisible)
        studio.showSettings()
        precondition(studio.settingsPanel?.isVisible == true && NSApp.isHidden && !editor.isVisible)
        studio.settingsPanel?.close()
        NSApp.unhideWithoutActivation()
        precondition(editor.isVisible)
        print("PASS independent settings, closed and hidden editor, panel reuse, shortcut cancellation and Escape")
    }

    @MainActor
    static func testWindows(photo: Photo) async {
        let screen = CGRect(x: -5000, y: 150, width: 836, height: 470)
        let display = CaptureDisplay(id: 7, frame: screen, scale: 2)
        let target = CGRect(x: 90, y: 45, width: 490, height: 270)
        let front = CaptureWindow(id: 50, pid: 10, name: "Front", frame: display.region(target)!.placement)
        let back = CaptureWindow(id: 51, pid: 11, name: "Back", frame: screen)
        let clipped = CaptureWindow(id: 52, pid: 12, name: "Clipped", frame: screen.offsetBy(dx: 750, dy: -45))
        precondition(clipped.rect(on: display) == CGRect(x: 750, y: 45, width: 86, height: 425))
        let session = CaptureSession()
        var reads = [CaptureRegion]()
        var outcome: CaptureOutcome?
        func open(_ mode: RecordingFormat?) -> SelectorView {
            session.show([display], windows: [front, back], recording: mode, readImage: { region in
                reads.append(region)
                return Photo(photo.pixels.cropping(to: region.sourceRect.applying(CGAffineTransform(scaleX: 2, y: 2)))!)
            }) { outcome = $0 }
            let panel = NSApp.windows.compactMap { $0 as? OverlayPanel }.first(where: { $0.isVisible })!
            return panel.contentView as! SelectorView
        }
        func drag(_ view: SelectorView, x: CGFloat = 140, y: CGFloat = 125, dx: CGFloat = 0, dy: CGFloat = 0) {
            func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil),
                                   modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber,
                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            view.mouseDown(with: event(.leftMouseDown, x, y))
            if dx != 0 || dy != 0 { view.mouseDragged(with: event(.leftMouseDragged, x + dx, y + dy)) }
            view.mouseUp(with: event(.leftMouseUp, x + dx, y + dy))
        }
        let view = open(nil)
        session.updateHover(at: CGPoint(x: screen.minX + 10, y: screen.maxY - 10))
        precondition(view.hover == back && view.selection.isEmpty)
        session.updateHover(at: CGPoint(x: front.frame.midX, y: front.frame.midY))
        precondition(view.hover == front && view.region == nil && reads.isEmpty)
        drag(view, dx: 1, dy: -0.5)
        precondition(view.selection == target && view.region?.window == front)
        for _ in 0..<200 where view.background == nil { await Task.yield() }
        precondition(reads.count == 1 && reads[0].window == front && view.background?.size.width == 980)
        precondition(view.region!.configuration(cursor: false).ignoreShadowsSingleWindow)
        let frozen = frozenLayer(in: view)
        for tool in Tool.allCases {
            view.perform(.tool(tool))
            precondition(view.isAnnotating && view.editor.canvas!.frame == target)
            precondition(frozenLayer(in: view) === frozen && reads.count == 1)
        }
        let canvas = view.editor.canvas!
        func drawMarkup() -> NSBitmapImageRep {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 980, pixelsHigh: 540, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
            context.clear(canvas.extent)
            context.translateBy(x: 0, y: canvas.extent.height)
            context.scaleBy(x: 2, y: -2)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            canvas.draw(canvas.bounds)
            return rep
        }
        precondition(drawMarkup().colorAt(x: 110, y: 110)!.alphaComponent == 0)
        view.markup.put(Mark(tool: .mosaic, color: .black, width: 5,
                             points: [CGPoint(x: 80, y: 80), CGPoint(x: 200, y: 200)]))
        let mosaic = drawMarkup()
        precondition(mosaic.colorAt(x: 110, y: 110)!.alphaComponent == 1)
        precondition(mosaic.colorAt(x: 250, y: 110)!.alphaComponent == 0)
        view.perform(.undo)
        view.perform(.adjust)
        precondition(frozenLayer(in: view) === frozen)
        print("PASS tool switching reuses the frozen layer and draws only markup above it")
        drag(view, dx: 12.5, dy: -3.5)
        precondition(view.region?.window == nil && view.background == nil && view.selection.size == target.size)
        view.clear()
        drag(view, dx: 85, dy: 60)
        precondition(view.region?.window == nil && view.selection == CGRect(x: 140, y: 125, width: 85, height: 60))
        view.perform(.recordMode(.defaultFormat))
        precondition(view.subviews.filter { !$0.isHidden }.count == 1)
        view.perform(.startRecording)
        guard case .record(let area, .gif) = outcome else { fatalError("Expected GIF region") }
        precondition(area.window == nil && area.sourceRect == view.selection && reads.count == 1)
        let other = open(.defaultFormat)
        drag(other)
        precondition(session.recording == .gif)
        other.perform(.recordMode(.mp4))
        other.perform(.tool(.pen))
        precondition(!other.isAnnotating)
        session.startRecording()
        guard case .record(let window, .mp4) = outcome else { fatalError("Expected window recording") }
        precondition(window.window == front && window.sourceRect == target && reads.count == 1)
        print("PASS hover z-order, click-to-window, window annotation, manual override and recording handoff")
        let next = open(.defaultFormat)
        drag(next)
        session.startRecording()
        guard case .record(_, .gif) = outcome else { fatalError("MP4 should only apply to one recording") }
        print("PASS default GIF for selection and direct recording, one-time MP4 override")

        let windowView = open(nil)
        drag(windowView)
        windowView.perform(.crop)
        windowView.editor.crop?.begin(at: CGPoint(x: 40, y: 30), scale: 0.5)
        windowView.editor.crop?.update(to: CGPoint(x: 680, y: 410))
        windowView.editor.crop?.end()
        // Confirm in the same event loop turn as window selection, before the pixels arrive.
        windowView.editor.applyCrop()
        for _ in 0..<200 where windowView.editor.crop != nil { await Task.yield() }
        let kept = CGRect(x: target.minX + 20, y: target.minY + 15, width: 320, height: 190)
        precondition(windowView.visibleSelection == kept && windowView.editor.canvas?.frame == kept)
        session.finish(.copy)
        guard case .completed(let cropped, .copy) = outcome else { fatalError("Expected a cropped window") }
        precondition(cropped.placement == display.region(kept)?.placement && cropped.photo.size == CGSize(width: 640, height: 380))
        precondition(reads.count == 2 && reads.last?.window == front && reads.last?.sourceRect == target)
        print("PASS crop a window while loading, preserving original content and offset on screen")
    }

    @MainActor
    static func testPinDismissal(photo: Photo) async throws {
        let studio = Studio()
        let screen = NSScreen.main!.visibleFrame
        let rect = CGRect(x: screen.minX + 180, y: screen.maxY - 180, width: 96, height: 56)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let shot = Shot("Pin test", photo: photo, placement: rect)
        studio.addPin(shot, pixels: photo.pixels)
        studio.addPin(shot, pixels: photo.pixels)
        defer { studio.closePins() }
        let lower = studio.pins[0], upper = studio.pins[1]
        func waitForFront(_ pin: PinWindow) async throws {
            for _ in 0..<100 {
                if NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == pin.windowNumber { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Pin never became frontmost at test location")
        }
        try await waitForFront(upper)
        studio.dismissHoveredPin(at: CGPoint(x: rect.minX - 10, y: rect.minY - 10))
        precondition(studio.pins.count == 2)
        studio.popover = .pins
        studio.dismissHoveredPin(at: point)
        precondition(studio.pins.count == 2)
        studio.popover = nil
        studio.showSettings()
        studio.dismissHoveredPin(at: point)
        precondition(studio.pins.count == 2)
        studio.settingsPanel?.close()
        studio.dismissHoveredPin(at: point)
        precondition(studio.pins.count == 1 && studio.pins[0] === lower && !upper.isVisible)
        studio.togglePins()
        studio.dismissHoveredPin(at: point)
        precondition(studio.pins.count == 1 && !lower.isVisible)
        studio.togglePins()
        try await waitForFront(lower)
        studio.dismissHoveredPin(at: point)
        precondition(studio.pins.isEmpty && !lower.isVisible)
        print("PASS hovered frontmost pin dismissal, small pins, hidden pins and settings protection")
    }

    static func testClips() async throws {
        let screen = CaptureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1800, height: 1012.5), scale: 2)
        let region = screen.region(screen.bounds)!
        precondition(RecordingFormat.gif.dimensions(region) == (720, 406))
        precondition(RecordingFormat.mp4.dimensions(region) == (1600, 900))
        let width = 320, height = 180
        func makeBuffer(x: Int) -> CVPixelBuffer {
            var pixelBuffer: CVPixelBuffer?
            let options: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
            precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                             options as CFDictionary, &pixelBuffer) == kCVReturnSuccess)
            let buffer = pixelBuffer!
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!
            for row in 0..<height {
                let ptr = base.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: UInt32.self)
                for col in 0..<width {
                    ptr[col] = (22..<47).contains(row) && (x..<(x + 30)).contains(col) ? 0xffff0000 : 0xff163652
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return buffer
        }
        let folder = URL(fileURLWithPath: ".build/clip-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for format in RecordingFormat.allCases {
            let file = folder.appendingPathComponent("sample." + format.rawValue)
            let encoder = try ClipEncoder(url: file, format: format, width: width, height: height)
            try encoder.append(makeBuffer(x: 15), seconds: 0)
            try encoder.append(makeBuffer(x: 15), seconds: 0.125)
            try encoder.append(makeBuffer(x: 50), seconds: 0.25)
            try encoder.append(makeBuffer(x: 75), seconds: 0.5)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                encoder.finish(seconds: 2) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize!
            if format == .gif {
                let source = CGImageSourceCreateWithURL(file as CFURL, nil)!
                precondition(CGImageSourceGetCount(source) == 3)
                var duration = 0.0
                for i in 0..<3 {
                    let properties = CGImageSourceCopyPropertiesAtIndex(source, i, nil)! as NSDictionary
                    let gif = properties[kCGImagePropertyGIFDictionary] as! NSDictionary
                    duration += gif[kCGImagePropertyGIFDelayTime] as! Double
                    let image = CGImageSourceCreateImageAtIndex(source, i, nil)!
                    precondition(image.width == width && image.height == height)
                    let rep = NSBitmapImageRep(cgImage: image)
                    let expected = [25, 60, 85][i]
                    precondition(rep.colorAt(x: expected, y: 30)!.usingColorSpace(.sRGB)!.redComponent > 0.8)
                    if i > 0 { precondition(rep.colorAt(x: 25, y: 30)!.usingColorSpace(.sRGB)!.redComponent < 0.35) }
                }
                precondition(abs(duration - 2) < 0.02 && size < 10000)
            } else {
                let asset = AVURLAsset(url: file)
                let duration = try await asset.load(.duration)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let dimensions = try await tracks[0].load(.naturalSize)
                precondition(abs(duration.seconds - 2) < 0.1 && dimensions.width == 320 && dimensions.height == 180)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.requestedTimeToleranceAfter = .zero
                generator.requestedTimeToleranceBefore = .zero
                let result = try await generator.image(at: CMTime(seconds: 1.7, preferredTimescale: 600))
                let final = NSBitmapImageRep(cgImage: result.image)
                precondition(final.colorAt(x: 85, y: 30)!.usingColorSpace(.sRGB)!.redComponent > 0.7)
                precondition(result.image.width == width && size < 100000)
            }
            print("PASS \(format.rawValue) encode, decode, dimensions and idle timing (\(size) bytes)")
        }
    }
}
