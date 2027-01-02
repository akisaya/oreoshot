import AppKit
import ScreenCaptureKit
import SwiftUI
import Combine

enum Destination { case edit, pin, copy, save, compress }

extension CGRect {
    // Global AppKit Y increases upwards. A shared edge belongs to the
    // display or window whose top edge (first pixel row) is under the pointer.
    func containsScreenPoint(_ point: CGPoint) -> Bool {
        minX <= point.x && point.x < maxX && minY < point.y && point.y <= maxY
    }
}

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

extension NSUserInterfaceItemIdentifier {
    static let captureOverlay = NSUserInterfaceItemIdentifier("studio.oreoshot.captureOverlay")
}

// Screenshot/recording UI must never end up in capture output. Other
// OreoShot windows (editor, settings, pins) can remain visible when the user
// chooses not to hide OreoShot during capture.
enum CaptureOverlayWindows {
    @MainActor
    static func visibleNumbers() -> Set<CGWindowID> {
        Set(NSApp.windows.filter { $0.isVisible && $0.identifier == .captureOverlay }
            .map { CGWindowID($0.windowNumber) })
    }
}

// WindowServer returns front-to-back metadata. Hovering never reads screen pixels.
struct CaptureWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let name: String
    let frame: CGRect // Global AppKit coordinates

    @MainActor
    static func visible(includeOwnWindows: Bool = false) -> [CaptureWindow] {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        let own = getpid()
        let excludedOverlays = includeOwnWindows ? CaptureOverlayWindows.visibleNumbers() : []
        // Pins live above layer zero. Admit only our visible pins at that level
        // and keep WindowServer's order so clicks cannot fall through a pin.
        let pins: Set<CGWindowID> = includeOwnWindows ? Set(NSApp.windows.compactMap {
            guard $0 is PinWindow, $0.isVisible else { return nil }
            return CGWindowID(exactly: $0.windowNumber)
        }) : []
        return list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  (includeOwnWindows ? !excludedOverlays.contains(id) : pid != own) else { return nil }
            let isPin = pid == own && pins.contains(id)
            guard isPin || info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.02,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  isPin || (rect.width >= 40 && rect.height >= 24) else { return nil }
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

    @MainActor
    static func snapshots(_ displays: [CaptureDisplay], cursor: Bool,
                          includeOwnWindows: Bool = false) async throws -> [CGDirectDisplayID: CGImage] {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permission }
        let content = try await displayContent(for: displays)
        try Task.checkCancellation()
        let excluded = includeOwnWindows ? CaptureOverlayWindows.visibleNumbers() : []
        // Start all displays together and wait for every frame before showing any panel.
        return try await withThrowingTaskGroup(of: (CGDirectDisplayID, CGImage).self) { group in
            for display in displays {
                guard let region = display.region(display.bounds) else { throw CaptureError.display }
                let filter = try region.filter(in: content, includeOwnWindows: includeOwnWindows,
                                               excludedWindowIDs: excluded)
                group.addTask {
                    let image = try await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: region.configuration(cursor: cursor)
                    )
                    return (display.id, image)
                }
            }
            var images = [CGDirectDisplayID: CGImage]()
            for try await (id, image) in group { images[id] = image }
            return images
        }
    }

    // Display filters only need the displays and our own app/windows. Window
    // hit testing already has a separate, ordered list from WindowServer.
    private static func displayContent(for displays: [CaptureDisplay]) async throws -> SCShareableContent {
        if #available(macOS 14.4, *),
           let content = try? await SCShareableContent.currentProcess,
           displays.allSatisfy({ display in content.displays.contains { $0.displayID == display.id } }) {
            return content
        }
        try Task.checkCancellation()
        return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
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

    // The selection is already aligned to backing pixels, including half points on Retina.
    func photo(from screen: CGImage) throws -> Photo {
        let rect = sourceRect.applying(CGAffineTransform(scaleX: display.scale, y: display.scale))
        if rect == CGRect(x: 0, y: 0, width: screen.width, height: screen.height) {
            return Photo(screen)
        }
        // CGImage.cropping retains the entire display buffer. Give pins, the
        // clipboard and history only the pixels inside the selected area.
        guard let crop = screen.cropping(to: rect), crop.width == width, crop.height == height,
              let space = screen.colorSpace,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CaptureError.crop
        }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(crop, in: CGRect(origin: .zero, size: rect.size))
        guard let image = context.makeImage() else { throw CaptureError.crop }
        return Photo(image)
    }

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

    @MainActor
    func filter(includeOwnWindows: Bool = false) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        return try filter(in: content, includeOwnWindows: includeOwnWindows,
                          excludedWindowIDs: includeOwnWindows ? CaptureOverlayWindows.visibleNumbers() : [])
    }

    fileprivate func filter(in content: SCShareableContent, includeOwnWindows: Bool = false,
                            excludedWindowIDs: Set<CGWindowID> = []) throws -> SCContentFilter {
        if let window {
            guard let target = content.windows.first(where: {
                $0.windowID == window.id && $0.owningApplication?.processID == window.pid
            }) else { throw CaptureError.windowClosed }
            return SCContentFilter(desktopIndependentWindow: target)
        }
        guard let target = content.displays.first(where: { $0.displayID == display.id }) else {
            throw CaptureError.display
        }
        if includeOwnWindows {
            let excluded = content.windows.filter {
                $0.owningApplication?.processID == getpid() && excludedWindowIDs.contains($0.windowID)
            }
            return SCContentFilter(display: target, excludingWindows: excluded)
        }
        let own = content.applications.filter { $0.processID == getpid() }
        if own.isEmpty {
            let windows = content.windows.filter { $0.owningApplication?.processID == getpid() }
            return SCContentFilter(display: target, excludingWindows: windows)
        }
        return SCContentFilter(display: target, excludingApplications: own, exceptingWindows: [])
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
    let selector: SelectorView

    init(display: CaptureDisplay, owner: CaptureSession) {
        selector = SelectorView(display, owner: owner)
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
        identifier = .captureOverlay
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = selector
        setFrame(display.frame, display: false, animate: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func dismiss() {
        close()
        selector.setScreen(nil)
    }
}

enum CaptureOutcome {
    case cancelled
    case completed(Shot, Destination)
    case record(CaptureRegion, RecordingFormat)
    case scroll(CaptureRegion, target: CaptureWindow?, mode: ScrollMode, transition: ScrollTransition)
    case failed(Error)
}

@MainActor
final class CaptureSession {
    typealias ReadScreens = @MainActor ([CaptureDisplay]) async throws -> [CGDirectDisplayID: CGImage]

    private var panels = [OverlayPanel]()
    private weak var current: SelectorView?
    private var monitor: Any?
    private var displayObserver: NSObjectProtocol?
    private var completion: ((CaptureOutcome) -> Void)?
    private var readScreens: ReadScreens?
    private var snapshotTask: Task<Void, Never>?
    private let visibleWindows: @MainActor () -> [CaptureWindow]
    private var includeOwnWindows = false
    private(set) var windows = [CaptureWindow]()
    private(set) var recording: RecordingFormat?
    private(set) var selectingScroll = false

    init(visibleWindows: @escaping @MainActor () -> [CaptureWindow] = { CaptureWindow.visible() }) {
        self.visibleWindows = visibleWindows
    }

    func show(_ displays: [CaptureDisplay], recording: RecordingFormat? = nil, scrolling: Bool = false,
              includeOwnWindows: Bool = false, readScreens: @escaping ReadScreens,
              then: @escaping (CaptureOutcome) -> Void) {
        self.readScreens = readScreens
        self.includeOwnWindows = includeOwnWindows
        selectingScroll = scrolling && recording == nil
        completion = then
        displayObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(nil) }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { [weak self] event in
            guard let self else { return event }
            if event.type == .mouseMoved {
                self.updateHover(at: NSEvent.mouseLocation)
                return event
            }
            return self.handleKey(event) ? nil : event
        }
        prepare(displays, recording: recording)
    }

    func changeMode(_ format: RecordingFormat?) {
        if selectingScroll {
            selectingScroll = false
            // Both still-image modes use the same frozen display.
            if format == nil { current?.showActions(); return }
        }
        prepare(panels.map { $0.selector.screenInfo }, recording: format)
    }

    private func prepare(_ displays: [CaptureDisplay], recording format: RecordingFormat?) {
        guard snapshotTask == nil, let readScreens else { return }
        if let format {
            preparePanels(displays)
            present(recording: format, screens: [:])
            return
        }
        snapshotTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                // Start reading first. While ScreenCaptureKit is suspended, the
                // main actor can build the panels without ordering them on screen.
                async let setup: Void = self.preparePanels(displays)
                let screens = try await readScreens(displays)
                await setup
                try Task.checkCancellation()
                for display in displays {
                    guard let image = screens[display.id], let area = display.region(display.bounds),
                          image.width == area.width, image.height == area.height else { throw CaptureError.display }
                }
                self.snapshotTask = nil
                self.present(recording: nil, screens: screens)
            } catch {
                if !Task.isCancelled { self.end(.failed(error)) }
            }
        }
    }

    private func preparePanels(_ displays: [CaptureDisplay]) {
        guard !Task.isCancelled else { return }
        windows = includeOwnWindows ? CaptureWindow.visible(includeOwnWindows: true) : visibleWindows()
        if panels.isEmpty { panels = displays.map { OverlayPanel(display: $0, owner: self) } }
    }

    private func present(recording: RecordingFormat?, screens: [CGDirectDisplayID: CGImage]) {
        self.recording = recording
        for panel in panels {
            panel.selector.refreshSelectedWindow(in: windows)
            panel.selector.setScreen(screens[panel.selector.screenInfo.id])
            if !panel.isVisible {
                panel.orderFrontRegardless()
                if panel.frame.containsScreenPoint(NSEvent.mouseLocation) {
                    current = panel.selector
                    panel.makeKey()
                }
            }
        }
        updateHover(at: NSEvent.mouseLocation)
    }

    func updateHover(at global: CGPoint) {
        guard current?.selection.isEmpty != false, snapshotTask == nil else { return }
        let target = windows.first { $0.frame.containsScreenPoint(global) }
        for panel in panels {
            panel.selector.hover = panel.frame.containsScreenPoint(global) ? target : nil
        }
    }

    func startRecording() {
        guard snapshotTask == nil, let recording, let region = current?.region,
              current?.isAnnotating == false else { return }
        let size = recording.dimensions(region)
        guard size.width >= 16, size.height >= 16 else { NSSound.beep(); return }
        end(.record(region, recording))
    }

    func chooseScrollMode() {
        guard snapshotTask == nil, recording == nil, let current, current.region != nil,
              !current.isAnnotating else { return }
        selectingScroll = true
        current.showActions()
    }

    func startScrolling(_ mode: ScrollMode) {
        guard snapshotTask == nil, recording == nil, let region = current?.region,
              current?.isAnnotating == false else { return }
        guard ScrollStitcher.supports(width: region.width, height: region.height) else {
            chooseScrollMode()
            return
        }
        // Even a clicked window defines a fixed, pixel-aligned display crop.
        // Window streams can resize or rescale the content between frames.
        // Lock auto-scroll to the window shown when the user confirmed the
        // selection. A window appearing while the stream starts must not scroll.
        let center = CGPoint(x: region.placement.midX, y: region.placement.midY)
        let target = windows.first { $0.frame.containsScreenPoint(center) }
        // Transfer the still-visible selection to the stream. Closing it here
        // would expose the desktop while ScreenCaptureKit prepares its first frame.
        let transition = ScrollTransition(panels: panels)
        panels.removeAll()
        end(.scroll(CaptureRegion(display: region.display, sourceRect: region.sourceRect),
                    target: target, mode: mode, transition: transition))
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if snapshotTask != nil {
            if event.keyCode == 53 { finish(nil) }
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        let control = event.modifierFlags.contains(.control)
        let plain = !command && !option && !control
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
                case "c" where !option && !control: finish(.copy)
                case "s" where !option && !control: finish(.save)
                case "p" where !option && !control: finish(.pin)
                default: return !command || key != "q"
                }
            }
            return true
        }
        switch event.keyCode {
        case 53: finish(nil)
        case 36, 76:
            if recording != nil { startRecording() }
            else if selectingScroll { startScrolling(shift ? .manual : .automatic) }
            else { finish(.copy) }
        case 48: current?.toggleToolbar()
        case 51, 117: current?.markup.deleteSelection()
        case 49:
            if let view = panels.first(where: { $0.frame.containsScreenPoint(NSEvent.mouseLocation) })?.selector,
               activate(view), !view.isAnnotating {
                view.selectAllArea()
            }
        default:
            if recording != nil { return !command }
            if key == "g", plain { startScrolling(shift ? .manual : .automatic); return true }
            if selectingScroll { return !command }
            switch key {
            case "p" where !option && !control: finish(.pin)
            case "c" where !option && !control: finish(.copy)
            case "e" where plain: finish(.edit)
            case "s" where !option && !control: finish(.save)
            case "k" where command: current?.perform(.crop)
            case "z" where command: current?.perform(shift ? .redo : .undo)
            default:
                if plain, let tool = Tool.allCases.first(where: { $0.captureKey.lowercased() == key }) {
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
        guard completion != nil, snapshotTask == nil else { return false }
        if view !== current {
            guard current?.isAnnotating != true else { return false }
            current?.clear()
            current = view
        }
        return true
    }

    // Window selection only determines the bounds. Every screenshot uses
    // the same display pixels that were visible when selection began.
    func photo(for view: SelectorView, region: CaptureRegion) -> Photo? {
        if let canvas = view.editor.canvas { return canvas.original }
        guard let screen = view.screen else { return nil }
        do { return try region.photo(from: screen) }
        catch {
            end(.failed(error))
            return nil
        }
    }

    func finish(_ action: Destination?) {
        guard let action else { end(.cancelled); return }
        guard recording == nil, !selectingScroll, snapshotTask == nil, let view = current, let region = view.region,
              let photo = photo(for: view, region: region) else { return }
        guard view.editor.prepareForOutput() else { return }
        let shot = Shot(region.window == nil ? "区域截图" : "窗口截图", photo: photo, edits: view.markup, placement: region.placement)
        end(.completed(shot, action))
    }

    private func end(_ outcome: CaptureOutcome) {
        guard let callback = completion else { return }
        completion = nil
        snapshotTask?.cancel()
        snapshotTask = nil
        readScreens = nil
        recording = nil
        includeOwnWindows = false
        selectingScroll = false
        windows.removeAll()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver); self.displayObserver = nil }
        for panel in panels { panel.dismiss() }
        panels.removeAll()
        current = nil
        callback(outcome)
    }
}

