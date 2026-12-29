import AppKit
import ScreenCaptureKit
import SwiftUI
import Combine

enum Destination { case edit, pin, copy, save }

extension NSView {
    func registerCursor(_ cursor: NSCursor, in rect: CGRect) {
        // AppKit raises an exception for CGRect.null (its origin is infinite).
        guard !rect.isEmpty, !rect.isInfinite, rect.minX.isFinite, rect.minY.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite else { return }
        let clipped = rect.intersection(bounds)
        guard !clipped.isEmpty else { return }
        addCursorRect(clipped, cursor: cursor)
    }
}

// WindowServer returns front-to-back metadata. Hovering never reads screen pixels.
struct CaptureWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let name: String
    let frame: CGRect // Global AppKit coordinates

    @MainActor
    static func visible() -> [CaptureWindow] {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.02,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width >= 40, rect.height >= 24 else { return nil }
            let frame = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
            return CaptureWindow(id: id, pid: pid, name: info[kCGWindowOwnerName as String] as? String ?? "窗口", frame: frame)
        }
    }

    func rect(on display: CaptureDisplay) -> CGRect {
        CGRect(x: frame.minX - display.frame.minX, y: display.frame.maxY - frame.maxY,
               width: frame.width, height: frame.height).intersection(display.bounds)
    }
}

struct CaptureDisplay {
    let id: CGDirectDisplayID
    let frame: CGRect
    let scale: CGFloat

    @MainActor
    static var connected: [CaptureDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return nil }
            return CaptureDisplay(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
        }
    }

    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }

    func region(_ selection: CGRect) -> CaptureRegion? {
        let clipped = selection.intersection(bounds)
        guard !clipped.isEmpty else { return nil }
        let toPixels = CGAffineTransform(scaleX: scale, y: scale)
        let pixels = clipped.applying(toPixels).integral.intersection(bounds.applying(toPixels))
        return CaptureRegion(display: self, sourceRect: pixels.applying(toPixels.inverted()))
    }
}

struct CaptureRegion {
    let display: CaptureDisplay
    // SelectorView and ScreenCaptureKit both use display-local points measured from the top left.
    let sourceRect: CGRect
    var window: CaptureWindow?

    var placement: CGRect {
        CGRect(x: display.frame.minX + sourceRect.minX, y: display.frame.maxY - sourceRect.maxY,
               width: sourceRect.width, height: sourceRect.height)
    }

    var width: Int { Int((sourceRect.width * display.scale).rounded()) }
    var height: Int { Int((sourceRect.height * display.scale).rounded()) }

    func configuration(cursor: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        if window == nil { config.sourceRect = sourceRect }
        else {
            config.ignoreShadowsSingleWindow = true
            config.scalesToFit = true
        }
        config.width = width
        config.height = height
        config.showsCursor = cursor
        return config
    }

    func filter() async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        if let window {
            guard let target = content.windows.first(where: {
                $0.windowID == window.id && $0.owningApplication?.processID == window.pid
            }) else { throw CaptureError.windowClosed }
            return SCContentFilter(desktopIndependentWindow: target)
        }
        guard let target = content.displays.first(where: { $0.displayID == display.id }) else {
            throw CaptureError.display
        }
        let own = content.applications.filter { $0.processID == getpid() }
        if own.isEmpty {
            let windows = content.windows.filter { $0.owningApplication?.processID == getpid() }
            return SCContentFilter(display: target, excludingWindows: windows)
        }
        return SCContentFilter(display: target, excludingApplications: own, exceptingWindows: [])
    }

    func capture(cursor: Bool) async throws -> CGImage {
        let filter = try await filter()
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration(cursor: cursor))
    }
}

enum CaptureError: LocalizedError {
    case display, permission, windowClosed, crop
    var errorDescription: String? {
        switch self {
        case .display: "显示器已断开，请重新选择。"
        case .permission: "尚未获得录屏权限。"
        case .windowClosed: "选中的窗口已关闭或不再可见，请重新选择。"
        case .crop: "未能裁切图片，请重新选择范围。"
        }
    }
}

