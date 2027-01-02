import AppKit
import SwiftUI
import Combine

#if !REGRESSION_TESTS
@main
#endif
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation {
    private let studio: Studio
    // Recreating NSToolbar on each open can leave AppKit display links behind.
    // Keep one window and toolbar, with a workspace only while the editor is open.
    private lazy var editorWindow = makeEditorWindow()
    private lazy var editorToolbar = EditorToolbar(studio: studio)
    private var status: NSStatusItem!
    private var monitor: Any?
    private var statusObserver: AnyCancellable?
    private var pendingTermination: AnyCancellable?
    private let retryTermination: @MainActor () -> Void

    init(studio: Studio, retryTermination: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }) {
        self.studio = studio
        self.retryTermination = retryTermination
        super.init()
    }

    static func main() {
        let app = CaptureMenuApplication.shared
        let delegate = Application(studio: Studio())
        app.delegate = delegate
        // Match LSUIElement when running the executable outside its app bundle.
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        studio.start { [weak self] in self?.presentEditor() }
        installMenus()
        DispatchQueue.main.async { CaptureBar.warmUp() }
    }

    private func presentEditor() {
        let window = editorWindow
        if studio.window == nil {
            let hosting = NSHostingView(rootView: Workspace(studio: studio))
            hosting.sizingOptions = []
            window.contentView = hosting
            studio.window = window
            installEditorMonitor(on: window)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === studio.window else { return }
        studio.parkEditor()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        studio.editor.canvas = nil
        studio.window = nil
        window.contentView = nil
    }

    private func makeEditorWindow() -> NSWindow {
        let area = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = CGSize(width: min(1050, area.width - 48), height: min(772, area.height - 42))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "OreoShot"
        window.delegate = self
        editorToolbar.install(on: window)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 828, height: 516)
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.setContentSize(size)
        window.center()
        window.setFrameAutosaveName("OreoShotWorkspace")
        return window
    }

    private func installEditorMonitor(on window: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard let self, let window, event.window === window, !self.studio.busy, self.studio.popover == nil,
                  !(window.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.control, .command, .option]).isEmpty else { return event }
            if self.studio.editor.crop != nil {
                switch event.keyCode {
                case 53: self.studio.editor.cancelCrop()
                case 36, 76: self.studio.editor.applyCrop()
                default: return event
                }
                return nil
            }
            switch event.keyCode {
            case 51, 117: self.studio.current?.deleteSelection()
            case 53: self.studio.editor.canvas?.cancelGesture(); self.studio.editor.choose(.select)
            default:
                guard let tool = Tool.allCases.first(where: { $0.info.key == event.charactersIgnoringModifiers?.uppercased() })
                else { return event }
                self.studio.editor.choose(tool)
            }
            return nil
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Reopening the app from Finder brings the editor forward, or reopens
        // it when its window was closed.
        guard !studio.busy else { return false }
        if let window = studio.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            studio.show()
        }
        return false
    }

    private func installMenus() {
        let main = NSMenu()
        NSApp.mainMenu = main
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = submenu("OreoShot")
        app.addItem(withTitle: "关于 OreoShot", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "设置", action: #selector(preferences), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 OreoShot", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 OreoShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu("文件")
        file.delegate = self
        (NSApp as? CaptureMenuApplication)?.captureActions = [#selector(region), #selector(scroll), #selector(full)]
        file.addItem(withTitle: "区域截图", action: #selector(region), keyEquivalent: "").target = self
        file.addItem(withTitle: "长截图", action: #selector(scroll), keyEquivalent: "").target = self
        file.addItem(withTitle: "录屏", action: #selector(record), keyEquivalent: "").target = self
        file.addItem(withTitle: "全屏截图", action: #selector(full), keyEquivalent: "").target = self
        file.addItem(withTitle: "打开图片…", action: #selector(open), keyEquivalent: "o").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "贴图", action: #selector(pin), keyEquivalent: "p").target = self
        file.addItem(withTitle: "导出图片…", action: #selector(save), keyEquivalent: "s").target = self
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = submenu("编辑")
        edit.addItem(withTitle: "撤销", action: #selector(undoEdit), keyEquivalent: "z").target = self
        edit.addItem(withTitle: "重做", action: #selector(redoEdit), keyEquivalent: "Z").target = self
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "裁切", action: #selector(crop), keyEquivalent: "k").target = self
        edit.addItem(withTitle: "清除所有标注", action: #selector(clear), keyEquivalent: "").target = self

        let view = submenu("显示")
        view.addItem(withTitle: "打开编辑器", action: #selector(show), keyEquivalent: "1").target = self
        view.addItem(withTitle: "放大", action: #selector(zoomIn), keyEquivalent: "=").target = self
        view.addItem(withTitle: "缩小", action: #selector(zoomOut), keyEquivalent: "-").target = self
        view.addItem(withTitle: "适合窗口", action: #selector(fit), keyEquivalent: "0").target = self
        view.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let oreo = NSImage.oreoStatusIcon()
        let stop = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "OreoShot · 停止录屏")
        let finish = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "OreoShot · 完成长截图")
        statusObserver = studio.$recording.combineLatest(studio.$scrolling).sink { [weak self] recording, scrolling in
            guard let button = self?.status.button else { return }
            button.image = scrolling != nil ? finish : (recording != nil ? stop : oreo)
            button.contentTintColor = scrolling != nil ? .systemPurple : (recording != nil ? .systemRed : nil)
            button.toolTip = button.image?.accessibilityDescription
        }
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        (NSApp as? CaptureMenuApplication)?.trackingMenu = menu
    }

    func menuDidClose(_ menu: NSMenu) {
        if let app = NSApp as? CaptureMenuApplication, app.trackingMenu === menu {
            app.trackingMenu = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === status?.menu else { return }
        menu.removeAllItems()
        func add(_ name: String, _ action: Selector, key: Shortcut? = nil, fallback: Shortcut? = nil) {
            let combo = key.flatMap(studio.activeShortcut) ?? fallback.flatMap(studio.activeShortcut)
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: combo?.menuKeyEquivalent ?? "")
            item.target = self
            if let combo {
                item.keyEquivalentModifierMask = combo.menuModifiers
                item.allowsAutomaticKeyEquivalentLocalization = false
                item.allowsAutomaticKeyEquivalentMirroring = false
            }
        }
        if let recording = studio.recording {
            if recording.stopping {
                menu.addItem(withTitle: "录屏收尾中…", action: nil, keyEquivalent: "").isEnabled = false
            } else if recording.started != nil {
                add("停止并保存录屏", #selector(stopRecording), key: .record, fallback: .capture)
            } else {
                let item = menu.addItem(withTitle: "取消录屏", action: #selector(cancelRecording), keyEquivalent: "")
                item.target = self
            }
            return
        }
        if studio.scrolling != nil {
            add("完成长截图", #selector(finishScroll), key: .scroll, fallback: .capture)
            add("取消长截图", #selector(cancelScroll))
            return
        }
        add("区域截图", #selector(region), key: .capture)
        add("长截图", #selector(scroll), key: .scroll)
        add("全屏截图", #selector(full), key: .full)
        add("剪贴板贴图", #selector(pinClipboard), key: .pinClipboard)
        add("拾色器", #selector(pickColor), key: .pickColor)
        add("录屏", #selector(record), key: .record)
        if !studio.pins.isEmpty {
            add(studio.pinsHidden ? "显示全部贴图" : "隐藏全部贴图", #selector(togglePins), key: .togglePins)
            add("关闭全部贴图 (\(studio.pins.count))", #selector(closePins))
        }
        menu.addItem(.separator())
        add("打开编辑器", #selector(show))
        add("设置", #selector(preferences))
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 OreoShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    func applicationWillTerminate(_ notification: Notification) {
        studio.finishClipboardWrite()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard pendingTermination == nil else { return .terminateCancel }
        guard let recording = studio.recording else { return .terminateNow }
        // Keep AppKit's run loop available for the save panel. Retry only once,
        // after file cleanup and the rest of the capture session have finished.
        pendingTermination = studio.$recording.combineLatest(studio.$busy)
            .first { recording, busy in recording == nil && !busy }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.pendingTermination = nil
                self.retryTermination()
            }
        recording.stop()
        return .terminateCancel
    }

    @objc private func record() { studio.capture(.record) }
    @objc private func scroll() { studio.capture(.scroll) }
    @objc private func finishScroll() { studio.scrolling?.stop() }
    @objc private func cancelScroll() { studio.scrolling?.stop(keep: false) }
    @objc private func pickColor() { studio.pickColor() }
    @objc private func stopRecording() { studio.recording?.stop() }
    @objc private func cancelRecording() { studio.recording?.stop(save: false) }
    @objc private func show() { studio.show() }
    @objc private func preferences() { studio.showSettings() }
    @objc private func open() { studio.openImage() }
    @objc private func pin() { studio.output(.pin) }
    @objc private func pinClipboard() { studio.clipboard(pin: true) }
    @objc private func togglePins() { studio.togglePins() }
    @objc private func closePins() { studio.closePins() }
    @objc private func save() { studio.output(.save) }
    @objc func copy(_ sender: Any?) { studio.output(.copy) }
    @objc func paste(_ sender: Any?) { studio.clipboard(pin: false) }
    private var textEditor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if studio.busy {
            switch menuItem.action {
            case #selector(stopRecording): return studio.recording?.started != nil
            case #selector(cancelRecording): return studio.recording != nil
            case #selector(finishScroll): return studio.scrolling?.canFinish == true
            case #selector(cancelScroll): return studio.scrolling != nil
            default: return false
            }
        }
        if studio.settingsPanel?.isKeyWindow == true {
            switch menuItem.action {
            case #selector(save), #selector(pin), #selector(copy(_:)), #selector(paste(_:)),
                 #selector(undoEdit), #selector(redoEdit), #selector(clear),
                 #selector(zoomIn), #selector(zoomOut), #selector(fit): return false
            default: break
            }
        }
        switch menuItem.action {
        case #selector(save), #selector(pin), #selector(copy(_:)),
             #selector(zoomIn), #selector(zoomOut), #selector(fit): return studio.current != nil
        case #selector(crop): return studio.window?.isKeyWindow == true && studio.current != nil && studio.editor.crop == nil && textEditor == nil
        case #selector(undoEdit): return textEditor?.undoManager?.canUndo ?? (studio.editor.crop == nil && studio.current?.canUndo == true)
        case #selector(redoEdit): return textEditor?.undoManager?.canRedo ?? (studio.editor.crop == nil && studio.current?.canRedo == true)
        case #selector(clear): return studio.editor.crop == nil && studio.current?.marks.isEmpty == false
        default: return true
        }
    }

    @objc private func undoEdit() {
        if let textEditor { textEditor.undoManager?.undo() } else { studio.current?.undo() }
    }

    @objc private func redoEdit() {
        if let textEditor { textEditor.undoManager?.redo() } else { studio.current?.redo() }
    }

    @objc private func crop() { studio.editor.beginCrop() }
    @objc private func clear() {
        studio.editor.canvas?.commitText()
        studio.current?.selected = nil
        studio.current?.commit([])
    }
    @objc private func zoomIn() { studio.editor.setZoom(studio.editor.zoom * 1.25) }
    @objc private func zoomOut() { studio.editor.setZoom(studio.editor.zoom / 1.25) }
    @objc private func fit() { studio.editor.setZoom(1) }
    @objc private func region() { studio.capture() }
    @objc private func full() { studio.capture(.full) }
}