final class SelectorView: NSView {
    fileprivate let screenInfo: CaptureDisplay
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
    private(set) var screen: CGImage?
    var cancelPendingScroll: (() -> Void)?
    var isAnnotating: Bool { editor.canvas != nil }
    private var observers = Set<AnyCancellable>()
    private var actionBar: NSView?
    private var hasModeBar = false
    private var hasCropBar = false
    private var cropFromSelection = false
    private var styleBar: NSView?
    private var customPosition: CGPoint?
    private var toolbarHidden = false
    private(set) var selection = CGRect.zero
    // Cropping only moves the mask and canvas over the fixed display image.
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
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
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

    private let overlay = SelectionOverlay()
    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private var corners: [CGPoint] {
        [CGPoint(x: selection.minX, y: selection.minY), CGPoint(x: selection.maxX, y: selection.minY),
         CGPoint(x: selection.maxX, y: selection.maxY), CGPoint(x: selection.minX, y: selection.maxY)]
    }

    override func updateLayer() {
        guard let layer else { return }
        let scale = window?.backingScaleFactor ?? screenInfo.scale
        if let region {
            let source = selectedWindow.map { String($0.name.prefix(18)) + "  ·  " } ?? ""
            let width = markup.croppedPhoto?.pixels.width ?? region.width
            let height = markup.croppedPhoto?.pixels.height ?? region.height
            overlay.update(in: layer, hole: visibleSelection, selected: true, adjustable: !isAnnotating,
                           label: "\(source)\(width) × \(height)", scale: scale, appearance: effectiveAppearance)
        } else {
            let title = owner?.selectingScroll == true ? "长截图" : (owner?.recording == nil ? "截图" : "录屏")
            let hint = hover.map {
                screenInfo.frame.contains($0.frame) ? "单击选择 " + String($0.name.prefix(20)) : "单击选择本屏可见区域"
            } ?? "单击选择窗口"
            let label = "\(title)    ·    \(hint)    ·    拖动框选    ·    空格 全屏    ·    Esc 取消"
            overlay.update(in: layer, hole: hover?.rect(on: screenInfo) ?? .zero, selected: false,
                           adjustable: false, label: label, scale: scale, appearance: effectiveAppearance)
        }
    }

