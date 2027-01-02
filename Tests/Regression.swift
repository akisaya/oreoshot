import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement

@main
struct Regression {
    @MainActor
    static func main() async throws {
        _ = CaptureMenuApplication.shared
        await testCaptureMenu()
        try await testRecordingTermination()
        let canvas = CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.setFillColor(NSColor.white.cgColor)
        canvas.fill(CGRect(x: 0, y: 0, width: 400, height: 240))
        canvas.setFillColor(NSColor.blue.cgColor)
        canvas.fill(CGRect(x: 0, y: 200, width: 400, height: 40))
        let photo = Photo(canvas.makeImage()!)
        await testFeatures(photo: photo)
        try testScrollPixels()
        try await testScrollSelection(photo: photo)
        try await testAutoScroll()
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

        // Every edge can independently land on a half point. The blue/white
        // boundary must land on exactly the same pixel after cropping.
        for bits in 0..<16 {
            func half(_ mask: Int) -> CGFloat { bits & mask == 0 ? 0 : 0.5 }
            let rect = CGRect(between: CGPoint(x: 10 + half(1), y: 5 + half(2)),
                              and: CGPoint(x: 200 - half(4), y: 120 - half(8)))
            let region = display.region(rect)!
            let crop = try region.photo(from: photo.pixels)
            precondition(crop.size == CGSize(width: rect.width * 2, height: rect.height * 2))
            let pixels = NSBitmapImageRep(cgImage: crop.pixels)
            let boundary = 40 - Int(rect.minY * 2)
            precondition(pixels.colorAt(x: 0, y: boundary - 1)!.usingColorSpace(.sRGB)!.redComponent < 0.1)
            precondition(pixels.colorAt(x: region.width - 1, y: boundary)!.usingColorSpace(.sRGB)!.redComponent > 0.9)
            precondition(region.placement.maxY == display.frame.maxY - rect.minY)
        }
        let entire = try full.photo(from: photo.pixels)
        precondition(entire.pixels === photo.pixels)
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
        await testMosaicOutput()
        try await testClipboard(photo: photo)
        try await testImageImports(photo: photo)
        await testColorPicker()
        await testColorLoupe()
        await testFrozenDisplays(photo: photo)
        await testSelection(photo: example.photo)
        testTextEntry(photo: example.photo)
        testShortcuts()
        testShortcutLayouts()
        try testLaunchAtLogin()
        try await testSettingsHelp()
        testSettings()
        await testWindows(photo: example.photo)
        try await testPinDismissal(photo: photo)
        try await testOwnWindows(photo: photo)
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
    static func testCaptureMenu() async {
        final class Menu: NSMenu {
            var events = [String]()
            override var highlightedItem: NSMenuItem? { items.first }
            override func cancelTrackingWithoutAnimation() { events.append("closed") }
            override func performActionForItem(at index: Int) { events.append("action \(index)") }
        }
        final class Item: NSMenuItem {
            override func accessibilityFrame() -> NSRect { CGRect(x: -420, y: 50, width: 160, height: 24) }
        }
        let app = NSApp as! CaptureMenuApplication
        let menu = Menu(title: "Test")
        menu.autoenablesItems = false
        let capture = NSSelectorFromString("testCapture")
        let item = Item(title: "区域截图", action: capture, keyEquivalent: "")
        menu.addItem(item)
        app.captureActions = [capture]
        defer { app.trackingMenu = nil; app.captureActions = [] }

        // Exercise the filter without pumping the application event queue.
        func release(x: CGFloat = -400, mode: RunLoop.Mode = .eventTracking, peek: Bool = false) -> Bool {
            let event = NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: x, y: 60),
                                          modifierFlags: [], timestamp: 1, windowNumber: 0,
                                          context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
            if peek {
                precondition(app.filterMenuEvent(event, inMode: mode, dequeue: false) === event)
            }
            return app.filterMenuEvent(event, inMode: mode, dequeue: true) == nil
        }
        precondition(!release())
        app.trackingMenu = menu
        precondition(!release(x: -100) && !release(mode: .default))
        item.action = NSSelectorFromString("otherAction")
        precondition(!release())
        item.action = capture
        item.isEnabled = false
        precondition(!release())
        item.isEnabled = true
        precondition(menu.events.isEmpty && release(peek: true) && menu.events == ["closed"])
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        precondition(menu.events == ["closed", "action 0"])
        precondition(release())
        menu.removeAllItems()
        menu.addItem(withTitle: "重新打开", action: capture, keyEquivalent: "")
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        precondition(menu.events == ["closed", "action 0", "closed"])
        print("PASS capture menu dismisses before one action, ignores stale items, disabled clicks and outside releases")
    }