final class OverlayPanel: NSPanel {
    init(display: CaptureDisplay, owner: CaptureSession) {
        super.init(contentRect: display.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        animationBehavior = .none
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        acceptsMouseMovedEvents = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = SelectorView(display, owner: owner)
        setFrame(display.frame, display: false, animate: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

enum CaptureOutcome {
    case cancelled
    case completed(Shot, Destination)
    case record(CaptureRegion, RecordingFormat)
    case failed(Error)
}

@MainActor
final class CaptureSession {
    typealias ReadImage = (CaptureRegion) async throws -> Photo

    private var panels = [OverlayPanel]()
    private weak var current: SelectorView?
    private var monitor: Any?
    private var displayObserver: NSObjectProtocol?
    private var completion: ((CaptureOutcome) -> Void)?
    private var readImage: ReadImage?
    private var captureTask: Task<Void, Never>?
    private var pendingOutput: (action: Destination, edits: Markup, crop: CGRect?)?

    private(set) var windows = [CaptureWindow]()
    var recording: RecordingFormat?

    func show(_ displays: [CaptureDisplay], windows: [CaptureWindow] = [], recording: RecordingFormat? = nil,
              readImage: @escaping ReadImage,
              then: @escaping (CaptureOutcome) -> Void) {
        self.windows = windows
        self.recording = recording
        self.readImage = readImage
        completion = then
        displayObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(nil) }
        }
        for display in displays {
            let panel = OverlayPanel(display: display, owner: self)
            panel.orderFrontRegardless()
            panels.append(panel)
            if display.frame.contains(NSEvent.mouseLocation) {
                current = panel.contentView as? SelectorView
                panel.makeKey()
            }
        }
        updateHover(at: NSEvent.mouseLocation)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { [weak self] event in
            guard let self else { return event }
            if event.type == .mouseMoved {
                self.updateHover(at: NSEvent.mouseLocation)
                return event
            }
            return self.handleKey(event) ? nil : event
        }
    }

    func updateHover(at global: CGPoint) {
        guard !windows.isEmpty, current?.selection.isEmpty != false, pendingOutput == nil else { return }
        let target = windows.first { $0.frame.contains(global) }
        for panel in panels {
            (panel.contentView as? SelectorView)?.hover = panel.frame.contains(global) ? target : nil
        }
    }

    func startRecording() {
        guard pendingOutput == nil, let recording, let region = current?.region,
              current?.isAnnotating == false else { return }
        let size = recording.dimensions(region)
        guard size.width >= 16, size.height >= 16 else { NSSound.beep(); return }
        end(.record(region, recording))
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if pendingOutput != nil {
            if event.keyCode == 53 { finish(nil) }
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        if let text = current?.window?.firstResponder as? NSTextView {
            // Leave ordinary input, Return, Esc and marked text to the field editor.
            guard command else { return false }
            switch key {
            case "a": text.selectAll(nil)
            case "c": text.copy(nil)
            case "x": text.cut(nil)
            case "v": text.paste(nil)
            case "z": if shift { text.undoManager?.redo() } else { text.undoManager?.undo() }
            case "s": finish(.save)
            case "p": finish(.pin)
            default: return false
            }
            return true
        }
        if let editor = current?.editor, editor.crop != nil {
            switch event.keyCode {
            case 53: editor.cancelCrop()
            case 36, 76: editor.applyCrop()
            case 48: current?.toggleToolbar()
            default:
                switch key {
                case "c": finish(.copy)
                case "s": finish(.save)
                case "p": finish(.pin)
                default: return !command || key != "q"
                }
            }
            return true
        }
        switch event.keyCode {
        case 53: finish(nil)
        case 36, 76:
            if recording != nil { startRecording() } else { finish(.copy) }
        case 48: current?.toggleToolbar()
        case 51, 117: current?.markup.deleteSelection()
        case 49:
            if let view = panels.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.contentView as? SelectorView,
               activate(view), !view.isAnnotating {
                view.selectAllArea()
            }
        default:
            if recording != nil { return !command }
            switch key {
            case "p": finish(.pin)
            case "c": finish(.copy)
            case "s": finish(.save)
            case "k" where command: current?.perform(.crop)
            case "z" where command: current?.perform(shift ? .redo : .undo)
            default:
                if !command, let tool = Tool.allCases.first(where: { $0.captureKey.lowercased() == key }) {
                    current?.perform(.tool(tool))
                } else {
                    return command && key != "q"
                }
            }
        }
        return true
    }

    @discardableResult
    func activate(_ view: SelectorView) -> Bool {
        guard pendingOutput == nil else { return false }
        if view !== current {
            guard current?.isAnnotating != true else { return false }
            discardImage()
            current?.clear()
            current = view
        }
        return true
    }

    func discardImage() {
        captureTask?.cancel()
        captureTask = nil
        pendingOutput = nil
    }

    // Freeze a window on click or a manual region on first markup/output.
    // All subsequent annotation and output use the same frame.
    func freeze(_ view: SelectorView) {
        guard let region = view.region, view === current, view.background == nil,
              captureTask == nil, let readImage else { return }
        captureTask = Task { [weak self, weak view] in
            do {
                try Task.checkCancellation()
                let photo = try await readImage(region)
                guard !Task.isCancelled, let self, let view, self.current === view else { return }
                self.captureTask = nil
                if let output = self.pendingOutput {
                    if let crop = output.crop, crop != photo.extent, !output.edits.crop(to: crop, in: photo) {
                        self.end(.failed(CaptureError.crop))
                        return
                    }
                    let shot = Shot(region.window == nil ? "区域截图" : "窗口截图", photo: photo, edits: output.edits, placement: region.placement)
                    self.end(.completed(shot, output.action))
                } else {
                    view.background = photo
                    view.needsDisplay = true
                    view.editor.canvas?.installBackground(photo)
                }
            } catch {
                if !Task.isCancelled { self?.end(.failed(error)) }
            }
        }
    }

    func finish(_ action: Destination?) {
        guard let action else { end(.cancelled); return }
        guard recording == nil, pendingOutput == nil, let view = current, let region = view.region else { return }
        view.editor.canvas?.commitText()
        guard let photo = view.background else {
            pendingOutput = (action, Markup(copying: view.markup), view.editor.crop?.rect)
            freeze(view)
            return
        }
        if view.editor.crop != nil && !view.editor.applyCrop() { return }
        let shot = Shot(region.window == nil ? "区域截图" : "窗口截图", photo: photo, edits: view.markup, placement: region.placement)
        end(.completed(shot, action))
    }

    private func end(_ outcome: CaptureOutcome) {
        guard let callback = completion else { return }
        completion = nil
        discardImage()
        readImage = nil
        windows.removeAll()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver); self.displayObserver = nil }
        panels.forEach { $0.close() }
        panels.removeAll()
        current = nil
        callback(outcome)
    }
}

final class SelectorView: NSView {
    private let screenInfo: CaptureDisplay
    var hover: CaptureWindow? {
        didSet { if hover != oldValue { needsDisplay = true } }
    }
    private var selectedWindow: CaptureWindow?
    var region: CaptureRegion? {
        var result = screenInfo.region(selection)
        result?.window = selectedWindow
        return result
    }
    private weak var owner: CaptureSession?
    let editor = Editor()
    private(set) var markup = Markup()
    var background: Photo?
    var isAnnotating: Bool { editor.canvas != nil }
    private var observers = Set<AnyCancellable>()
    private var actionBar: NSView?
    private var hasRecordBar = false
    private var hasCropBar = false
    private var cropFromSelection = false
    private var styleBar: NSView?
    private var customPosition: CGPoint?
    private var toolbarHidden = false
    private(set) var selection = CGRect.zero
    // The original region stays fixed for the entire capture. Cropping changes
    // only the frozen canvas, never the region requested from ScreenCaptureKit.
    var visibleSelection: CGRect {
        guard let crop = markup.cropRect else { return selection }
        let scale = 1 / screenInfo.scale
        return crop.applying(CGAffineTransform(scaleX: scale, y: scale))
            .offsetBy(dx: selection.minX, dy: selection.minY)
    }
    private enum Drag {
        case pick(from: CGPoint, window: CaptureWindow?)
        case resize(from: CGPoint)
        case move(CGRect, from: CGPoint)
    }
    private var operation = Drag.resize(from: .zero)
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(_ display: CaptureDisplay, owner: CaptureSession) {
        self.screenInfo = display
        self.owner = owner
        super.init(frame: display.bounds)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        super.resetCursorRects()
        registerCursor(.crosshair, in: bounds)
        // Very narrow selections are valid, but have no interior beyond the handles.
        if !isAnnotating && selection.width > 12 && selection.height > 12 {
            registerCursor(.openHand, in: selection.insetBy(dx: 6, dy: 6))
        }
        for bar in [actionBar, styleBar].compactMap({ $0 }) where !bar.isHidden {
            registerCursor(.arrow, in: bar.frame)
        }
    }

