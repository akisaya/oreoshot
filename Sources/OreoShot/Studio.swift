import AppKit
import Combine
import ImageIO
import ServiceManagement
import UniformTypeIdentifiers

enum Popover { case history, pins }
enum CaptureKind { case region, full, scroll, record }

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

@MainActor
final class Studio: ObservableObject {
    let editor = Editor()
    private let hotKeys = HotKeys()
    private let session = CaptureSession()
    private let colorPicker: ScreenColorPicker
    private let imagePasteboard: NSPasteboard
    private weak var clipboardImage: ClipboardImage?
    private var presentEditor: (() -> Void)?
    weak var window: NSWindow?
    var settingsPanel: SettingsPanel?
    @Published var current: Shot?
    @Published private(set) var recent: [RecentImage] = []
    @Published private(set) var loading: Task<Void, Never>?
    private var parkedID: UUID?
    private var exampleID: UUID?
    private var parkedExample: Markup.Snapshot?
    @Published private(set) var pins: [PinWindow] = []
    @Published private(set) var pinsHidden = false
    @Published private(set) var busy = false { didSet { refreshEscape() } }
    @Published private(set) var recording: ScreenRecording?
    @Published private(set) var scrolling: ScrollCapture? { didSet { refreshEscape() } }
    @Published private(set) var toast: String?
    @Published var popover: Popover? { didSet { refreshEscape() } }
    private var trackingMenu = false
    private var menuObservers = Set<AnyCancellable>()
    private let shortcutStore: UserDefaults
    @Published private(set) var shortcuts: ShortcutSettings
    @Published private(set) var editingShortcut: Shortcut?
    @Published private(set) var shortcutError: String?
    private var keyMonitor: Any?
    @Published private(set) var unavailable: [Shortcut] = []
    @Published var showCursor = UserDefaults.standard.bool(forKey: "showCursor") {
        didSet { UserDefaults.standard.set(showCursor, forKey: "showCursor") }
    }
    // Off by default so OreoShot's own editor and settings can be captured.
    @Published var hideOwnWindowsDuringCapture = UserDefaults.standard.bool(forKey: "hideOwnWindowsDuringCapture") {
        didSet { UserDefaults.standard.set(hideOwnWindowsDuringCapture, forKey: "hideOwnWindowsDuringCapture") }
    }
    private var toastTask: Task<Void, Never>?
    private let loginItem: LoginItemService
    @Published private(set) var loginStatus: SMAppService.Status = .notRegistered

    init(loginItem: LoginItemService = SMAppService.mainApp, shortcutStore: UserDefaults = .standard,
         colorPicker: ScreenColorPicker? = nil, imagePasteboard: NSPasteboard = .general) {
        self.colorPicker = colorPicker ?? ScreenColorPicker()
        self.imagePasteboard = imagePasteboard
        self.loginItem = loginItem
        self.shortcutStore = shortcutStore
        shortcuts = ShortcutSettings.load(shortcutStore)
    }

    func refreshLoginStatus() {
        let status = loginItem.status
        if status != loginStatus { loginStatus = status }
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        refreshLoginStatus()
        guard enabled != (loginStatus == .enabled) else { return }
        // A service awaiting approval is already registered. Only the user can enable it.
        guard loginStatus != .requiresApproval else { return }
        defer { refreshLoginStatus() }
        if enabled { try loginItem.register() }
        else { try loginItem.unregister() }
    }