    func setScreen(_ image: CGImage?) {
        screen = image
        layer?.contents = image
        needsDisplay = true
        if !selection.isEmpty, window?.isVisible == true { showActions() }
    }

    // Only automatic selections follow a window across mode changes. If it
    // left this display, require a new selection before anything can be sent.
    fileprivate func refreshSelectedWindow(in windows: [CaptureWindow]) {
        guard let previous = selectedWindow else { return }
        guard let match = windows.first(where: { $0.id == previous.id && $0.pid == previous.pid }),
              screenInfo.frame.contains(match.frame),
              let region = screenInfo.region(match.rect(on: screenInfo)) else {
            clear()
            return
        }
        selectedWindow = match
        selection = region.sourceRect
    }

    func clear() {
        selectedWindow = nil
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
            if event.clickCount == 2 && owner?.recording == nil {
                if owner?.selectingScroll == true { owner?.startScrolling(.automatic) }
                else { owner?.finish(.copy) }
                return
            }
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
        if previous != selection {
            selectedWindow = nil
            needsDisplay = true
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
            }
        }
        if selection.width < 2 || selection.height < 2 { clear() }
        else { showActions() }
    }

    func perform(_ command: CaptureCommand) {
        // While the stream is starting the old controls are still visible.
        // Keep Cancel usable without accepting a second selection.
        if let cancelPendingScroll {
            if case .cancel = command { cancelPendingScroll() }
            return
        }
        switch command {
        case .recordMode(let format):
            guard !isAnnotating, owner?.activate(self) == true else { return }
            owner?.changeMode(format)
        case .startRecording: owner?.startRecording()
        case .chooseScrollMode: owner?.chooseScrollMode()
        case .startScrolling(let mode): owner?.startScrolling(mode)
        case .crop, .tool:
            guard owner?.recording == nil, owner?.selectingScroll == false, editor.crop == nil,
                  let region, owner?.activate(self) == true else { return }
            let fromSelection = !isAnnotating
            if !isAnnotating {
                guard let photo = owner?.photo(for: self, region: region) else { return }
                let canvas = DrawingView(region: region, photo: photo, markup: markup, editor: editor)
                canvas.cropModeChanged = { [weak self] in self?.updateCrop() }
                editor.canvas = canvas
                addSubview(canvas, positioned: .below, relativeTo: actionBar)
                canvas.wantsLayer = true
                // AppKit hosts the floating canvas directly, so the standalone
                // editor's SwiftUI update cycle is not involved here.
                markup.objectWillChange.sink { [weak canvas] _ in canvas?.needsDisplay = true }
                    .store(in: &observers)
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
            observers.removeAll()
            editor.canvas?.removeFromSuperview()
            editor.canvas = nil
            markup = Markup()
            actionBar?.removeFromSuperview()
            actionBar = nil
            styleBar?.removeFromSuperview()
            styleBar = nil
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
        guard !selection.isEmpty, actionBar != nil else { return }
        toolbarHidden.toggle()
        positionBars()
    }

    fileprivate func showActions() {
        // The session can switch modes on a different display. Refresh both the
        // toolbar type and the output dimensions when this panel becomes active.
        let modeBar = owner?.recording != nil || owner?.selectingScroll == true
        if modeBar || hasModeBar || hasCropBar != (editor.crop != nil) {
            actionBar?.removeFromSuperview()
            actionBar = nil
        }
        hasModeBar = modeBar
        hasCropBar = editor.crop != nil
        if actionBar == nil, hasCropBar {
            let bar = NSHostingView(rootView: CropControls(editor: editor, move: moveBar).environment(\.colorScheme, .dark))
            addSubview(bar)
            actionBar = bar
        } else if actionBar == nil, owner?.selectingScroll == true, let region {
            let bar = NSHostingView(rootView: ScrollSelectionBar(region: region) { [weak self] in
                self?.perform($0)
            })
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
            let bar = NSHostingView(rootView: CaptureStyles(editor: editor, markup: markup))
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
        if owner?.selectingScroll == true, let region {
            // Same frame as the live control panel, converted to the flipped selector.
            let frame = ScrollLayout(region: region).bar
            bar.frame = CGRect(x: frame.minX - screenInfo.frame.minX, y: screenInfo.frame.maxY - frame.maxY,
                               width: frame.width, height: frame.height)
            bar.isHidden = toolbarHidden
            window?.invalidateCursorRects(for: self)
            return
        }
        let size = bar.fittingSize
        let selection = visibleSelection
        let styles = isAnnotating && !hasCropBar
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
        else { perform(.cancel) }
    }
}