    private var corners: [CGPoint] {
        [CGPoint(x: selection.minX, y: selection.minY), CGPoint(x: selection.maxX, y: selection.minY),
         CGPoint(x: selection.maxX, y: selection.maxY), CGPoint(x: selection.minX, y: selection.maxY)]
    }

    override func draw(_ dirtyRect: NSRect) {
        // ScreenCaptureKit excludes our entire app, including the mask and tools.
        let tint = NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 0.20)
        let region = self.region
        (region == nil ? tint : NSColor.black.withAlphaComponent(0.01)).setFill()
        dirtyRect.fill(using: .copy)
        if let region {
            let selection = visibleSelection
            let shade = NSBezierPath(rect: bounds)
            shade.windingRule = .evenOdd
            shade.appendRect(selection)
            tint.withAlphaComponent(0.22).setFill()
            shade.fill()
            if !isAnnotating, let background {
                background.image.draw(in: selection, from: .zero, operation: .sourceOver,
                                      fraction: 1, respectFlipped: true, hints: nil)
            }
            NSColor.white.setStroke()
            let line = NSBezierPath(rect: selection)
            line.lineWidth = 1.5
            line.stroke()
            for point in corners where !isAnnotating {
                NSColor.white.setFill()
                NSBezierPath(ovalIn: CGRect(origin: point, size: .zero).insetBy(dx: -4, dy: -4)).fill()
            }
            let source = selectedWindow.map { String($0.name.prefix(18)) + "  ·  " } ?? ""
            let width = markup.croppedPhoto?.pixels.width ?? region.width
            let height = markup.croppedPhoto?.pixels.height ?? region.height
            label("\(source)\(width) × \(height)", at: CGPoint(x: selection.minX, y: max(6, selection.minY - 35)))
        } else {
            if let hover {
                let rect = hover.rect(on: screenInfo)
                if !rect.isEmpty {
                    NSColor.black.withAlphaComponent(0.01).setFill()
                    rect.fill(using: .copy)
                    NSColor(srgbRed: 0.41, green: 0.51, blue: 1, alpha: 1).setStroke()
                    let path = NSBezierPath(rect: rect)
                    path.lineWidth = 3
                    path.stroke()
                }
            }
            let title = owner?.recording == nil ? "截图" : "录屏"
            let hint = hover.map {
                screenInfo.frame.contains($0.frame) ? "单击选择 " + String($0.name.prefix(20)) : "单击选择本屏可见区域"
            } ?? "单击选择窗口"
            label("\(title)    ·    \(hint)    ·    拖动框选    ·    空格 全屏    ·    Esc 取消",
                  at: CGPoint(x: bounds.midX, y: 70), centered: true)
        }
    }