    @MainActor
    static func testStartup(photo: Photo) {
        let studio = Studio()
        var presentations = 0
        studio.start { presentations += 1 }
        let visible = NSApp.windows.filter(\.isVisible).map(\.windowNumber)
        CaptureBar.warmUp()
        precondition(NSApp.windows.filter(\.isVisible).map(\.windowNumber) == visible)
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
    static func visiblePanel(on display: CaptureDisplay) async -> OverlayPanel {
        for _ in 0..<200 {
            if let panel = NSApp.windows.compactMap({ $0 as? OverlayPanel }).first(where: {
                $0.isVisible && $0.frame == display.frame
            }) { return panel }
            await Task.yield()
        }
        fatalError("Missing display overlay")
    }

    @MainActor
    static func frozenLayer(in view: SelectorView) -> CALayer {
        view.updateLayer()
        let layer = view.layer!
        precondition(view.screen != nil && (layer.contents as AnyObject?) === view.screen)
        precondition(layer.frame.size == view.bounds.size)
        return layer
    }

    @MainActor
    static func testInlineCrop(photo: Photo) async {
        let session = CaptureSession()
        let frame = CGRect(x: -5000, y: 150, width: 836, height: 470)
        let display = CaptureDisplay(id: 7, frame: frame, scale: 2)
        var reads = 0
        var result: CaptureOutcome?
        func start() async -> SelectorView {
            result = nil
            session.show([display], readScreens: { _ in
                reads += 1
                return [display.id: photo.pixels.cropping(to: CGRect(x: 0, y: 0, width: 1672, height: 940))!]
            }) { result = $0 }
            let view = await visiblePanel(on: display).selector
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
        let view = await start()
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
        let frozen = frozenLayer(in: view)
        let arrow = Mark(tool: .arrow, color: .green, width: 4, points: [CGPoint(x: 115, y: 92), CGPoint(x: 300, y: 240)])
        view.markup.put(arrow)
        key("k", 40, .command)
        drag(canvas)
        let expected = CGRect(x: 42.5, y: 21, width: 369.5, height: 247.5)
        key("\r", 36)
        precondition(result == nil && view.visibleSelection == expected && canvas.frame == expected)
        precondition(canvas.photo.size == CGSize(width: 739, height: 495) && canvas.scale == 0.5)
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
        let quick = await start()
        quick.perform(.crop)
        drag(quick.editor.canvas!)
        session.finish(.save)
        guard case .completed(let saved, .save) = result else { fatalError("Expected cropped output") }
        precondition(saved.photo.size == CGSize(width: 739, height: 495) && reads == 2)
        print("PASS inline Retina crop, cancel, keyboard confirmation, unchanged frozen source and early export")
    }

    @MainActor
    static func testMosaicOutput() async {
        // Alternating black and white stripes make it possible to distinguish
        // actual masked pixels from a mark that is only present in the UI.
        let context = CGContext(data: nil, width: 160, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 96))
        context.setFillColor(NSColor.black.cgColor)
        for x in stride(from: 0, to: 160, by: 8) {
            context.fill(CGRect(x: x, y: 0, width: 4, height: 96))
        }
        let pixels = context.makeImage()!
        let display = CaptureDisplay(id: 9, frame: CGRect(x: -5000, y: 0, width: 160, height: 96), scale: 1)
        let session = CaptureSession(visibleWindows: { [] })
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let studio = Studio(imagePasteboard: board)
        func masked(_ image: NSBitmapImageRep, at x: Int) -> Bool {
            let red = image.colorAt(x: x, y: 42)!.usingColorSpace(.sRGB)!.redComponent
            return (0.15...0.85).contains(red)
        }
        func mouse(_ canvas: DrawingView, _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            let p = CGPoint(x: canvas.picture.minX + x * canvas.scale, y: canvas.picture.minY + y * canvas.scale)
            return NSEvent.mouseEvent(with: type, location: canvas.convert(p, to: nil), modifierFlags: [],
                                      timestamp: 1, windowNumber: canvas.window?.windowNumber ?? 0,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        for (key, destination) in [("c", Destination.copy), ("s", .save), ("p", .pin)] {
            var result: CaptureOutcome?
            session.show([display], readScreens: { _ in [display.id: pixels] }) { result = $0 }
            let view = await visiblePanel(on: display).selector
            session.activate(view)
            view.selectAllArea()
            view.perform(.tool(.mosaic))
            let canvas = view.editor.canvas!
            canvas.mouseDown(with: mouse(canvas, .leftMouseDown, 10, 10))
            canvas.mouseDragged(with: mouse(canvas, .leftMouseDragged, 60, 80))
            let up = mouse(canvas, .leftMouseUp, 60, 80)
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 2,
                                         windowNumber: view.window!.windowNumber, context: nil, characters: key,
                                         charactersIgnoringModifiers: key, isARepeat: false, keyCode: 8)!
            precondition(session.handleKey(event))
            guard case .completed(let shot, let action) = result else { fatalError("Missing masked output") }
            precondition(action == destination && shot.marks.count == 1)
            precondition(masked(NSBitmapImageRep(cgImage: shot.photo.render(shot.marks)!), at: 17))
            canvas.mouseUp(with: up)
            view.markup.undo()
            precondition(view.markup.marks.isEmpty && !view.markup.canUndo)
            if action == .copy {
                studio.deliver(shot, to: .copy)
                for type in [NSPasteboard.PasteboardType.png, .tiff] {
                    precondition(masked(NSBitmapImageRep(data: board.data(forType: type)!)!, at: 17))
                }
            }
        }

        // Move an existing mask in the standalone editor and copy mid-drag.
        let entry = studio.recent[0]
        let shot = await entry.load()!
        studio.switchTo(shot)
        let editor = studio.editor
        let canvas = DrawingView(shot: shot, editor: editor)
        editor.canvas = canvas
        canvas.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        editor.choose(.select)
        canvas.mouseDown(with: mouse(canvas, .leftMouseDown, 30, 40))
        canvas.mouseDragged(with: mouse(canvas, .leftMouseDragged, 94, 40))
        studio.output(.copy)
        canvas.mouseUp(with: mouse(canvas, .leftMouseUp, 94, 40))
        let copy = NSBitmapImageRep(data: board.data(forType: .png)!)!
        precondition(!masked(copy, at: 17) && masked(copy, at: 81) && shot.marks.count == 1)
        print("PASS copy, pin and save commit the visible mosaic before mouse-up, including editor moves")

        func checkThumbnail(_ first: Bool, _ second: Bool) {
            let image = entry.thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            let rep = NSBitmapImageRep(cgImage: image)
            precondition(masked(rep, at: 17) == first && masked(rep, at: 81) == second)
        }
        checkThumbnail(true, false)
        studio.syncCurrentHistory()
        checkThumbnail(false, true)
        shot.undo()
        studio.syncCurrentHistory()
        checkThumbnail(true, false)
        shot.redo()
        studio.syncCurrentHistory()
        checkThumbnail(false, true)
        shot.commit([])
        studio.syncCurrentHistory()
        checkThumbnail(false, false)
        shot.undo()
        studio.syncCurrentHistory()
        let restored = await entry.load()!
        precondition(restored.marks.count == 1 && !masked(NSBitmapImageRep(cgImage: restored.original.pixels), at: 81))
        checkThumbnail(false, true)
        print("PASS history thumbnails track mosaic edits, undo and redo while preserving an editable original")

        func rgba(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Int] {
            // Compare the encoded sRGB samples without a display profile conversion.
            var pixel = [0, 0, 0, 255]
            image.getPixel(&pixel, atX: x, y: y)
            return pixel
        }
        let black = [0, 0, 0, 255], blue = [53, 137, 254, 255]
        let plain = NSBitmapImageRep(cgImage: pixels)
        var outcome: CaptureOutcome?
        session.show([display], readScreens: { _ in [display.id: pixels] }) { outcome = $0 }
        let view = await visiblePanel(on: display).selector
        session.activate(view)
        view.selectAllArea()
        view.perform(.tool(.mosaic))
        let inline = view.editor.canvas!
        precondition(view.subviews.last?.isHidden == false && view.subviews.last !== inline)
        precondition(view.editor.mosaicStyle == .pixelated)
        view.editor.changeMosaic(.solid)
        inline.mouseDown(with: mouse(inline, .leftMouseDown, 63.25, 79.25))
        inline.mouseDragged(with: mouse(inline, .leftMouseDragged, 12.75, 10.75))
        session.finish(.copy)
        guard case .completed(let solid, .copy) = outcome else { fatalError("Missing solid mask") }
        precondition(solid.marks.count == 1 && solid.marks[0].mosaicStyle == .solid)
        studio.deliver(solid, to: .copy)
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            let copy = NSBitmapImageRep(data: board.data(forType: type)!)!
            for y in 9...80 {
                for x in 11...64 {
                    let inside = (12...63).contains(x) && (10...79).contains(y)
                    precondition(rgba(copy, x, y) == (inside ? black : rgba(plain, x, y)))
                }
            }
        }
        print("PASS solid masks cover every touched pixel in PNG and TIFF, including reverse fractional drags")

        let saved = await studio.recent[0].load()!
        studio.switchTo(saved)
        canvas.reset(to: saved)
        let drawingInk = editor.ink
        editor.choose(.select)
        canvas.mouseDown(with: mouse(canvas, .leftMouseDown, 20, 25))
        canvas.mouseUp(with: mouse(canvas, .leftMouseUp, 20, 25))
        precondition(editor.editingMosaic && editor.mosaicStyle == .solid && editor.isInkSelected(editor.swatch(at: 6)))
        editor.changeMosaic(.pixelated)
        precondition(saved.marks.count == 1 && masked(NSBitmapImageRep(cgImage: saved.photo.render(saved.marks)!), at: 17))
        editor.changeInk(editor.swatch(at: 4))
        func rendered() -> NSBitmapImageRep { NSBitmapImageRep(cgImage: saved.photo.render(saved.marks)!) }
        precondition(saved.marks.count == 1 && rgba(rendered(), 17, 42) == blue,
                     "Unexpected color \(rgba(rendered(), 17, 42)) for \(saved.marks[0].color)")
        saved.undo()
        precondition(!editor.editingMosaic && masked(rendered(), at: 17))
        saved.redo()
        precondition(rgba(rendered(), 17, 42) == blue)
        editor.choose(.arrow)
        precondition(editor.activeInk == drawingInk)
        editor.choose(.mosaic)
        precondition(editor.mosaicStyle == .solid && editor.isInkSelected(editor.swatch(at: 4)))
        editor.changeMosaic(.pixelated)
        canvas.mouseDown(with: mouse(canvas, .leftMouseDown, 35, 20))
        canvas.mouseDragged(with: mouse(canvas, .leftMouseDragged, 100, 60))
        canvas.mouseUp(with: mouse(canvas, .leftMouseUp, 100, 60))
        precondition(saved.marks.count == 2 && saved.marks[1].mosaicStyle == .pixelated)
        let overlap = rendered()
        precondition(rgba(overlap, 47, 42) == blue && masked(overlap, at: 81))
        precondition(saved.crop(to: CGRect(x: 20, y: 5, width: 90, height: 80), in: saved.photo))
        let png = rendered().representation(using: .png, properties: [:])!
        let cropped = NSBitmapImageRep(data: png)!
        precondition(rgba(cropped, 27, 37) == blue && masked(cropped, at: 61))
        studio.output(.pin)
        let pinned = NSBitmapImageRep(cgImage: studio.pins[0].pixels)
        precondition(rgba(pinned, 27, 37) == blue && masked(pinned, at: 61))
        studio.closePins()
        print("PASS solid mask selection, recoloring, undo, redo, separate ink, history, crop, pixelation overlap and pin")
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

        // Clipboard pin must read the injected pasteboard rather than .general,
        // and decode off the main actor without blocking the caller.
        let thumb = photo.pixels.cropping(to: CGRect(x: 0, y: 0, width: 64, height: 48))!
        let thumbPNG = NSBitmapImageRep(cgImage: thumb).representation(using: .png, properties: [:])!
        board.clearContents()
        let item = NSPasteboardItem()
        item.setData(thumbPNG, forType: .png)
        board.writeObjects([item])
        studio.clipboard(pin: true)
        for _ in 0..<300 where studio.pins.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        precondition(studio.pins.count == 1 && studio.pins[0].pixels.width == 64 && studio.pins[0].pixels.height == 48)
        studio.closePins()
        print("PASS clipboard pin uses the injected pasteboard and decodes asynchronously")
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

    @MainActor
    static func testFrozenDisplays(photo: Photo) async {
        let left = CaptureDisplay(id: 10, frame: CGRect(x: -5000, y: 0, width: 400, height: 240), scale: 1)
        let right = CaptureDisplay(id: 11, frame: CGRect(x: -4600, y: 60, width: 200, height: 120), scale: 2)
        let session = CaptureSession(visibleWindows: { [] })
        let alternate = photo.render([Mark(tool: .rectangle, color: .red, width: 8,
                                           points: [CGPoint(x: 10, y: 10), CGPoint(x: 100, y: 60)])])!
        var frames = [left.id: photo.pixels, right.id: alternate]
        var reads = 0
        var results = [CaptureOutcome]()
        session.show([left, right], readScreens: { displays in
            precondition(displays.map(\.id) == [left.id, right.id])
            reads += 1
            return frames
        }) { results.append($0) }
        let first = await visiblePanel(on: left).selector
        let second = await visiblePanel(on: right).selector
        precondition(reads == 1 && first.screen === photo.pixels && second.screen === alternate)
        // The desktop changes while the user is deciding which screen to capture.
        frames = [left.id: alternate, right.id: photo.pixels]
        session.activate(first)
        first.selectAllArea()
        let preview = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 240, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: preview)!.cgContext
        context.translateBy(x: 0, y: 240)
        context.scaleBy(x: 1, y: -1)
        frozenLayer(in: first).render(in: context)
        let top = preview.colorAt(x: 350, y: 15)!.usingColorSpace(.sRGB)!
        let bottom = preview.colorAt(x: 350, y: 200)!.usingColorSpace(.sRGB)!
        precondition(top.blueComponent > 0.9 && top.redComponent < 0.1 && bottom.redComponent > 0.9)
        session.activate(second)
        second.selectAllArea()
        precondition(first.selection.isEmpty && first.screen === photo.pixels)
        session.finish(.copy)
        guard case .completed(let shot, .copy) = results.last else { fatalError("Missing frozen display") }
        precondition(reads == 1 && shot.photo.pixels === alternate && shot.placement == right.frame)
        precondition(first.screen == nil && second.screen == nil)
        print("PASS both displays freeze before selection and retain their original pixels through display changes")

        session.show([left, right], recording: .gif, readScreens: { _ in
            reads += 1
            return frames
        }) { results.append($0) }
        let live = await visiblePanel(on: left).selector
        let other = await visiblePanel(on: right).selector
        session.activate(live)
        live.selectAllArea()
        precondition(reads == 1 && live.screen == nil && other.screen == nil)
        live.perform(.recordMode(nil))
        for _ in 0..<200 where session.recording != nil { await Task.yield() }
        precondition(reads == 2 && live.screen === alternate && other.screen === photo.pixels)
        live.perform(.recordMode(.mp4))
        precondition(live.screen == nil && other.screen == nil && live.layer?.contents == nil)
        frames[left.id] = photo.pixels
        live.perform(.recordMode(nil))
        for _ in 0..<200 where session.recording != nil { await Task.yield() }
        session.finish(.save)
        guard case .completed(let saved, .save) = results.last else { fatalError("Missing new frame") }
        precondition(reads == 3 && saved.photo.pixels === photo.pixels && saved.placement == left.frame)
        print("PASS recording stays live and returning to screenshots refreshes all display frames")

        var resume: CheckedContinuation<Void, Never>?
        session.show([left], readScreens: { _ in
            await withCheckedContinuation { resume = $0 }
            return [left.id: alternate]
        }) { results.append($0) }
        for _ in 0..<200 where resume == nil { await Task.yield() }
        precondition(!NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
        session.finish(nil)
        resume!.resume()
        await Task.yield()
        guard case .cancelled = results.last else { fatalError("Missing early cancellation") }
        session.show([left, right], readScreens: { _ in [left.id: alternate] }) { results.append($0) }
        for _ in 0..<200 where results.count < 4 { await Task.yield() }
        guard case .failed(CaptureError.display) = results.last else { fatalError("Missing display error") }
        precondition(results.count == 4 && !NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
        print("PASS late and incomplete frames never open an overlay or produce a shot")

        // Hold a read open while UI preparation runs. Cancelling it must not
        // let its setup or late completion touch the next capture.
        var events = [String]()
        let overlap = CaptureSession(visibleWindows: { events.append("windows"); return [] })
        var delayed: CheckedContinuation<Void, Never>?
        var outcomes = [CaptureOutcome]()
        overlap.show([left], readScreens: { _ in
            events.append("read")
            await withCheckedContinuation { delayed = $0 }
            return [left.id: alternate]
        }) { outcomes.append($0) }
        for _ in 0..<200 where events.count < 2 { await Task.yield() }
        precondition(events == ["read", "windows"] && delayed != nil)
        precondition(!NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
        overlap.finish(nil)
        overlap.show([right], readScreens: { _ in [right.id: photo.pixels] }) { outcomes.append($0) }
        let newPanel = await visiblePanel(on: right)
        delayed!.resume()
        for _ in 0..<10 { await Task.yield() }
        precondition(newPanel.isVisible && newPanel.selector.screen === photo.pixels && outcomes.count == 1)
        precondition(!NSApp.windows.contains { $0 is OverlayPanel && $0.frame == left.frame && $0.isVisible })
        overlap.finish(nil)
        precondition(outcomes.count == 2 && !newPanel.isVisible)
        print("PASS screen read starts before window lookup and cancelled preparation cannot disturb a later capture")
    }

    // Exercise the real panel without taking a screenshot or requesting screen access.
    @MainActor
    static func testSelection(photo: Photo) async {
        let session = CaptureSession()
        let offscreen = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 1024
        let frame = CGRect(x: offscreen, y: 0, width: 836, height: 470)
        let display = CaptureDisplay(id: 2, frame: frame, scale: 2)
        var results = [CaptureOutcome]()
        let pixels = photo.pixels.cropping(to: CGRect(x: 0, y: 0, width: 1672, height: 940))!
        var requests = [CGDirectDisplayID]()
        func start() async -> OverlayPanel {
            session.show([display], readScreens: { displays in
                precondition(!NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
                requests += displays.map(\.id)
                return [display.id: pixels]
            }) { results.append($0) }
            return await visiblePanel(on: display)
        }
        let window = await start()
        precondition(requests == [display.id])
        let view = window.contentView as! SelectorView
        precondition(window.animationBehavior == .none && !window.isOpaque && !window.hasShadow)
        precondition(window.frame == frame && view.bounds == display.bounds)
        precondition(view.subviews.isEmpty && view.region == nil)
        let layer = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 836, pixelsHigh: 470, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        func drawOverlay(over background: NSColor? = nil) {
            let context = NSGraphicsContext(bitmapImageRep: layer)!.cgContext
            context.clear(view.bounds)
            if let background {
                context.setFillColor(background.cgColor)
                context.fill(view.bounds)
            }
            context.translateBy(x: 0, y: frame.height)
            context.scaleBy(x: 1, y: -1)
            // Render the mask over transparency or a known desktop color.
            let root = frozenLayer(in: view)
            root.contents = nil
            root.render(in: context)
            root.contents = pixels
        }
        func red(_ x: Int) -> CGFloat {
            layer.colorAt(x: x, y: 180)!.usingColorSpace(.sRGB)!.redComponent
        }
        view.appearance = NSAppearance(named: .aqua)
        drawOverlay()
        let lightAlpha = layer.colorAt(x: 150, y: 180)!.alphaComponent
        precondition((0.40...0.45).contains(lightAlpha))
        let target = CGRect(x: 60, y: 60, width: 445, height: 240)
        view.hover = CaptureWindow(id: 51, pid: 10, name: "Test", frame: display.region(target)!.placement)
        drawOverlay(over: .white)
        precondition((0.80...0.90).contains(red(150)) && (0.53...0.63).contains(red(700)))
        view.appearance = NSAppearance(named: .darkAqua)
        let dark = NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1)
        drawOverlay()
        let initialAlpha = layer.colorAt(x: 700, y: 180)!.alphaComponent
        precondition(initialAlpha > lightAlpha + 0.08)
        drawOverlay(over: dark)
        precondition(red(700) < dark.redComponent * 0.55 && red(150) > red(700) + 0.03)
        view.hover = CaptureWindow(id: 52, pid: 10, name: "Full", frame: frame)
        drawOverlay(over: dark)
        precondition((0.105...0.135).contains(red(150)) && red(700) == red(150))
        view.hover = nil
        print("PASS light and dark mask contrast, including a hovered window filling the display")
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
        precondition(layer.colorAt(x: 150, y: 180)!.alphaComponent == 0)
        precondition(layer.colorAt(x: 700, y: 180)!.alphaComponent > initialAlpha)
        drawOverlay(over: dark)
        precondition(abs(red(150) - dark.redComponent) < 0.01 && red(700) < dark.redComponent * 0.5)
        let bar = view.subviews[0]
        precondition(!bar.isHidden && bar.frame.width > 260 && bar.frame.height >= 30 && view.bounds.contains(bar.frame))
        let overlayLayers = view.layer!.sublayers!
        drag(CGPoint(x: 100, y: 120), CGPoint(x: 130, y: 90))
        precondition(view.selection.origin == CGPoint(x: 90, y: 30))
        drawOverlay()
        precondition(layer.colorAt(x: 72, y: 180)!.alphaComponent > initialAlpha)
        precondition(layer.colorAt(x: 519, y: 180)!.alphaComponent == 0)
        precondition(view.layer!.sublayers == overlayLayers && (view.layer!.contents as AnyObject?) === pixels)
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
        guard case .completed(let quick, .pin) = results.first else { fatalError("Quick pin failed") }
        precondition(!window.isVisible && results.count == 1 && quick.marks.isEmpty)
        precondition(requests == [display.id] && quick.photo.size == CGSize(width: 400, height: 320))
        precondition(quick.placement == display.region(CGRect(x: 100, y: 40, width: 200, height: 160))!.placement)
        let expected = pixels.cropping(to: CGRect(x: 200, y: 80, width: 400, height: 320))!
        precondition(NSBitmapImageRep(cgImage: quick.photo.pixels).colorAt(x: 18, y: 20)
                     == NSBitmapImageRep(cgImage: expected).colorAt(x: 18, y: 20))
        let cancelWindow = await start()
        let cancelView = cancelWindow.contentView as! SelectorView
        session.activate(cancelView)
        cancelView.selectAllArea()
        session.finish(nil)
        guard case .cancelled = results.last else { fatalError("Expected cancellation") }
        precondition(!cancelWindow.isVisible && results.count == 2 && requests.count == 2 && cancelView.screen == nil)
        print("PASS quick pin crops the startup frame and cancel releases it without output")

        let overlay = await start()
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
        // The first stroke uses the selected part of the frozen display immediately.
        canvas.mouseDown(with: mouse(canvas, .leftMouseDown, 30, 25))
        canvas.mouseDragged(with: mouse(canvas, .leftMouseDragged, 100, 90))
        canvas.mouseUp(with: mouse(canvas, .leftMouseUp, 100, 90))
        let arrow = selector.markup.marks[0]
        precondition(arrow.tool == .arrow && arrow.start == CGPoint(x: 60, y: 50))
        precondition(arrow.end == CGPoint(x: 200, y: 180))
        precondition(key("z", flags: .command) && selector.markup.marks.isEmpty)
        precondition(key("z", flags: [.command, .shift]) && selector.markup.marks.count == 1)
        precondition(key("b") && selector.editor.tool == .pen)
        precondition(canvas.original.size == CGSize(width: 880, height: 460))
        precondition(requests.count == 3 && selector.screen === pixels)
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
        precondition(composed.width == 880 && requests.count == 3 && annotated.original === canvas.original)
        print("PASS inline Retina canvas, first stroke, shortcuts, text, undo, redo and one-image export")

        let next = await start()
        let fullView = next.contentView as! SelectorView
        session.activate(fullView)
        fullView.selectAllArea()
        fullView.perform(.tool(.mosaic))
        fullView.perform(.adjust)
        precondition(!fullView.isAnnotating && fullView.screen === pixels)
        fullView.perform(.tool(.rectangle))
        session.finish(.save)
        session.finish(.copy)
        guard case .completed(let saved, .save) = results.last else { fatalError("Full display save failed") }
        precondition(saved.original.pixels === pixels && requests.count == 4)
        precondition(saved.placement == display.frame && results.count == 4 && !next.isVisible)
        print("PASS readjustment and immediate save retain the same full display frame")

        let cancelled = await start()
        let cancelledView = cancelled.contentView as! SelectorView
        session.activate(cancelledView)
        cancelledView.selectAllArea()
        cancelledView.perform(.tool(.text))
        session.finish(nil)
        await Task.yield()
        guard case .cancelled = results.last else { fatalError("Late image after cancel") }
        precondition(results.count == 5 && !cancelled.isVisible)
        session.show([display], readScreens: { _ in throw CaptureError.permission }) { results.append($0) }
        for _ in 0..<100 where results.count < 6 { await Task.yield() }
        guard case .failed(CaptureError.permission) = results.last else { fatalError("Missing permission error") }
        precondition(results.count == 6 && !NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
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
        let label = click(CGPoint(x: view.picture.maxX - 2, y: view.picture.maxY - 2))
        type("项目 12 月 31 日", into: label)
        precondition(view.bounds.contains(label.frame))
        view.commitText()
        let edge = shot.marks.last!
        precondition(shot.marks.count == 2 && photo.extent.contains(edge.bounds))
        let rendered = NSBitmapImageRep(cgImage: photo.render([edge])!)
        let original = NSBitmapImageRep(cgImage: photo.pixels)
        var changed = false
        for y in Int(edge.bounds.minY)..<Int(edge.bounds.maxY) {
            for x in Int(edge.bounds.minX)..<Int(edge.bounds.maxX) {
                let a = rendered.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                let b = original.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                if abs(a.redComponent - b.redComponent) > 0.2 { changed = true; break }
            }
            if changed { break }
        }
        precondition(changed)
        shot.undo()
        print("PASS text entered at the bottom-right edge remains fully visible in rendered pixels")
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
        let unassigned: [Shortcut] = [.full, .scroll, .record, .togglePins, .pickColor]
        precondition([Shortcut.capture, .pinClipboard, .togglePins, .pickColor].map(\.rawValue) == [1, 2, 3, 4])
        precondition(settings.values[.capture] == KeyCombo(code: UInt32(kVK_ANSI_2), mask: UInt32(controlKey | cmdKey)))
        precondition(settings.values[.pinClipboard] == KeyCombo(code: UInt32(kVK_ANSI_3), mask: UInt32(controlKey | cmdKey)))
        precondition(unassigned.allSatisfy { settings.activeCombo(for: $0) == nil })
        func combination(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> KeyCombo? {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 2,
                                         windowNumber: 0, context: nil, characters: "s", charactersIgnoringModifiers: "s",
                                         isARepeat: false, keyCode: code)!
            return KeyCombo(event)
        }
        precondition(combination(1, []) == nil && combination(1, [.shift]) == nil)
        precondition(combination(49, [.command])?.reserved == true)
        precondition(combination(122, [.function])?.label == "F1")
        let custom = combination(1, [.option, .shift])!
        precondition(custom.label == "⌥⇧" + custom.menuKeyEquivalent.uppercased())
        let capture = settings.values[.capture]!
        precondition(!capture.menuKeyEquivalent.isEmpty && capture.menuModifiers == [.control, .command])
        precondition(!custom.menuKeyEquivalent.isEmpty && custom.menuModifiers == [.option, .shift])
        let f1 = combination(122, [.function])!
        precondition(f1.menuKeyEquivalent == String(NSEvent.SpecialKey.f1.unicodeScalar) && f1.menuModifiers.isEmpty)
        precondition(combination(123, [.control])?.menuKeyEquivalent == String(NSEvent.SpecialKey.leftArrow.unicodeScalar))
        precondition(combination(36, [.option])?.menuKeyEquivalent == "\r")
        precondition(combination(48, [.option])?.menuKeyEquivalent == "\t")
        precondition(combination(49, [.option])?.menuKeyEquivalent == " ")
        print("PASS native menu shortcuts for defaults, shifted letters, function keys, arrows, return, tab and space")
        settings.values[.capture] = custom
        settings.values[.pinClipboard] = nil
        struct PreviousSettings: Encodable { let values: [Shortcut: KeyCombo] }
        let previous = try! JSONEncoder().encode(PreviousSettings(values: settings.values))
        store.set(previous, forKey: "globalShortcuts")
        precondition(ShortcutSettings.load(store) == settings)
        let toggleKey = combination(21, [.control, .command])!
        let pickerKey = combination(23, [.control, .command])!
        precondition(settings.conflict(toggleKey, for: .capture) == nil)
        precondition(settings.conflict(pickerKey, for: .capture) == nil)
        settings.values[.togglePins] = toggleKey
        settings.values[.pickColor] = pickerKey
        settings.save(store)
        precondition(ShortcutSettings.load(store) == settings)
        precondition(settings.conflict(toggleKey, for: .capture) != nil)
        precondition(settings.conflict(pickerKey, for: .capture) != nil)
        print("PASS optional pin visibility and picker shortcuts, legacy omissions and saved bindings")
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
        let legacy = ShortcutSettings.load(store)
        precondition(legacy.values[.capture] == combination(19, [.option, .shift]))
        precondition(unassigned.allSatisfy { legacy.values[$0] == nil })
        store.set(3, forKey: "hotKeys")
        precondition(ShortcutSettings.load(store).values.isEmpty)
        print("PASS one default shortcut group, conflict detection, recording, clearing and persistence")

        var assigned = ShortcutSettings.standard
        assigned.values[.full] = f1
        assigned.values[.scroll] = custom
        assigned.values[.record] = combination(15, [.option, .control])
        assigned.values[.togglePins] = toggleKey
        assigned.values[.pickColor] = pickerKey
        assigned.disabled.insert(.scroll)
        assigned.save(store)
        let restored = Studio(shortcutStore: store)
        precondition(restored.shortcutLabel(.full) == "F1" && restored.shortcutLabel(.record) == assigned.values[.record]?.label)
        precondition(restored.shortcutLabel(.scroll).isEmpty && restored.shortcuts.values[.scroll] == custom)
        precondition(restored.shortcuts.conflict(f1, for: .record) == "已用于「全屏截图」")
        restored.restoreShortcuts()
        precondition(ShortcutSettings.load(store) == .standard)
        precondition(unassigned.allSatisfy { restored.shortcuts.values[$0] == nil })
        print("PASS optional shortcuts, persistence, conflicts and reset to two defaults")
    }

    @MainActor
    static func testShortcutLayouts() {
        // Query installed layouts without switching the user's input source.
        let sources = TISCreateInputSourceList(nil, true).takeRetainedValue() as! [TISInputSource]
        let cache = KeyCombo.LayoutCache()
        func layout(_ name: String) -> TISInputSource {
            sources.first {
                guard let id = TISGetInputSourceProperty($0, kTISPropertyInputSourceID) else { return false }
                return Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String == "com.apple.keylayout." + name
            }!
        }
        func key(_ code: Int, _ mask: Int = cmdKey) -> KeyCombo {
            KeyCombo(code: UInt32(code), mask: UInt32(mask))
        }
        let q = key(kVK_ANSI_Q)
        for name in ["Russian", "DVORAK-QWERTYCMD", "US"] {
            let source = layout(name)
            let plain = cache.name(for: key(kVK_ANSI_Q, optionKey), in: [source])!
            let command = cache.name(for: q, in: [source])!
            precondition((plain.lowercased() == "q") == (name == "US"))
            precondition(command.lowercased() == "q" && q.isReserved(commandKey: command))
            let c = key(kVK_ANSI_C)
            let copy = cache.name(for: c, in: [source])!
            precondition(copy.lowercased() == "c" && c.isReserved(commandKey: copy))
            precondition(cache.name(for: key(kVK_ANSI_Q, optionKey), in: [source]) == plain)
        }
        let french = layout("French")
        let z = key(kVK_ANSI_W, cmdKey | shiftKey)
        let redo = cache.name(for: z, in: [french])!
        precondition(redo.lowercased() == "z" && z.isReserved(commandKey: redo))
        precondition(key(kVK_ANSI_3, cmdKey | shiftKey).reserved)
        precondition(!key(kVK_ANSI_Q, cmdKey | controlKey).isReserved(commandKey: "q"))
        let reserved = key(kVK_Tab)
        precondition(ShortcutSettings.standard.conflict(reserved, for: .full) != nil)
        precondition(HotKeys().bind(ShortcutSettings(values: [.capture: reserved])) == [.capture])
        print("PASS Command layout switches, cached labels, AZERTY redo and reserved saved shortcuts")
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
    static func testSettingsHelp() async throws {
        let studio = Studio(shortcutStore: UserDefaults(suiteName: UUID().uuidString)!)
        studio.showSettings()
        let panel = studio.settingsPanel!
        defer { panel.close() }
        panel.contentView!.layoutSubtreeIfNeeded()
        func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
        func icon(_ text: String) -> NSImageView {
            let images = views(panel.contentView!).compactMap { $0 as? NSImageView }
            guard let image = images.first(where: { $0.accessibilityLabel()?.contains(text) == true }) else {
                fatalError("Missing settings help icon for \(text)")
            }
            precondition(image.action == nil && image.toolTip == nil)
            return image
        }
        func hints() -> [String] {
            (panel.childWindows ?? []).filter(\.isVisible).compactMap(\.contentView)
                .flatMap(views).compactMap { ($0 as? NSTextField)?.stringValue }
        }
        func hover(_ view: NSImageView, _ entered: Bool) {
            let event = NSEvent.enterExitEvent(with: entered ? .mouseEntered : .mouseExited,
                location: .zero, modifierFlags: [], timestamp: 1, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
            if entered { view.mouseEntered(with: event) }
            else { view.mouseExited(with: event) }
        }
        let cursor = icon("长截图隐藏指针")
        hover(cursor, true)
        hover(cursor, false)
        try await Task.sleep(for: .milliseconds(260))
        precondition(hints().isEmpty)
        for tip in [icon("取消勾选"), cursor, icon("设置窗口和贴图")] {
            hover(tip, true)
            precondition(hints().isEmpty)
            for _ in 0..<50 where hints().isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            precondition(hints() == [tip.accessibilityLabel()!] && panel.isKeyWindow)
            hover(tip, false)
            precondition(hints().isEmpty)
        }
        print("PASS settings help appears on short hover only, cancels on quick exit and hides on mouse leave")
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
        let covered = CGRect(x: 5, y: 5, width: 400, height: 210)
        let back = CaptureWindow(id: 51, pid: 11, name: "Back", frame: display.region(covered)!.placement)
        let clipped = CaptureWindow(id: 52, pid: 12, name: "Clipped", frame: screen.offsetBy(dx: 750, dy: -45))
        precondition(clipped.rect(on: display) == CGRect(x: 750, y: 45, width: 86, height: 425))
        var windows = [front, back]
        let session = CaptureSession(visibleWindows: { windows })
        let pixels = photo.pixels.cropping(to: CGRect(x: 0, y: 0, width: 1672, height: 940))!
        var reads = 0
        var outcome: CaptureOutcome?
        func open(_ mode: RecordingFormat?) async -> SelectorView {
            outcome = nil
            session.show([display], recording: mode, readScreens: { _ in
                reads += 1
                return [display.id: pixels]
            }) { outcome = $0 }
            return await visiblePanel(on: display).selector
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
        let view = await open(nil)
        session.updateHover(at: CGPoint(x: screen.minX + 10, y: screen.maxY - 10))
        precondition(view.hover == back && view.selection.isEmpty)
        session.updateHover(at: CGPoint(x: front.frame.midX, y: front.frame.midY))
        precondition(view.hover == front && view.region == nil && reads == 1 && view.screen === pixels)
        drag(view, dx: 1, dy: -0.5)
        precondition(view.selection == target && view.region?.window == front)
        precondition(reads == 1 && view.screen === pixels && view.region?.width == 980)
        precondition(view.region!.configuration(cursor: false).ignoreShadowsSingleWindow)
        let frozen = frozenLayer(in: view)
        for tool in Tool.allCases {
            view.perform(.tool(tool))
            precondition(view.isAnnotating && view.editor.canvas!.frame == target)
            precondition(frozenLayer(in: view) === frozen && reads == 1)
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
        view.markup.put(Mark(tool: .mosaic, color: NSColor.black.withAlphaComponent(0.2), width: 5,
                             points: [CGPoint(x: 80, y: 80), CGPoint(x: 200, y: 200)], mosaicStyle: .solid))
        let solid = drawMarkup()
        precondition(solid.colorAt(x: 110, y: 110)!.alphaComponent == 1)
        precondition(solid.colorAt(x: 250, y: 110)!.alphaComponent == 0)
        view.perform(.undo)
        view.perform(.adjust)
        precondition(frozenLayer(in: view) === frozen)
        print("PASS tool switching reuses the frozen layer and draws only markup above it")
        drag(view, dx: 12.5, dy: -3.5)
        precondition(view.region?.window == nil && view.screen === pixels && view.selection.size == target.size)
        view.clear()
        drag(view, dx: 85, dy: 60)
        precondition(view.region?.window == nil && view.selection == CGRect(x: 140, y: 125, width: 85, height: 60))
        view.perform(.recordMode(.defaultFormat))
        precondition(view.subviews.filter { !$0.isHidden }.count == 1)
        view.perform(.startRecording)
        guard case .record(let area, .gif) = outcome else { fatalError("Expected GIF region") }
        precondition(area.window == nil && area.sourceRect == view.selection && reads == 1)
        let other = await open(.defaultFormat)
        drag(other)
        precondition(session.recording == .gif)
        other.perform(.recordMode(.mp4))
        other.perform(.tool(.pen))
        precondition(!other.isAnnotating)
        session.startRecording()
        guard case .record(let window, .mp4) = outcome else { fatalError("Expected window recording") }
        precondition(window.window == front && window.sourceRect == target && reads == 1)
        print("PASS hover z-order, click-to-window, window annotation, manual override and recording handoff")
        let next = await open(.defaultFormat)
        drag(next)
        session.startRecording()
        guard case .record(_, .gif) = outcome else { fatalError("MP4 should only apply to one recording") }
        print("PASS default GIF for selection and direct recording, one-time MP4 override")

        let windowView = await open(nil)
        drag(windowView)
        windowView.perform(.crop)
        windowView.editor.crop?.begin(at: CGPoint(x: 40, y: 30), scale: 0.5)
        windowView.editor.crop?.update(to: CGPoint(x: 680, y: 410))
        windowView.editor.crop?.end()
        precondition(windowView.editor.applyCrop())
        let kept = CGRect(x: target.minX + 20, y: target.minY + 15, width: 320, height: 190)
        precondition(windowView.visibleSelection == kept && windowView.editor.canvas?.frame == kept)
        session.finish(.copy)
        guard case .completed(let cropped, .copy) = outcome else { fatalError("Expected a cropped window") }
        precondition(cropped.placement == display.region(kept)?.placement && cropped.photo.size == CGSize(width: 640, height: 380))
        precondition(reads == 2 && cropped.title == "窗口截图")
        print("PASS window crop uses the startup frame, preserving original content and offset on screen")

        // Click on an exposed corner of the back window, then manually drag
        // the same rectangle. The front window must be in both outputs.
        let clicked = await open(nil)
        drag(clicked, x: 10, y: 10)
        precondition(clicked.region?.window == back && clicked.selection == covered)
        session.finish(.copy)
        guard case .completed(let automatic, .copy) = outcome else { fatalError("Missing window copy") }
        let manual = await open(nil)
        drag(manual, x: covered.minX, y: covered.minY, dx: covered.width, dy: covered.height)
        precondition(manual.region?.window == nil && manual.selection == covered)
        session.finish(.copy)
        guard case .completed(let dragged, .copy) = outcome else { fatalError("Missing region copy") }
        precondition(reads == 4 && automatic.placement == dragged.placement)
        precondition(automatic.photo.pixels.dataProvider!.data! as Data == dragged.photo.pixels.dataProvider!.data! as Data)
        let overlap = NSBitmapImageRep(cgImage: automatic.photo.pixels).colorAt(x: 300, y: 200)
        precondition(overlap == NSBitmapImageRep(cgImage: pixels).colorAt(x: 310, y: 210))
        print("PASS clicking an obscured window and dragging its bounds yield identical visible pixels")

        let tracked = await open(nil)
        drag(tracked)
        let moved = CaptureWindow(id: front.id, pid: front.pid, name: front.name,
                                  frame: display.region(CGRect(x: 480, y: 40, width: 300, height: 240))!.placement)
        windows = [moved]
        tracked.perform(.recordMode(.gif))
        precondition(tracked.region?.window == moved && tracked.region?.placement == moved.frame)
        let resized = CaptureWindow(id: front.id, pid: front.pid, name: front.name,
                                    frame: display.region(CGRect(x: 40, y: 65, width: 320, height: 200))!.placement)
        windows = [resized]
        tracked.perform(.recordMode(nil))
        for _ in 0..<200 where session.recording != nil { await Task.yield() }
        precondition(tracked.region?.window == resized && tracked.selection == resized.rect(on: display))
        session.finish(.copy)
        guard case .completed(let refreshed, .copy) = outcome else { fatalError("Missing refreshed window") }
        precondition(refreshed.placement == resized.frame && refreshed.photo.size == CGSize(width: 640, height: 400))

        let reused = CaptureWindow(id: front.id, pid: front.pid + 1, name: "Other", frame: front.frame)
        let departed = CaptureWindow(id: front.id, pid: front.pid, name: front.name, frame: screen.offsetBy(dx: 900, dy: 0))
        for replacement in [[], [reused], [departed]] {
            windows = [front]
            let missing = await open(.gif)
            drag(missing)
            windows = replacement
            missing.perform(.recordMode(nil))
            for _ in 0..<200 where session.recording != nil { await Task.yield() }
            session.finish(.copy)
            precondition(missing.region == nil && outcome == nil && session.recording == nil)
            session.finish(nil)
        }
        windows = [front]
        let fixed = await open(.gif)
        drag(fixed, dx: 155, dy: 90)
        let areaBeforeSwitch = fixed.selection
        windows = [moved]
        fixed.perform(.recordMode(nil))
        for _ in 0..<200 where session.recording != nil { await Task.yield() }
        precondition(fixed.region?.window == nil && fixed.selection == areaBeforeSwitch && fixed.screen === pixels)
        print("PASS mode changes follow moved windows, clear lost targets and preserve manual regions")

        drag(fixed, x: 800, y: 430)
        precondition(fixed.region == nil)
        let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                                   windowNumber: fixed.window!.windowNumber, context: nil, characters: "\t",
                                   charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
        for _ in 0..<2 {
            precondition(session.handleKey(tab) && fixed.subviews.allSatisfy(\.isHidden))
        }
        drag(fixed, dx: 140, dy: 80)
        precondition(fixed.subviews.contains { !$0.isHidden })
        session.finish(nil)
        print("PASS Tab cannot reopen a toolbar after clearing the selection")

        let fullWindow = CaptureWindow(id: 54, pid: 14, name: "Full", frame: screen)
        windows = [fullWindow]
        let hover = await open(nil)
        let top = CGPoint(x: screen.midX, y: screen.maxY)
        let above = screen.offsetBy(dx: 0, dy: screen.height)
        precondition(screen.containsScreenPoint(top) && !above.containsScreenPoint(top))
        precondition(!screen.containsScreenPoint(CGPoint(x: screen.maxX, y: screen.maxY)))
        session.updateHover(at: top)
        precondition(hover.hover == fullWindow)
        session.updateHover(at: CGPoint(x: screen.midX, y: screen.minY))
        precondition(hover.hover == nil)
        session.finish(nil)
        print("PASS the top pixel row belongs to exactly one display and highlights the window under it")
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

        studio.addPin(shot, pixels: photo.pixels)
        let old = studio.pins[0]
        try await waitForFront(old)
        try await studio.captureSelection(restoreEditor: false) {
            precondition(!old.isVisible)
            return .cancelled
        }
        try await waitForFront(old)
        studio.togglePins()
        try await studio.captureSelection(restoreEditor: false) { .cancelled }
        precondition(studio.pinsHidden && !old.isVisible)
        studio.togglePins()
        try await waitForFront(old)
        try await studio.captureSelection(restoreEditor: false) {
            precondition(!old.isVisible)
            return .completed(Shot("New pin", photo: photo, placement: rect), .pin)
        }
        let latest = studio.pins.last!
        precondition(studio.pins.count == 2 && old.isVisible && old.frame == latest.frame)
        try await waitForFront(latest)
        try await studio.captureSelection(restoreEditor: false, includeOwnWindows: true) {
            precondition(old.isVisible)
            return .cancelled
        }
        precondition(old.isVisible)
        studio.dismissHoveredPin(at: point)
        precondition(studio.pins.count == 1 && studio.pins.first === old)
        print("PASS capture restores prior visibility and places a new pin above an overlapping old pin")
        print("PASS keeping OreoShot windows keeps pins visible through capture")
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
