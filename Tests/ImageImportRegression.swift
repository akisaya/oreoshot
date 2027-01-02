import AppKit

extension Regression {
    @MainActor static func testImageImports(photo: Photo) async throws {
        let board = NSPasteboard.withUniqueName()
        let studio = Studio(imagePasteboard: board)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer {
            studio.closePins()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: file)
        }
        let sample = photo.pixels.cropping(to: CGRect(x: 0, y: 0, width: 80, height: 60))!
        let png = sample.encoded(as: .png)!
        let tiff = sample.encoded(as: .tiff)!
        try png.write(to: file)
        var presentations = 0
        studio.start { presentations += 1 }

        func paste() async -> CGImage {
            let previous = presentations
            studio.clipboard(pin: false)
            precondition(studio.busy && studio.editorImport != nil)
            await studio.editorImport?.value
            precondition(!studio.busy && studio.editorImport == nil && presentations == previous + 1)
            return studio.current!.photo.pixels
        }
        board.clearContents()
        precondition(board.setString(file.absoluteString, forType: .fileURL))
        let fromFile = await paste()
        precondition(fromFile.width == 80 && fromFile.height == 60)
        board.clearContents()
        board.setString("https://example.invalid/image.png", forType: .fileURL)
        var remote = ClipboardImageReader(board)
        precondition(remote.next() == nil)
        print("PASS clipboard imports a local image file URL and ignores web URLs")

        func pdf(_ width: Int, _ height: Int) -> Data {
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: width, height: height)
            let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
            context.beginPDFPage(nil)
            context.setFillColor(NSColor.red.cgColor)
            context.fill(box)
            context.setFillColor(NSColor.blue.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
            context.endPDFPage()
            context.closePDF()
            return data as Data
        }
        board.clearContents()
        board.setData(pdf(100, 70), forType: .pdf)
        let page = await paste()
        precondition(page.width == 200 && page.height == 140)
        let rep = NSBitmapImageRep(cgImage: page)
        precondition(rep.colorAt(x: 5, y: 5)!.usingColorSpace(.sRGB)!.redComponent > 0.9)
        precondition(rep.colorAt(x: 5, y: 135)!.usingColorSpace(.sRGB)!.blueComponent > 0.9)
        precondition(ImageInput.pdf(pdf(5001, 5000)).decode() == nil)
        print("PASS clipboard PDF orientation, Retina dimensions and pixel budget before allocation")

        let item = NSPasteboardItem()
        item.setData(Data([1, 2, 3]), forType: .png)
        item.setData(tiff, forType: .tiff)
        board.clearContents()
        precondition(board.writeObjects([item]))
        let fallback = await paste()
        precondition(fallback.width == 80 && fallback.height == 60)
        var stale = ClipboardImageReader(board)
        guard case .bitmap(let corrupt) = stale.next() else { fatalError("Missing first representation") }
        precondition(corrupt == Data([1, 2, 3]))
        board.clearContents()
        board.setData(png, forType: .png)
        precondition(stale.next() == nil)
        var pngOnly = ClipboardImageReader(board)
        precondition(pngOnly.next() != nil && pngOnly.next() == nil, "Avoid AppKit's synthesized TIFF")
        print("PASS clipboard falls back from malformed PNG to TIFF without using a subsequent copy")

        let delegate = Application(studio: studio)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let before = presentations
        let history = studio.recent.map(\.id)
        for pasteToEditor in [false, true] {
            studio.window = window
            if pasteToEditor { studio.clipboard(pin: false) }
            else { studio.open(file) }
            let pending = studio.editorImport!
            delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
            precondition(pending.isCancelled && studio.editorImport == nil && !studio.busy)
            await pending.value
            precondition(presentations == before && studio.recent.map(\.id) == history)
        }
        studio.open(file)
        await studio.editorImport?.value
        precondition(studio.current?.title == file.lastPathComponent && presentations == before + 1)
        studio.clipboard(pin: true)
        studio.parkEditor()
        for _ in 0..<300 where studio.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(studio.pins.count == 1 && !studio.busy && presentations == before + 1)
        print("PASS import cancellation on editor close, reopening a file and independent clipboard pins")
    }
}