    func start(presentEditor: @escaping () -> Void) {
        self.presentEditor = presentEditor
        hotKeys.onEscape = { [weak self] in
            if let scrolling = self?.scrolling { scrolling.handleEscape() }
            else { self?.dismissHoveredPin(at: NSEvent.mouseLocation) }
        }
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] note in
                self?.trackingMenu = note.name == NSMenu.didBeginTrackingNotification
                self?.refreshEscape()
            }.store(in: &menuObservers)
        }
        // Alerts and save panels do not change busy/popover state, so watch
        // key-window transitions to release the global Escape hotkey while
        // a modal window is up and restore it once the modal goes away.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                self?.modalStateChanged()
            }.store(in: &menuObservers)
        }
        hotKeys.trigger = { [weak self] key in
            guard let self, self.editingShortcut == nil, self.shortcuts.activeCombo(for: key) != nil else { return }
            if let recording = self.recording, key == .capture || key == .record {
                if recording.started != nil { recording.stop() }
                return
            }
            if let scrolling = self.scrolling, key == .capture || key == .scroll {
                scrolling.stop()
                return
            }
            guard !self.busy, NSApp.modalWindow == nil, self.window?.attachedSheet == nil else { return }
            switch key {
            case .capture: self.capture()
            case .full: self.capture(.full)
            case .scroll: self.capture(.scroll)
            case .record: self.capture(.record)
            case .pinClipboard: self.clipboard(pin: true)
            case .togglePins: self.togglePins()
            case .pickColor: self.pickColor()
            }
        }
        unavailable = hotKeys.bind(shortcuts)
    }

    func activeShortcut(_ action: Shortcut) -> KeyCombo? {
        unavailable.contains(action) ? nil : shortcuts.activeCombo(for: action)
    }

    func shortcutLabel(_ action: Shortcut) -> String {
        activeShortcut(action)?.label ?? ""
    }

    func setShortcutsEnabled(_ enabled: Bool) {
        var candidate = shortcuts
        candidate.enabled = enabled
        applyShortcuts(candidate)
    }

    func setShortcutEnabled(_ action: Shortcut, _ enabled: Bool) {
        guard shortcuts.enabled, let combo = shortcuts.values[action] else { return }
        if enabled, let reason = shortcuts.conflict(combo, for: action) {
            cancelShortcut()
            shortcutError = reason
            return
        }
        var candidate = shortcuts
        if enabled { candidate.disabled.remove(action) }
        else { candidate.disabled.insert(action) }
        applyShortcuts(candidate, checking: action)
    }

    func editShortcut(_ action: Shortcut) {
        guard shortcuts.enabled else { return }
        let cancel = editingShortcut == action
        cancelShortcut()
        guard !cancel else { return }
        editingShortcut = action
        _ = hotKeys.bind(ShortcutSettings(values: [:]))
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let action = self.editingShortcut,
                  let panel = self.settingsPanel, event.window === panel else { return event }
            guard !event.isARepeat else { return nil }
            switch event.keyCode {
            case 53: self.cancelShortcut()
            case 51, 117: self.updateShortcut(action, to: nil)
            default:
                if let combo = KeyCombo(event) {
                    self.updateShortcut(action, to: combo)
                } else {
                    self.shortcutError = "请加上 ⌃、⌥ 或 ⌘，也可以单独使用 F 键"
                }
            }
            return nil
        }
    }

    private func endShortcutInput() {
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }
        keyMonitor = nil
        editingShortcut = nil
        shortcutError = nil
    }

    func cancelShortcut() {
        let needsRebind = keyMonitor != nil
        endShortcutInput()
        if needsRebind { unavailable = hotKeys.bind(shortcuts) }
    }

    private func updateShortcut(_ action: Shortcut, to combo: KeyCombo?) {
        if let combo, let reason = shortcuts.conflict(combo, for: action) {
            shortcutError = reason
            return
        }
        var candidate = shortcuts
        candidate.values[action] = combo
        if combo == nil { candidate.disabled.remove(action) }
        applyShortcuts(candidate, checking: action)
    }

    private func applyShortcuts(_ candidate: ShortcutSettings, checking action: Shortcut? = nil) {
        endShortcutInput()
        let failed = hotKeys.bind(candidate)
        if let action, failed.contains(action) {
            unavailable = hotKeys.bind(shortcuts)
            shortcutError = "快捷键已被占用，已保留原设置"
            return
        }
        shortcuts = candidate
        unavailable = failed
        shortcuts.save(shortcutStore)
    }

    func restoreShortcuts() {
        var defaults = ShortcutSettings.standard
        defaults.enabled = shortcuts.enabled
        applyShortcuts(defaults)
    }

    func example() {
        let path = Bundle.main.url(forResource: "Fuji", withExtension: "png") ?? URL(fileURLWithPath: "Resources/Fuji.png")
        guard let photo = Self.load(path) else { return }
        if let id = exampleID, let snapshot = parkedExample {
            let shot = Shot(id: id, title: "标注示例", original: photo, placement: nil, snapshot: snapshot)
            if shot.hasValidBase { switchTo(shot) }
            return
        }
        let marks = [
            Mark(tool: .arrow, color: .white, width: 7, points: [CGPoint(x: 1194, y: 145), CGPoint(x: 1003, y: 227)]),
            Mark(tool: .text, color: .white, width: 7.7, points: [CGPoint(x: 1214, y: 88)], text: "富士山"),
            Mark(tool: .ellipse, color: .white, width: 6, points: [CGPoint(x: 1065, y: 562), CGPoint(x: 1400, y: 748)])
        ]
        switchTo(Shot("标注示例", photo: photo, marks: marks))
        exampleID = current?.id
    }

    func show() {
        if current == nil, loading == nil {
            if let entry = recent.first(where: { $0.id == parkedID }) {
                switchTo(entry)
            } else { example() }
        } else if current != nil {
            parkedID = nil
        }
        presentEditor?()
    }

    func showSettings() {
        guard !busy, NSApp.modalWindow == nil, window?.attachedSheet == nil else { return }
        popover = nil
        let panel = settingsPanel ?? SettingsPanel(studio: self)
        settingsPanel = panel
        panel.present()
    }

    func notify(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { toast = nil }
        }
    }

    func warn(_ title: String, _ details: String, settings: Bool = false) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.addButton(withTitle: settings ? "打开系统设置" : "好")
        if settings { alert.addButton(withTitle: "取消") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn && settings {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    func syncCurrentHistory() {
        guard let current else { return }
        recent.first { $0.id == current.id }?.update(from: current)
    }

    private func cancelLoad() {
        loading?.cancel()
        loading = nil
    }

    private func finishEditing() {
        cancelLoad()
        editor.cancelCrop()
        editor.canvas?.commitText()
        popover = nil
        current?.selected = nil
        syncCurrentHistory()
    }

    func switchTo(_ shot: Shot) {
        finishEditing()
        if shot.id != parkedID { editor.setZoom(1) }
        parkedID = nil
        parkedExample = nil
        current = shot
        toast = nil
    }

    func switchTo(_ entry: RecentImage) {
        popover = nil
        cancelLoad()
        guard entry.id != current?.id else { return }
        loading = Task { [weak self] in
            let shot = await entry.load()
            guard !Task.isCancelled, let self else { return }
            self.loading = nil
            guard self.recent.contains(where: { $0 === entry }) else { return }
            if let shot { self.switchTo(shot) }
            else { self.removeFailedEntry(entry, message: "无法读取这张最近图片") }
        }
    }

    // Keep the last image available for reopening without keeping a hidden
    // editor's full-sized bitmap. Don't drop unsaved work if the write fails.
    func parkEditor() {
        finishEditing()
        // The example already has an on-disk original in the app bundle.
        if let current, current.id == exampleID {
            parkedID = current.id
            parkedExample = current.snapshot
            self.current = nil
            return
        }
        guard let entry = recent.first(where: { $0.id == current?.id }) else { return }
        parkedID = entry.id
        Task { [weak self] in
            guard await entry.storage?.value != nil, let self, self.parkedID == entry.id,
                  self.current?.id == entry.id else { return }
            self.current = nil
        }
    }

    // A successful capture or pin can leave the editor ordered out. Close
    // it through the same delegate path as the title bar's close button.
    private func closeEditor() {
        if let window { window.close() }
        else { parkEditor() }
    }

    func remember(_ shot: Shot) {
        let entry = RecentImage(shot)
        // Preserve the existing count and uncompressed pixel budget, even
        // while the newest images are still being written.
        var kept = [entry]
        var bytes = entry.originalBytes
        for previous in recent {
            if previous.id == shot.id {
                previous.discard()
                continue
            }
            bytes += previous.originalBytes
            if kept.count < 10 && bytes <= 320 * 1024 * 1024 { kept.append(previous) }
            else { previous.discard() }
        }
        recent = kept
        Task { [weak self, weak entry] in
            guard await entry?.storage?.value == nil, let entry else { return }
            self?.removeFailedEntry(entry, message: "无法临时缓存这张图片")
        }
    }

    private func removeFailedEntry(_ entry: RecentImage, message: String) {
        guard let index = recent.firstIndex(where: { $0 === entry }) else { return }
        recent.remove(at: index).discard()
        if parkedID == entry.id { parkedID = nil }
        notify(message)
    }

    func clearHistory() {
        let clearCurrent = recent.contains { $0.id == current?.id }
        cancelLoad()
        parkedID = nil
        recent.forEach { $0.discard() }
        recent.removeAll()
        popover = nil
        if clearCurrent { example() }
    }

    func pickColor() {
        guard !busy, editingShortcut == nil, NSApp.modalWindow == nil, window?.attachedSheet == nil else { return }
        busy = true
        Task { [self] in
            await colorPicker.pick()
            busy = false
        }
    }

    func capture(_ kind: CaptureKind = .region) {
        guard !busy, NSApp.modalWindow == nil, window?.attachedSheet == nil else { return }
        let displays = CaptureDisplay.connected
        guard !displays.isEmpty else { return }
        colorPicker.dismissConfirmation()
        let pointer = NSEvent.mouseLocation
        let hideOwnWindows = hideOwnWindowsDuringCapture
        let includeOwnWindows = !hideOwnWindows
        if hideOwnWindows, settingsPanel?.isVisible == true { settingsPanel?.close() }
        popover = nil
        editor.canvas?.commitText()
        busy = true
        let restore = hideOwnWindows && window?.isVisible == true && window?.isMiniaturized == false
        // A successful capture can close the editor and clear self.window.
        // Restore the animation on the same window before it is reused.
        Task { [self, window] in
            let previousAnimation = window?.animationBehavior
            window?.animationBehavior = .none
            if restore { window?.orderOut(nil) }
            defer {
                busy = false
                if let previousAnimation { window?.animationBehavior = previousAnimation }
            }
            do {
                let cursor = showCursor
                let readScreens: CaptureSession.ReadScreens = { displays in
                    try await CaptureDisplay.snapshots(displays, cursor: cursor, includeOwnWindows: includeOwnWindows)
                }
                if kind == .full {
                    guard let display = displays.first(where: { $0.frame.containsScreenPoint(pointer) }) else {
                        throw CaptureError.display
                    }
                    let image: CGImage = try await {
                        let visiblePins = includeOwnWindows ? [] : pins.filter(\.isVisible)
                        visiblePins.forEach { $0.orderOut(nil) }
                        defer { visiblePins.forEach { $0.orderFrontRegardless() } }
                        guard let image = try await readScreens([display])[display.id] else { throw CaptureError.display }
                        return image
                    }()
                    deliver(Shot("全屏截图", photo: Photo(image), placement: display.frame), to: .edit)
                    return
                }
                try await captureSelection(restoreEditor: restore, includeOwnWindows: includeOwnWindows) {
                    await withCheckedContinuation { continuation in
                        session.show(displays, recording: kind == .record ? .defaultFormat : nil, scrolling: kind == .scroll,
                                     includeOwnWindows: includeOwnWindows, readScreens: readScreens) {
                            continuation.resume(returning: $0)
                        }
                    }
                }
            } catch {
                if restore { show() }
                if !CGPreflightScreenCaptureAccess() {
                    // Show system UI only after dismissing the above-all-windows overlay.
                    if CGRequestScreenCaptureAccess() { return }
                    warn("需要屏幕录制权限", "请在“隐私与安全性 → 录屏与系统录音”中允许 OreoShot，然后完全退出并重新打开应用。若开关已打开，尝试移除旧条目并重新添加当前应用。", settings: true)
                } else {
                    warn("未能完成捕捉", error.localizedDescription)
                }
            }
        }
    }

    func captureSelection(restoreEditor: Bool, includeOwnWindows: Bool = false,
                          select: () async -> CaptureOutcome) async throws {
        let outcome: CaptureOutcome
        var longShot: Shot?
        var interrupted = false
        do {
            // Hide existing pins only when "hide OreoShot windows" is enabled,
            // and restore them before delivery so a new pin lands above every
            // previous pin. Otherwise pins stay visible and are captured.
            let visiblePins = includeOwnWindows ? [] : pins.filter(\.isVisible)
            visiblePins.forEach { $0.orderOut(nil) }
            defer { visiblePins.forEach { $0.orderFrontRegardless() } }
            outcome = await select()
            if case .record(let region, let format) = outcome {
                guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permission }
                try await recordClip(region, format: format, includeOwnWindows: includeOwnWindows)
            } else if case .scroll(let region, let target, let mode, let transition) = outcome {
                let controller = ScrollCapture(region: region, target: target, mode: mode, transition: transition,
                                               includeOwnWindows: includeOwnWindows)
                scrolling = controller
                defer { scrolling = nil }
                if let image = try await controller.run() {
                    longShot = Shot("长截图", photo: Photo(image))
                    interrupted = controller.interruption != nil
                }
            }
        }
        switch outcome {
        case .scroll:
            if let longShot {
                editor.fitWidthOnOpen = longShot.id
                deliver(longShot, to: .edit)
                if interrupted { notify("长截图已中断，已保留对齐的部分") }
            } else if restoreEditor { show() }
        case .cancelled, .record:
            if restoreEditor { show() }
        case .failed(let error):
            throw error
        case .completed(let shot, let destination):
            deliver(shot, to: destination)
        }
    }

    static func exportFilename(suffix: String, compressed: Bool = false, at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        let stem = "OreoShot_\(formatter.string(from: date))" + (compressed ? "_压缩" : "")
        return stem + "." + suffix
    }

    private func recordClip(_ region: CaptureRegion, format: RecordingFormat, includeOwnWindows: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("OreoShot." + format.rawValue)
        let controller = ScreenRecording(region: region, format: format)
        do {
            recording = controller
            defer { recording = nil }
            guard try await controller.run(url: file, makeFilter: {
                try await region.filter(includeOwnWindows: includeOwnWindows)
            }) else { return }
        }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.exportFilename(suffix: format.rawValue)
        let bytes = (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        panel.message = (controller.interruptionMessage == nil ? "保存录屏" : "录制中断，可保存已录制部分")
            + "  ·  " + format.rawValue.uppercased() + "  ·  " + size
        while panel.runModal() == .OK, let target = panel.url {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let data = try Data(contentsOf: file, options: .alwaysMapped)
                    try data.write(to: target, options: .atomic)
                }.value
                notify("录屏已保存 · " + size)
                return
            } catch { warn("无法保存录屏，请重新选择位置", error.localizedDescription) }
        }
    }

    func deliver(_ shot: Shot, to destination: Destination) {
        remember(shot)
        switchTo(shot)
        if destination == .edit { show() }
        else {
            output(destination)
            if destination != .pin && window?.isVisible != true { closeEditor() }
        }
    }

    nonisolated private static let maxPixels = 100_000_000.0

    nonisolated private static func decode(_ source: CGImageSource) -> CGImage? {
        guard let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, Double(width) * Double(height) <= maxPixels else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return decode(source)
    }

    nonisolated static func loadImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return decode(source)
    }

    static func load(_ url: URL) -> Photo? {
        loadImage(url).map(Photo.init)
    }

    func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.prompt = "打开"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        guard !busy else { return }
        busy = true
        Task { [self] in
            let pixels = await Task.detached(priority: .userInitiated) { Self.loadImage(url) }.value
            busy = false
            guard let pixels else {
                warn("无法打开图片", "请使用有效的图片文件，且图片不超过 1 亿像素。")
                return
            }
            deliver(Shot(url.lastPathComponent, photo: Photo(pixels)), to: .edit)
        }
    }

    private static func clipboardImageData(from board: NSPasteboard) -> Data? {
        let types = board.types ?? []
        let ranked = types.compactMap { type -> (Int, NSPasteboard.PasteboardType)? in
            if type == .png { return (0, type) }
            if type == .tiff { return (1, type) }
            if type == .pdf || UTType(type.rawValue)?.conforms(to: .image) == true { return (2, type) }
            return nil
        }.sorted { $0.0 < $1.0 }
        for (_, type) in ranked {
            if let data = board.data(forType: type), !data.isEmpty { return data }
        }
        return nil
    }

    func clipboard(pin: Bool) {
        guard !busy, NSApp.modalWindow == nil, window?.attachedSheet == nil else { return }
        guard let data = Self.clipboardImageData(from: imagePasteboard) else {
            if window?.isVisible == true { notify("剪贴板里没有图片") }
            else { warn("剪贴板里没有图片", "请先复制一张图片，再使用剪贴板贴图。") }
            return
        }
        busy = true
        Task { [self] in
            let pixels = await Task.detached(priority: .userInitiated) { Self.loadImage(data) }.value
            busy = false
            guard let pixels else {
                warn("无法读取剪贴板图片", "请确认剪贴板里是一张不超过 1 亿像素的有效图片。")
                return
            }
            let shot = Shot("剪贴板图片", photo: Photo(pixels))
            if pin {
                remember(shot)
                addPin(shot, pixels: pixels)
            } else { deliver(shot, to: .edit) }
        }
    }

    func output(_ destination: Destination) {
        guard editor.prepareForOutput(), let shot = current else { return }
        if destination == .edit {
            show()
            return
        }
        guard let image = shot.photo.render(shot.marks) else {
            warn("无法生成图片", "图片过大或可用内存不足。")
            return
        }
        switch destination {
        case .edit: break
        case .pin:
            addPin(shot, pixels: image)
            closeEditor()
        case .copy: copy(image)
        case .save, .compress: save(image, compress: destination == .compress)
        }
    }

    func copy(_ image: CGImage) {
        let pending = recent.lazy.compactMap(\.pendingPNG).first { $0.pixels === image }
        let provider = ClipboardImage(pending ?? PNGEncoding(image))
        guard provider.write(to: imagePasteboard) else { notify("无法写入剪贴板"); return }
        clipboardImage = provider
        notify("已复制到剪贴板")
    }

    func finishClipboardWrite() {
        clipboardImage?.finishIfPending(on: imagePasteboard)
    }

    func save(_ image: CGImage, compress: Bool = false) {
        NSApp.activate(ignoringOtherApps: true)
        let exporter = ExportPanel(image: image, compress: compress)
        while true {
            do {
                if let url = try exporter.save() { notify("已保存 \(url.lastPathComponent)") }
                return
            } catch {
                warn("无法导出图片，请更换格式、尺寸或保存位置", error.localizedDescription)
            }
        }
    }

    private func hoveredPin(at point: CGPoint) -> PinWindow? {
        guard !pins.isEmpty, !pinsHidden, !busy, !trackingMenu, popover == nil, settingsPanel?.isKeyWindow != true,
              NSApp.modalWindow == nil, window?.attachedSheet == nil else { return nil }
        // WindowServer hit testing includes other applications and respects window order.
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        return pins.first { $0.windowNumber == number && $0.isVisible && $0.frame.containsScreenPoint(point) }
    }

    private func modalStateChanged() {
        refreshEscape()
        // NSApp.modalWindow may still be set when the modal window resigns
        // key; re-check after the modal session has unwound.
        DispatchQueue.main.async { [weak self] in self?.refreshEscape() }
    }

    func refreshEscape() {
        let modal = NSApp.modalWindow != nil || window?.attachedSheet != nil
        hotKeys.enableEscape(!trackingMenu && !modal && (scrolling != nil || hoveredPin(at: NSEvent.mouseLocation) != nil))
    }

    // A new pin may appear under a stationary pointer. WindowServer can still
    // return the previous window number until AppKit commits the order change.
    private func pinsReordered() {
        refreshEscape()
        guard !pins.isEmpty, !pinsHidden else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(70)) { [weak self] in
            self?.refreshEscape()
        }
    }

    func dismissHoveredPin(at point: CGPoint) {
        if let pin = hoveredPin(at: point) { remove(pin) }
        else { refreshEscape() }
    }

    func addPin(_ shot: Shot, pixels: CGImage) {
        if pinsHidden { togglePins() }
        let pin = PinWindow(shot: shot, pixels: pixels, offset: pins.count)
        pin.hoverChanged = { [weak self] in self?.refreshEscape() }
        pin.onAction = { [weak self, weak pin] action in
            guard let self, let pin else { return }
            switch action {
            case .edit:
                let editing = Shot(pin.shot.title, photo: pin.shot.photo, marks: pin.shot.marks, placement: pin.frame)
                self.deliver(editing, to: .edit)
                self.remove(pin)
            case .copy: self.copy(pin.pixels)
            case .save: self.save(pin.pixels)
            case .close: self.remove(pin)
            }
        }
        pins.append(pin)
        pin.orderFrontRegardless()
        pinsReordered()
    }

    func togglePins() {
        guard !pins.isEmpty else { return }
        pinsHidden.toggle()
        for pin in pins {
            if pinsHidden { pin.orderOut(nil) }
            else { pin.orderFrontRegardless() }
        }
        pinsReordered()
    }

    func remove(_ pin: PinWindow) {
        pin.close()
        pins.removeAll { $0 === pin }
        if pins.isEmpty { pinsHidden = false }
        pinsReordered()
    }

    func closePins() {
        pins.forEach { $0.close() }
        pins.removeAll()
        pinsHidden = false
        popover = nil
    }
}
