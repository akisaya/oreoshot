import AppKit
import CoreVideo
import SwiftUI

extension Regression {
    // Deliberately odd dimensions exercise row padding. Use the same BGRA
    // buffers as ScreenCaptureKit, with document coordinates measured from top.
    static func scrollBuffer(width: Int, height: Int, pixel: (Int, Int) -> UInt32) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess)
        let frame = buffer!
        CVPixelBufferLockBaseAddress(frame, [])
        let base = CVPixelBufferGetBaseAddress(frame)!
        for y in 0..<height {
            let row = (base + y * CVPixelBufferGetBytesPerRow(frame)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width { row[x] = pixel(x, y) }
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        return frame
    }

    static func testScrollPixels() throws {
        let w = 251, h = 323, header = 47, footer = 29
        func content(_ x: Int, _ y: Int) -> UInt32 {
            var value = UInt32(y &* 931 + x) &* 0x45d9f3b
            value = (value ^ (value >> 16)) &* 0x45d9f3b
            return value | 0xff000000
        }
        func expected(_ x: Int, _ y: Int, _ start: Int, _ height: Int) -> UInt32 {
            if y < header { return content(x, 5000 + y) }
            if y >= height - footer { return content(x, 6000 + height - y) }
            return content(x, start + y - header)
        }
        func frame(_ pos: Int) -> CVPixelBuffer {
            scrollBuffer(width: w, height: h) { x, y in expected(x, y, pos, h) }
        }
        func check(_ stitcher: ScrollStitcher, start: Int, end: Int) throws {
            let image = try stitcher.result()
            precondition(image.width == w && image.height == h + end - start)
            let data = image.dataProvider!.data!
            let p = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UInt32.self)
            for y in 0..<image.height {
                for x in 0..<w {
                    precondition(p[y*w+x] == expected(x, y, start, image.height), "Bad join at \(x), \(y)")
                }
            }
        }
        let stitcher = try ScrollStitcher(width: w, height: h)
        func append(_ pos: Int, _ status: ScrollStatus) throws {
            let result = try stitcher.append(frame(pos))
            precondition(result == status, "At \(pos) expected \(status), got \(result)")
        }
        try append(400, .ready)
        try append(400, .ready)
        try append(354, .revisiting)
        try check(stitcher, start: 400, end: 400)
        try append(401, .added)
        try append(455, .added)
        try append(618, .added)
        try append(583, .revisiting)
        try append(1317, .lost)
        try check(stitcher, start: 400, end: 618)
        try append(672, .added)
        try append(580, .revisiting)
        try append(130, .lost)
        try check(stitcher, start: 400, end: 672)
        try append(672, .added)
        try append(704, .added)
        try check(stitcher, start: 400, end: 704)
        let thumb = stitcher.preview()!
        precondition(thumb.width <= 288 && thumb.height <= 1120)
        let original = try stitcher.result()
        precondition(thumb.dataProvider!.data! as Data == original.dataProvider!.data! as Data)
        let narrow = try ScrollStitcher(width: 101, height: 640)
        _ = try narrow.append(scrollBuffer(width: 101, height: 640, pixel: content))
        let tail = narrow.preview()!
        let full = try narrow.result()
        precondition(tail.width == 101 && tail.height == 606)
        precondition(tail.dataProvider!.data! as Data == (full.dataProvider!.data! as Data).suffix(606 * 101 * 4))
        print("PASS unscaled previews preserve all pixels and crop narrow images to their newest rows")
        // Preview keeps the top-down orientation and stays opaque.
        let colors = try ScrollStitcher(width: 300, height: 400)
        let halves = scrollBuffer(width: 300, height: 400) { _, y in y < 200 ? 0xff0000ee : 0xffee0000 }
        let first = try colors.append(halves)
        precondition(first == .ready)
        let sample = colors.preview()!
        let raw = sample.dataProvider!.data!
        let samplePixels = UnsafeRawPointer(CFDataGetBytePtr(raw)!).assumingMemoryBound(to: UInt32.self)
        precondition(sample.width == 288 && sample.height == 384)
        precondition(samplePixels[0] == 0xff0000ee
                     && samplePixels[(sample.height - 1) * sample.width] == 0xffee0000)
        // Exercise both grids on the same pattern. Integer-size cells give
        // an exact per-channel mean, including truncation of fractional values.
        for n in [2, 4] {
            let grid = try ScrollStitcher(width: 288 * n, height: 120 * n)
            _ = try grid.append(scrollBuffer(width: grid.width, height: grid.viewport, pixel: content))
            let scaled = grid.preview()!
            precondition(scaled.width == 288 && scaled.height == 120)
            let data = scaled.dataProvider!.data!
            let values = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UInt32.self)
            for y in 0..<scaled.height {
                for x in 0..<scaled.width {
                    var red = 0, green = 0, blue = 0
                    for dy in 0..<n {
                        for dx in 0..<n {
                            let pixel = content(x * n + dx, y * n + dy)
                            red += Int(pixel >> 16 & 255)
                            green += Int(pixel >> 8 & 255)
                            blue += Int(pixel & 255)
                        }
                    }
                    let count = n * n
                    let expected = 0xff000000 | UInt32(red / count) << 16 | UInt32(green / count) << 8 | UInt32(blue / count)
                    precondition(values[y * scaled.width + x] == expected)
                }
            }
        }
        print("PASS 2x2 and 4x4 preview sampling matches the exact mean of each BGRA cell")
        print("PASS pixel-exact downward joins, pinned header/footer, ignored backtracking, gap and recovery")

        let capped = try ScrollStitcher(width: w, height: h, pixelLimit: w * (h + 51))
        _ = try capped.append(frame(0))
        _ = try capped.append(frame(40))
        let over = try capped.append(frame(65))
        precondition(over == .limit)
        try check(capped, start: 0, end: 40)
        do {
            _ = try capped.append(scrollBuffer(width: w - 1, height: h) { _, _ in 0 })
            fatalError("Resized frame was accepted")
        } catch ScrollError.pixels {}
        precondition(!ScrollStitcher.supports(width: 20, height: 200))
        precondition(!ScrollStitcher.supports(width: 5000, height: 16000))
        print("PASS bounded storage, oversize and frame size change preserve last good image")

        for periodic in [true, false] {
            let ambiguous = try ScrollStitcher(width: w, height: h)
            for offset in [0, 39, 45, 132] {
                let pattern = scrollBuffer(width: w, height: h) { x, y in
                    periodic ? content(x, (y + offset) % 31) : 0xffffffff
                }
                _ = try ambiguous.append(pattern)
                precondition(ambiguous.height == h)
            }
        }
        print("PASS flat and repeating frames cannot fabricate scroll distance")
        // Light alternating stripes account for most changed pixels. Only
        // the row numbers and right-hand column distinguish similar entries.
        let list = try ScrollStitcher(width: w, height: h)
        func listPixel(_ x: Int, _ y: Int) -> UInt32 {
            let line = y / 30, row = y % 30
            if (8..<21).contains(row) {
                let id = x > 155 ? line : line % 7
                if (24...114).contains(x) || (180...212).contains(x),
                   content(x / 2, id * 100 + row / 2) % 5 < 2 { return 0xff202124 }
            }
            return line.isMultiple(of: 2) ? 0xfff5f4fa : 0xffffffff
        }
        for pos in [0, 2, 26, 93, 145, 222, 317, 363] {
            let buffer = scrollBuffer(width: w, height: h) { x, y in
                if x >= w - 8 { return y > pos / 2 && y < pos / 2 + 60 ? 0xff999999 : 0xffffffff }
                return listPixel(x, y + pos)
            }
            let state = try list.append(buffer)
            precondition(list.height == h + pos, "Wrong list offset \(pos): \(state)")
        }
        let listImage = try list.result()
        let png = ImageExport().encode(listImage)!
        let decoded = NSBitmapImageRep(data: png)!
        precondition(decoded.pixelsWide == w && decoded.pixelsHigh == listImage.height)
        var components = [Int](repeating: 0, count: decoded.samplesPerPixel)
        for y in 0..<listImage.height {
            decoded.getPixel(&components, atX: 199, y: y)
            let rgb = listPixel(199, y)
            precondition(components.prefix(3).elementsEqual([Int(rgb >> 16 & 255), Int(rgb >> 8 & 255), Int(rgb & 255)]))
        }
        print("PASS alternating list rows, repeated labels, moving scrollbar and stitched PNG round trip")
    }

    @MainActor static func testScrollSelection(photo: Photo) async throws {
        let bounds = CGRect(x: -7200, y: 200, width: 400, height: 240)
        let display = CaptureDisplay(id: 99, frame: bounds, scale: 1)
        let target = CaptureWindow(id: 80, pid: 8, name: "Reader", frame: bounds)
        let session = CaptureSession(visibleWindows: { [target] })
        var result: CaptureOutcome?
        func select(_ scrolling: Bool) async -> SelectorView {
            result = nil
            session.show([display], scrolling: scrolling, readScreens: { _ in [display.id: photo.pixels] }) { result = $0 }
            let view = await visiblePanel(on: display).selector
            precondition(session.activate(view))
            view.selectAllArea()
            return view
        }
        let menu = await select(true)
        menu.perform(.tool(.pen))
        session.finish(.copy)
        precondition(result == nil && !menu.isAnnotating)
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: menu.window!.windowNumber, context: nil, characters: "\r",
                                     charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        precondition(session.handleKey(enter))
        guard case .scroll(let region, let menuTarget, .automatic, let transition) = result else {
            fatalError("Missing menu long capture")
        }
        precondition(region.sourceRect == display.bounds && menuTarget == target)
        precondition(menu.window?.isVisible == true && menu.screen === photo.pixels)
        var steps = 0
        let driver = ScrollDriver(hasControlAccess: { true }, target: { _, _ in
            precondition(menu.window?.isVisible != true && menu.screen == nil)
            return target
        }, post: { _, pid in
            precondition(pid == target.pid)
            steps += 1
        })
        let automatic = ScrollCapture(region: region, target: target, mode: .automatic,
                                      transition: transition, driver: driver)
        precondition(steps == 0)
        automatic.update(ScrollProgress(status: .ready, height: region.height, thumbnail: nil))
        precondition(automatic.automatic == .running)
        for _ in 0..<100 where steps == 0 { try await Task.sleep(for: .milliseconds(10)) }
        precondition(steps == 1 && menu.screen == nil && menu.window?.isVisible != true)
        automatic.stop(keep: false)
        let manual = await select(false)
        manual.perform(.chooseScrollMode)
        precondition(session.selectingScroll && result == nil && manual.screen === photo.pixels)
        let chooser = manual.subviews.first { $0 is NSHostingView<ScrollSelectionBar> }!
        let barFrame = manual.window!.convertToScreen(manual.convert(chooser.frame, to: nil))
        manual.perform(.startScrolling(.manual))
        guard case .scroll(let area, let manualTarget, .manual, let handoff) = result, manualTarget == target else {
            fatalError("Manual selection did not preserve the window for later automatic scrolling")
        }
        let capture = ScrollCapture(region: area, target: target, mode: .manual, transition: handoff)
        let panel = ScrollPanel(capture: capture)
        precondition(barFrame == panel.frame)
        precondition(manual.window?.isVisible == true && manual.screen === photo.pixels
                     && manual.layer?.contents != nil)
        capture.update(ScrollProgress(status: .ready, height: area.height, thumbnail: nil))
        precondition(manual.window?.ignoresMouseEvents == true && manual.layer?.contents == nil)
        for _ in 0..<100 where manual.window?.isVisible == true { try await Task.sleep(for: .milliseconds(10)) }
        precondition(manual.window?.isVisible != true && manual.screen == nil)
        panel.dismiss()
        print("PASS selection stays through first frame, matched controls and auto-start after overlay dismissal")
        for code in [36, 5] {
            let keys = await select(code == 36)
            let text = code == 36 ? "\r" : "G"
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0,
                                       windowNumber: keys.window!.windowNumber, context: nil, characters: text,
                                       charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code))!
            precondition(session.handleKey(key))
            guard case .scroll(let area, _, .manual, let pending) = result else {
                fatalError("Shift shortcut should start manual")
            }
            let cancelled = ScrollCapture(region: area, target: target, mode: .manual, transition: pending)
            keys.perform(.cancel)
            precondition(cancelled.stopping && !cancelled.canFinish)
            pending.dismiss()
            precondition(keys.screen == nil && keys.window?.isVisible != true)
        }
        print("PASS manual scroll button, Shift-Return, Shift-G and automatic Return")
        let view = await select(false)
        view.perform(.tool(.arrow))
        view.perform(.chooseScrollMode)
        precondition(!session.selectingScroll)
        view.perform(.startScrolling(.automatic))
        precondition(result == nil && view.isAnnotating)
        view.perform(.adjust)
        view.clear()
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: view.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let p = CGPoint(x: 30, y: 30), q = CGPoint(x: 58, y: 80)
        view.mouseDown(with: mouse(.leftMouseDown, p))
        view.mouseDragged(with: mouse(.leftMouseDragged, q))
        view.mouseUp(with: mouse(.leftMouseUp, q))
        view.perform(.startScrolling(.automatic))
        precondition(session.selectingScroll && result == nil && view.screen === photo.pixels)
        view.perform(.recordMode(nil))
        precondition(!session.selectingScroll && view.screen === photo.pixels)
        view.clear()
        view.mouseDown(with: mouse(.leftMouseDown, p))
        view.mouseUp(with: mouse(.leftMouseUp, p))
        precondition(view.region?.window == target)
        let g = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                 windowNumber: view.window!.windowNumber, context: nil, characters: "g",
                                 charactersIgnoringModifiers: "g", isARepeat: false, keyCode: 5)!
        precondition(session.handleKey(g))
        guard case .scroll(let crop, let scrollTarget, .automatic, let keyboard) = result else {
            fatalError("Missing toolbar long capture")
        }
        keyboard.dismiss()
        precondition(scrollTarget == target)
        let config = ScrollCapture(region: crop, target: scrollTarget, mode: .automatic).configuration
        precondition(crop.window == nil && config.sourceRect == display.bounds)
        precondition(config.width == 400 && config.height == 240 && !config.showsCursor && !config.capturesAudio)
        let screen = CGRect(x: -1920, y: -150, width: 1440, height: 900)
        for clip in [screen.insetBy(dx: 300, dy: 30), screen.insetBy(dx: 0, dy: 110),
                     screen.offsetBy(dx: 500, dy: 0).intersection(screen), screen] {
            let placement = ScrollLayout(clip: clip, screen: screen)
            precondition(screen.contains(placement.bar) && screen.contains(placement.preview))
            precondition(!placement.bar.intersects(placement.preview))
            precondition(clip == screen || !placement.bar.intersects(clip))
            precondition(!placement.showPreview || !placement.preview.intersects(clip))
            precondition(placement.showPreview == (clip.width < screen.width))
            precondition(!placement.bar.contains(CGPoint(x: clip.midX, y: clip.midY)))
        }
        print("PASS long capture menu, G, annotation guard, small regions, fixed window bounds and HUD placement")

        let studio = Studio()
        let host = NSHostingView(rootView: Workspace(studio: studio))
        let window = NSWindow(contentRect: CGRect(x: -8200, y: 300, width: 900, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close(); studio.clearHistory() }
        let pixels = CGContext(data: nil, width: 600, height: 3600, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
        for _ in 0..<2 {
            let shot = Shot("长截图", photo: Photo(pixels.makeImage()!))
            studio.editor.fitWidthOnOpen = shot.id
            studio.deliver(shot, to: .edit)
            for _ in 0..<100 where studio.editor.fitWidthOnOpen != nil {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
            guard let canvas = studio.editor.canvas else { fatalError("Missing long image editor") }
            precondition(canvas.markup === shot && abs(canvas.picture.minY - 16) < 0.1 && canvas.picture.width == 600)
            precondition(studio.recent.first?.id == shot.id)
            studio.editor.setZoom(1)
        }
        print("PASS long captures enter history and open at the top on new and reused editor canvases")
    }
}

extension Regression {
    @MainActor static func testAutoScroll() async throws {
        let display = CaptureDisplay.connected.first!
        let region = display.region(CGRect(x: 70.5, y: 100.5, width: 230.5, height: 300))!
        let target = CaptureWindow(id: 41, pid: 7, name: "Book",
                                   frame: region.placement.insetBy(dx: -22, dy: -16).offsetBy(dx: 11, dy: 6))
        var window: CaptureWindow? = target
        var allowed = false
        var events = [CGEvent]()
        var settingsOpened = 0
        let driver = ScrollDriver(hasControlAccess: { allowed }, openControlSettings: { settingsOpened += 1 }, target: { p, includeOwn in
            precondition(!includeOwn)
            precondition(p == CGPoint(x: region.placement.midX, y: region.placement.midY))
            return window
        }, post: { event, pid in
            precondition(pid == target.pid)
            events.append(event)
        })
        let capture = ScrollCapture(region: region, target: target, mode: .automatic, driver: driver)
        func update(_ height: Int, _ status: ScrollStatus) {
            capture.update(ScrollProgress(status: status, height: height, thumbnail: nil))
        }
        func wait(_ predicate: () -> Bool) async throws {
            for _ in 0..<200 where !predicate() { try await Task.sleep(for: .milliseconds(10)) }
            precondition(predicate())
        }
        capture.toggleAutomatic()
        capture.stop()
        precondition(!capture.stopping && !capture.canFinish && events.isEmpty)
        let first = ScrollProgress(status: .ready, height: region.height, thumbnail: nil)
        var checks = 0
        var manualEvents = [CGEvent]()
        let manualDriver = ScrollDriver(hasControlAccess: { checks += 1; return true }, target: { _, _ in target },
                                        post: { event, pid in
            precondition(pid == target.pid)
            manualEvents.append(event)
        })
        let manual = ScrollCapture(region: region, target: target, mode: .manual, driver: manualDriver)
        manual.update(first)
        manual.update(ScrollProgress(status: .added, height: region.height + 30, thumbnail: nil))
        precondition(manual.automatic == .manual && manual.canFinish && checks == 0 && manualEvents.isEmpty)
        manual.toggleAutomatic()
        try await wait { manualEvents.count == 1 }
        precondition(checks == 1 && manual.automatic == .running)
        func checkLocalInput(_ event: CGEvent) {
            let source = CGEventSource(event: event)!
            let hardware: CGEventFilterMask = [.permitLocalMouseEvents, .permitLocalKeyboardEvents,
                                               .permitSystemDefinedEvents]
            precondition(event.type == .scrollWheel && source.localEventsSuppressionInterval == 0)
            precondition(NSEvent(cgEvent: event)?.windowNumber == Int(target.id))
            precondition(event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1)
            for state: CGEventSuppressionState in [.eventSuppressionStateSuppressionInterval,
                                                    .eventSuppressionStateRemoteMouseDrag] {
                precondition(source.getLocalEventsFilterDuringSuppressionState(state).isSuperset(of: hardware))
            }
        }
        checkLocalInput(manualEvents[0])
        manual.toggleAutomatic()
        manual.update(ScrollProgress(status: .added, height: region.height + 60, thumbnail: nil))
        try await Task.sleep(for: .milliseconds(210))
        precondition(manual.automatic == .manual && manualEvents.count == 1 && manual.canFinish)
        manual.stop()
        print("PASS manual capture without permission request and seamless manual/auto/manual handoff")

        let denied = ScrollCapture(region: region, target: target, mode: .automatic, driver: driver)
        denied.update(first)
        precondition(denied.automatic == .permission && denied.showsPermissionAlert && !denied.canToggle)
        denied.handleEscape()
        precondition(!denied.showsPermissionAlert && denied.automatic == .manual && denied.canFinish)
        denied.update(ScrollProgress(status: .added, height: region.height + 70, thumbnail: nil))
        denied.toggleAutomatic()
        precondition(denied.showsPermissionAlert && settingsOpened == 0 && events.isEmpty)
        denied.openControlSettings()
        precondition(!denied.showsPermissionAlert && settingsOpened == 1 && denied.canToggle)
        precondition(denied.progress?.height == region.height + 70 && events.isEmpty)
        allowed = true
        denied.toggleAutomatic()
        try await wait { events.count == 1 }
        precondition(denied.automatic == .running && !denied.showsPermissionAlert)
        denied.stop(keep: false)
        events.removeAll()
        print("PASS missing control access prompts on start and retry, Escape keeps the capture and settings are opt-in")
        window = CaptureWindow(id: 22, pid: 3, name: "Cover", frame: target.frame)
        let covered = ScrollCapture(region: region, target: target, mode: .automatic, driver: driver)
        covered.update(first)
        precondition(covered.automatic == .windowChanged && !covered.showsPermissionAlert && events.isEmpty)
        window = target
        update(region.height, .ready)
        precondition(capture.automatic == .running)
        update(region.height, .ready)
        precondition(capture.automatic == .running)
        try await wait { !events.isEmpty }
        let center = CGPoint(x: region.placement.midX - target.frame.minX,
                             y: target.frame.maxY - region.placement.midY)
        precondition(events[0].location == center && events[0].flags.isEmpty)
        precondition(events[0].getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -50)
        try await Task.sleep(for: .milliseconds(250))
        precondition(events.count == 1)
        update(region.height + 100, .added)
        try await wait { events.count == 2 }
        capture.toggleAutomatic()
        try await Task.sleep(for: .milliseconds(210))
        precondition(capture.automatic == .manual && events.count == 2)
        capture.toggleAutomatic()
        try await wait { events.count == 3 }
        precondition(events.allSatisfy { $0.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -50 })
        window = nil
        update(region.height + 150, .added)
        try await wait { capture.automatic == .windowChanged }
        precondition(events.count == 3)
        window = target
        capture.toggleAutomatic()
        try await wait { capture.automatic == .stationary }
        precondition(events.count == 4)
        update(region.height + 150, .lost)
        capture.toggleAutomatic()
        precondition(capture.automatic != .running)
        update(region.height + 190, .added)
        capture.toggleAutomatic()
        capture.stop(keep: false)
        try await Task.sleep(for: .milliseconds(80))
        precondition(capture.stopping && events.count == 4)
        events.forEach(checkLocalInput)
        print("PASS automatic scroll events leave mouse and keyboard input enabled across pauses and resumes")
        print("PASS downward-only first-frame start, consent, pacing, pause, window lock, end detection and cancellation")
    }
}