    private func label(_ string: String, at origin: CGPoint, centered: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ]
        let size = (string as NSString).size(withAttributes: attrs)
        let width = size.width + 22
        let x = centered ? origin.x - width / 2 : min(origin.x, bounds.width - width - 5)
        let frame = CGRect(x: x, y: origin.y, width: width, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 7, yRadius: 7).fill()
        (string as NSString).draw(at: CGPoint(x: x + 11, y: frame.minY + 6), withAttributes: attrs)
    }

    private func releaseWindow() {
        if selectedWindow != nil {
            owner?.discardImage()
            selectedWindow = nil
            background = nil
            needsDisplay = true
        }
    }

    func clear() {
        releaseWindow()
        hover = nil
        selection = .zero
        customPosition = nil
        toolbarHidden = false
        actionBar?.isHidden = true
        styleBar?.isHidden = true
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    func selectAllArea() {
        clear()
        selection = bounds
        showActions()
    }

    override func mouseDown(with event: NSEvent) {
        guard owner?.activate(self) == true, !isAnnotating else { return }
        window?.makeKey()
        customPosition = nil
        let anchor = convert(event.locationInWindow, from: nil)
        if !selection.isEmpty, let index = corners.firstIndex(where: { hypot($0.x - anchor.x, $0.y - anchor.y) < 10 }) {
            operation = .resize(from: corners[(index + 2) % 4])
        } else if selection.contains(anchor) {
            if event.clickCount == 2 && owner?.recording == nil { owner?.finish(.copy); return }
            operation = .move(selection, from: anchor)
        } else {
            let window = owner?.windows.first { $0.rect(on: screenInfo).contains(anchor) }
            operation = .pick(from: anchor, window: window)
            clear()
            hover = window
        }
        actionBar?.isHidden = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isAnnotating, owner?.activate(self) == true else { return }
        let previous = selection
        let p = convert(event.locationInWindow, from: nil).limited(to: bounds)
        switch operation {
        case .pick(let anchor, let candidate):
            if candidate != nil && hypot(p.x - anchor.x, p.y - anchor.y) < 3 { return }
            hover = nil
            operation = .resize(from: anchor)
            selection = screenInfo.region(CGRect(between: anchor, and: p))?.sourceRect ?? .zero
        case .resize(let fixed):
            selection = screenInfo.region(CGRect(between: fixed, and: p))?.sourceRect ?? .zero
        case .move(let initial, let anchor):
            // Round only the translation. Outward rounding of the whole rect
            // would grow it on every fractional mouse event.
            let scale = screenInfo.scale
            let dx = ((p.x - anchor.x) * scale).rounded() / scale
            let dy = ((p.y - anchor.y) * scale).rounded() / scale
            let limits = CGRect(x: bounds.minX, y: bounds.minY,
                                width: bounds.width - initial.width, height: bounds.height - initial.height)
            let origin = initial.offsetBy(dx: dx, dy: dy).origin.limited(to: limits)
            selection = CGRect(origin: origin, size: initial.size)
        }
        if previous != selection { releaseWindow() }
        if previous.isEmpty || selection.isEmpty {
            needsDisplay = true
        } else if previous != selection {
            // Only the old/new selection, handles and size label can have changed.
            let changed = previous.union(selection)
            setNeedsDisplay(changed.insetBy(dx: -6, dy: -6))
            for rect in [previous, selection] {
                setNeedsDisplay(CGRect(x: rect.minX - 160, y: max(0, rect.minY - 38), width: 320, height: 45))
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard !isAnnotating, owner?.activate(self) == true else { return }
        if case .pick(_, let candidate?) = operation {
            hover = nil
            selection = screenInfo.region(candidate.rect(on: screenInfo))?.sourceRect ?? .zero
            // A clipped window has a different aspect ratio. Keep the selected visible area.
            if screenInfo.frame.contains(candidate.frame) {
                selectedWindow = candidate
                if owner?.recording == nil { owner?.freeze(self) }
            }
        }
        if selection.width < 2 || selection.height < 2 { clear() }
        else { showActions() }
    }

    func perform(_ command: CaptureCommand) {
        switch command {
        case .recordMode(let format):
            guard !isAnnotating, owner?.activate(self) == true else { return }
            owner?.recording = format
            if selectedWindow != nil {
                owner?.discardImage()
                background = nil
                if format == nil { owner?.freeze(self) }
            }
            showActions()
        case .startRecording: owner?.startRecording()
        case .crop, .tool:
            guard owner?.recording == nil, editor.crop == nil, let region, owner?.activate(self) == true else { return }
            let fromSelection = !isAnnotating
            if !isAnnotating {
                let canvas = DrawingView(region: region, markup: markup, editor: editor)
                canvas.cropModeChanged = { [weak self] in self?.updateCrop() }
                editor.canvas = canvas
                if let background { canvas.installBackground(background) }
                addSubview(canvas, positioned: .below, relativeTo: actionBar)
                canvas.wantsLayer = true
                // AppKit hosts the floating canvas directly, so the standalone
                // editor's SwiftUI update cycle is not involved here.
                markup.objectWillChange.sink { [weak canvas] _ in canvas?.needsDisplay = true }
                    .store(in: &observers)
                owner?.freeze(self)
            }
            if case .tool(let tool) = command {
                editor.choose(tool)
                window?.makeFirstResponder(editor.canvas)
                if let canvas = editor.canvas { window?.invalidateCursorRects(for: canvas) }
                showActions()
            } else {
                cropFromSelection = fromSelection
                if fromSelection { editor.choose(.select) }
                editor.beginCrop()
            }
        case .adjust:
            guard isAnnotating, owner?.activate(self) == true else { return }
            editor.canvas?.commitText()
            guard markup.marks.isEmpty, markup.cropRect == nil, editor.crop == nil else { return }
            if selectedWindow == nil {
                owner?.discardImage()
                background = nil
            }
            observers.removeAll()
            editor.canvas?.removeFromSuperview()
            editor.canvas = nil
            markup = Markup()
            actionBar?.removeFromSuperview()
            actionBar = nil
            showActions()
        case .undo:
            editor.canvas?.commitText()
            let previous = markup.cropRect
            markup.undo()
            if previous != markup.cropRect { updateCrop() }
        case .redo:
            editor.canvas?.commitText()
            let previous = markup.cropRect
            markup.redo()
            if previous != markup.cropRect { updateCrop() }
        case .cancel: owner?.finish(nil)
        case .output(let target): owner?.finish(target)
        }
    }

    private func updateCrop() {
        if editor.crop == nil && cropFromSelection {
            cropFromSelection = false
            if markup.cropRect == nil {
                perform(.adjust)
                return
            }
        }
        editor.canvas?.frame = visibleSelection
        customPosition = nil
        showActions()
    }

    func toggleToolbar() {
        guard actionBar != nil else { return }
        toolbarHidden.toggle()
        positionBars()
    }

    private func showActions() {
        // The session can switch modes on a different display. Refresh both the
        // toolbar type and the output dimensions when this panel becomes active.
        if owner?.recording != nil || hasRecordBar || hasCropBar != (editor.crop != nil) {
            actionBar?.removeFromSuperview()
            actionBar = nil
        }
        hasRecordBar = owner?.recording != nil
        hasCropBar = editor.crop != nil
        if actionBar == nil, hasCropBar {
            let bar = NSHostingView(rootView: CropControls(editor: editor, move: moveBar).environment(\.colorScheme, .dark))
            addSubview(bar)
            actionBar = bar
        } else if actionBar == nil, let format = owner?.recording, let region {
            let bar = NSHostingView(rootView: RecordBar(format: format, region: region) { [weak self] in
                self?.perform($0)
            })
            addSubview(bar)
            actionBar = bar
        } else if actionBar == nil {
            let bar = NSHostingView(rootView: CaptureBar(editor: editor, markup: markup, command: { [weak self] in
                self?.perform($0)
            }, move: moveBar))
            addSubview(bar)
            actionBar = bar
        }
        if isAnnotating && styleBar == nil {
            let bar = NSHostingView(rootView: CaptureStyles(editor: editor))
            addSubview(bar)
            styleBar = bar
        }
        toolbarHidden = false
        positionBars()
        needsDisplay = true
    }

    private var moveBar: (CGSize) -> Void {
        { [weak self] delta in
            guard let self, let origin = self.actionBar?.frame.origin else { return }
            self.customPosition = CGPoint(x: origin.x + delta.width, y: origin.y + delta.height)
            self.positionBars()
        }
    }

    private func positionBars() {
        guard let bar = actionBar else { return }
        let size = bar.fittingSize
        let selection = visibleSelection
        let styles = isAnnotating && !hasCropBar && editor.tool != .mosaic
            && (editor.tool != .select || !markup.marks.isEmpty)
        let extraHeight = styles ? (styleBar?.fittingSize.height ?? 0) + 5 : 0
        let below = selection.maxY + 10
        let above = selection.minY - size.height - 10
        let bottom = bounds.maxY - 8 - size.height
        // Reserve room for the style strip before selecting a tool so the main
        // bar stays put and the palette opens away from the image when possible.
        let reserve: CGFloat = 41
        let proposedY: CGFloat
        if below + reserve <= bottom { proposedY = below }
        else if above - reserve >= 8 { proposedY = above }
        else if below <= bottom { proposedY = below }
        else if above >= 8 { proposedY = above }
        else { proposedY = bottom - 12 }
        let x = max(8, min(bounds.maxX - size.width - 8, customPosition?.x ?? selection.maxX - size.width))
        let y = max(8, min(bottom, customPosition?.y ?? proposedY))
        let stylesAbove = y + extraHeight > bottom || (y == above && y > extraHeight + 8)
        bar.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        bar.isHidden = toolbarHidden
        if let styleBar {
            let styleSize = styleBar.fittingSize
            let sy = stylesAbove ? y - extraHeight : bar.frame.maxY + 5
            let sx = min(bounds.maxX - styleSize.width - 8, x + 52)
            styleBar.frame = CGRect(origin: CGPoint(x: sx, y: max(8, sy)), size: styleSize)
            styleBar.isHidden = !styles || toolbarHidden
        }
        window?.invalidateCursorRects(for: self)
    }

    override func rightMouseDown(with event: NSEvent) {
        if editor.crop != nil { editor.cancelCrop() }
        else { owner?.finish(nil) }
    }
}
