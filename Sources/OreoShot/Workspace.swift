import ServiceManagement
import SwiftUI

// Use the property wrapper even on command-line SDKs that lack the SwiftUI macro plug-in.
private typealias LocalState<T> = SwiftUI.State<T>

private let violet = Color(red: 0.385, green: 0.324, blue: 0.937)
private let edgeColor = Color.primary.opacity(0.105)

private struct ActionStyle: ButtonStyle {
    var outline = false
    var selected = false
    @LocalState private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? violet : Color.primary.opacity(0.80))
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? violet.opacity(0.12) : (hover ? .primary.opacity(0.065) : .clear))
            }
            .overlay {
                if outline { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(edgeColor) }
            }
            .brightness(configuration.isPressed ? -0.09 : 0)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

private struct CommandButton: View {
    let icon: String
    let title: String
    var outlined = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                Text(title).font(.system(size: 13, weight: .medium))
            }
            .fixedSize().padding(.horizontal, 12).frame(height: 33)
        }
        .buttonStyle(ActionStyle(outline: outlined))
    }
}

private struct IconButton: View {
    let icon: ToolbarIcon
    let label: String
    var selected = false
    var size: CGFloat = 32
    var fontSize: CGFloat = 16
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            icon.image(size: fontSize)
                .frame(width: size, height: size)
                .opacity(enabled ? 1 : 0.29)
        }
        .buttonStyle(ActionStyle(selected: selected))
        .accessibilityLabel(label).help(icon.help(label))
    }
}

// Use AppKit's title bar for traffic light alignment, dragging and full screen.
@MainActor
final class EditorToolbar: NSObject, NSToolbarDelegate {
    private let studio: Studio
    private let library = NSToolbarItem.Identifier("Library")
    private let document = NSToolbarItem.Identifier("Document")
    private let capture = NSToolbarItem.Identifier("Capture")

    init(studio: Studio) { self.studio = studio }

    func install(on window: NSWindow) {
        let toolbar = NSToolbar(identifier: "OreoShot.Editor")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifiers = [document]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.toolbar = toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [library, .flexibleSpace, document, .flexibleSpace, capture]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        let view: NSView
        switch id {
        case library:
            item.label = "图片工具"
            view = NSHostingView(rootView: LibraryActions(studio: studio).tint(violet))
        case document:
            item.label = "图片信息"
            view = NSHostingView(rootView: DocumentInfo(studio: studio))
            item.visibilityPriority = .low
        case capture:
            item.label = "截图与录屏"
            view = NSHostingView(rootView: CaptureActions(studio: studio).tint(violet))
        default: return nil
        }
        item.isBordered = false
        item.view = view
        item.autovalidates = false
        return item
    }
}

private struct DocumentInfo: View {
    @ObservedObject var studio: Studio
    var body: some View {
        HStack(spacing: 9) {
            Text(studio.current?.title ?? "OreoShot")
                .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
            if let shot = studio.current {
                ImageDimensions(shot: shot)
            }
        }.frame(width: 260, height: 30)
        .help(studio.current?.title ?? "OreoShot")
    }
}

private struct ImageDimensions: View {
    @ObservedObject var shot: Shot
    var body: some View {
        Text(shot.photo.dimensions).font(.system(size: 11)).monospacedDigit()
            .foregroundStyle(.secondary).fixedSize()
    }
}

// Align the symbol outlines independently of their typographic baselines.
private struct TitlebarButton: View {
    let icon: String
    let label: String
    var selected = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        // The small arrow above the square leaves rotate.right visually bottom-heavy.
        let rotation = icon == "rotate.right"
        Button(action: action) {
            Image(systemName: icon).resizable().scaledToFit().fontWeight(.medium)
                .frame(width: 18, height: rotation ? 18 : 16)
                .offset(y: rotation ? -1 : 0)
                .frame(width: 32, height: 32)
                .opacity(enabled ? 1 : 0.29)
        }
        .buttonStyle(ActionStyle(selected: selected))
        .accessibilityLabel(label).help(label)
    }
}

private struct LibraryActions: View {
    @ObservedObject var studio: Studio
    @LocalState private var transformMenu = false

    var body: some View {
        HStack(spacing: 6) {
            TitlebarButton(icon: "folder", label: "打开图片 (⌘O)") { studio.openImage() }
            TitlebarButton(icon: "clock.arrow.circlepath", label: "最近图片", selected: studio.popover == .history) {
                studio.syncCurrentHistory()
                studio.popover = .history
            }.popover(isPresented: studio.showing(.history)) { RecentList(studio: studio) }
            Divider().frame(height: 16).padding(.horizontal, 3)
            TitlebarButton(icon: "arrow.down.right.and.arrow.up.left.rectangle", label: "压缩图片 · JPEG / HEIC") {
                studio.output(.compress)
            }
            .disabled(studio.current == nil || studio.loading != nil)
            TitlebarButton(icon: "rotate.right", label: "旋转与翻转", selected: transformMenu) {
                transformMenu.toggle()
            }
            .disabled(studio.current == nil || studio.loading != nil)
            .popover(isPresented: $transformMenu, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ImageTransform.allCases, id: \.self) { operation in
                        CommandButton(icon: operation.symbol, title: operation.rawValue) {
                            transformMenu = false
                            studio.transform(operation)
                        }
                    }
                }.padding(7)
            }
        }.fixedSize().disabled(studio.busy)
    }
}

private extension Studio {
    func showing(_ value: Popover) -> Binding<Bool> {
        Binding(get: { self.popover == value }, set: { visible in
            if visible { self.popover = value }
            else if self.popover == value { self.popover = nil }
        })
    }
}

private struct CaptureActions: View {
    @ObservedObject var studio: Studio
    @LocalState private var captureMenu = false

    var body: some View {
        HStack(spacing: 6) {
            TitlebarButton(icon: "video", label: "录屏 · 默认 GIF，可选 MP4") { studio.capture(.record) }
            HStack(spacing: 0) {
                Button { studio.capture() } label: {
                    Image(systemName: "viewfinder").resizable().scaledToFit().fontWeight(.semibold)
                        .frame(width: 15, height: 15)
                        .frame(width: 38, height: 30).contentShape(Rectangle())
                }
                .accessibilityLabel("区域或窗口截图")
                .help("区域或窗口截图  " + studio.shortcutLabel(.capture))
                Rectangle().fill(.white.opacity(0.32)).frame(width: 1, height: 14)
                Button { captureMenu.toggle() } label: {
                    Image(systemName: "chevron.down").resizable().scaledToFit().fontWeight(.semibold)
                        .frame(width: 10, height: 6)
                        .frame(width: 25, height: 30).contentShape(Rectangle())
                }
                .accessibilityLabel("更多截图方式").help("更多截图方式")
                .popover(isPresented: $captureMenu, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        CommandButton(icon: "viewfinder", title: "区域截图") { captureMenu = false; studio.capture() }
                        CommandButton(icon: "arrow.down.square", title: "长截图") { captureMenu = false; studio.capture(.scroll) }
                        CommandButton(icon: "display", title: "全屏截图") { captureMenu = false; studio.capture(.full) }
                    }.padding(7)
                }
            }
            .buttonStyle(.plain).foregroundStyle(.white)
            .background(violet, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            TitlebarButton(icon: "gearshape", label: "设置 (⌘,)") { studio.showSettings() }
        }.padding(.trailing, 8).fixedSize().disabled(studio.busy)
    }
}

private struct ToolPalette: View {
    @ObservedObject var shot: Shot
    @ObservedObject var editor: Editor
    let compact: Bool
    @LocalState private var widths = false
    @LocalState private var colors = false
    var body: some View {
        let mosaic = editor.editingMosaic
        let tight = compact && mosaic
        HStack(spacing: 1) {
            IconButton(icon: "crop", label: "裁切 (⌘K)", size: 31) { editor.beginCrop() }
            ForEach(Tool.allCases, id: \.self) { tool in
                IconButton(icon: tool.info.symbol, label: "\(tool.info.title) (\(tool.info.key))",
                           selected: editor.tool == tool, size: 31, fontSize: tool == .arrow ? 17 : 16) {
                    editor.choose(tool)
                }
            }
            Divider().frame(height: 18).padding(.horizontal, tight ? 3 : 7)
            if compact {
                Button { colors.toggle() } label: {
                    Circle().fill(Color(nsColor: editor.activeInk)).frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.22)))
                        .frame(width: tight ? 25 : 30, height: 30)
                }.buttonStyle(ActionStyle()).help(mosaic ? "纯色打码颜色" : "标注颜色")
                    .accessibilityLabel(mosaic ? "纯色打码颜色" : "标注颜色")
                    .popover(isPresented: $colors, arrowEdge: .bottom) { swatches.padding(10) }
            } else { swatches }
            if mosaic {
                MosaicPicker(editor: editor, sampleWidth: 24,
                             buttonSize: CGSize(width: compact ? 34 : 36, height: 30)) {
                    ActionStyle(selected: $0)
                }
                .padding(.leading, compact ? 0 : 6)
            } else { widthPicker }
            Divider().frame(height: 18).padding(.horizontal, tight ? 3 : 7)
            IconButton(icon: "arrow.uturn.backward", label: "撤销 (⌘Z)") {
                editor.canvas?.commitText()
                shot.undo()
            }.disabled(!shot.canUndo)
            IconButton(icon: "arrow.uturn.forward", label: "重做 (⇧⌘Z)") { shot.redo() }.disabled(!shot.canRedo)
        }
        .fixedSize()
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(edgeColor))
        .shadow(color: .black.opacity(0.07), radius: 9, y: 4)
        .shadow(color: .black.opacity(0.035), radius: 1.5, y: 1)
    }

    private var widthPicker: some View {
        Button { widths.toggle() } label: {
            HStack(spacing: 5) {
                Capsule().frame(width: 20, height: editor.thickness)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
            }.frame(width: 42, height: 30)
        }.buttonStyle(ActionStyle()).help("线宽和文字大小")
            .padding(.leading, 4)
            .popover(isPresented: $widths, arrowEdge: .bottom) {
                HStack {
                    ForEach([2, 4, 6, 8, 10], id: \.self) { size in
                        Button { editor.changeWidth(CGFloat(size)); widths = false } label: {
                            Circle().frame(width: CGFloat(size), height: CGFloat(size)).frame(width: 30, height: 30)
                        }.buttonStyle(ActionStyle(selected: editor.thickness == CGFloat(size))).help("\(size) pt")
                    }
                }.padding(10)
            }
    }

    private var swatches: some View {
        HStack(spacing: 4) {
            ForEach(Editor.inks.indices, id: \.self) { i in
                let color = editor.swatch(at: i)
                Button { editor.changeInk(color); colors = false } label: {
                    Circle().fill(Color(nsColor: color)).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.18)))
                        .frame(width: 22, height: 26)
                        .overlay {
                            if editor.isInkSelected(color) {
                                Circle().stroke(i >= 6 ? Color.gray : Color(nsColor: color), lineWidth: 1.6)
                                    .frame(width: 21, height: 21)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(Editor.inkNames[i]).help(Editor.inkNames[i])
            }
        }
    }
}

private struct EditorControls: View {
    @ObservedObject var shot: Shot
    @ObservedObject var studio: Studio
    @ObservedObject var editor: Editor
    // Reserve the same space on both sides, including the optional fit-width button.
    private let sideWidth: CGFloat = 28 + 52 + 28 + 26

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                IconButton(icon: "minus", label: "缩小 (⌘−)", size: 28, fontSize: 13) {
                    editor.setZoom(editor.zoom / 1.25)
                }.disabled(editor.zoom <= 0.25)
                Button { editor.setZoom(1) } label: {
                    Text("\(Int((editor.zoom * 100).rounded()))%").monospacedDigit()
                        .font(.system(size: 12, weight: .medium)).frame(width: 52, height: 28)
                }.buttonStyle(ActionStyle()).help("适合窗口 (⌘0)")
                IconButton(icon: "plus", label: "放大 (⌘+)", size: 28, fontSize: 13) {
                    editor.setZoom(editor.zoom * 1.25)
                }.disabled(editor.zoom >= editor.maxZoom)
                if shot.photo.size.height > shot.photo.size.width * 1.5 {
                    IconButton(icon: "arrow.left.and.right", label: "适合宽度，从顶部查看", size: 26, fontSize: 13) {
                        editor.fitWidth()
                    }
                }
            }.fixedSize().frame(minWidth: sideWidth, alignment: .leading)
            Spacer(minLength: 6)
            if editor.crop != nil {
                CropControls(editor: editor).frame(height: 44)
                    .shadow(color: .black.opacity(0.08), radius: 9, y: 4)
            } else {
                ViewThatFits(in: .horizontal) {
                    ToolPalette(shot: shot, editor: editor, compact: false)
                    ToolPalette(shot: shot, editor: editor, compact: true)
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 4) {
                PinActions(studio: studio)
                IconButton(icon: "doc.on.doc", label: "复制图片 (⌘C)") { studio.output(.copy) }
                IconButton(icon: "square.and.arrow.down", label: "导出图片 (⌘S)") { studio.output(.save) }
            }.fixedSize().frame(minWidth: sideWidth, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
    }
}

struct Workspace: View {
    @ObservedObject var studio: Studio
    @LocalState private var dropping = false
    @Environment(\.colorScheme) var scheme

    var body: some View {
        ZStack {
            if let shot = studio.current {
                VStack(spacing: 4) {
                    DrawingSurface(shot: shot, editor: studio.editor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                    EditorControls(shot: shot, studio: studio, editor: studio.editor)
                }
            } else if studio.loading == nil {
                CommandButton(icon: "folder", title: "打开图片", outlined: true) { studio.openImage() }
            }
            if studio.loading != nil {
                ProgressView().controlSize(.small).padding(12).background(.regularMaterial, in: Circle())
                    .accessibilityLabel("正在读取最近图片")
            }
            if let text = studio.toast {
                VStack {
                    Label(text, systemImage: "checkmark.circle.fill").lineLimit(1)
                        .foregroundStyle(.white).font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.black.opacity(0.8), in: Capsule()).padding(.top, 16)
                    Spacer()
                }.allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: studio.toast)
        .background((scheme == .light ? Color(red: 0.959, green: 0.963, blue: 0.975) : Color(white: 0.12)).ignoresSafeArea())
        .overlay {
            if dropping { RoundedRectangle(cornerRadius: 15).strokeBorder(violet, lineWidth: 3) }
        }
        .dropDestination(for: URL.self, action: { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            studio.open(url)
            return true
        }, isTargeted: { dropping = $0 })
        .tint(violet)
    }
}

private struct RecentList: View {
    @ObservedObject var studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近图片").font(.headline)
                Spacer()
                Button("清空") { studio.clearHistory() }.disabled(studio.recent.isEmpty)
            }
            if studio.recent.isEmpty {
                Text("本次使用期间的截图和打开的图片会出现在这里。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(studio.recent) { entry in
                            Button { studio.switchTo(entry) } label: {
                                HStack(spacing: 10) {
                                    Image(nsImage: entry.thumbnail).resizable().scaledToFill()
                                        .frame(width: 65, height: 41).clipShape(RoundedRectangle(cornerRadius: 5))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title).lineLimit(1)
                                        Text(entry.dimensions).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if studio.current?.id == entry.id { Image(systemName: "checkmark") }
                                }.padding(6)
                            }.buttonStyle(ActionStyle(selected: studio.current?.id == entry.id))
                        }
                    }
                }.frame(height: min(300, CGFloat(studio.recent.count) * 57))
                Text("临时缓存在本机，退出时清空").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Button("打开标注示例") { studio.example() }
        }.frame(width: 270).padding(16)
    }
}

private struct PinActions: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 0) {
            IconButton(icon: "pin", label: "置顶当前图片 (⌘P)") { studio.output(.pin) }
                .overlay(alignment: .topTrailing) {
                    if !studio.pins.isEmpty {
                        Text(String(studio.pins.count)).font(.system(size: 9, weight: .semibold))
                            .frame(minWidth: 14, minHeight: 14).foregroundStyle(.white).background(violet, in: Capsule())
                            .offset(x: 4, y: -4)
                            .allowsHitTesting(false)
                    }
                }
            Button { studio.popover = .pins } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 32)
            }
            .buttonStyle(ActionStyle(selected: studio.popover == .pins))
            .accessibilityLabel("剪贴板贴图与贴图管理").help("剪贴板贴图与贴图管理")
            .popover(isPresented: studio.showing(.pins)) { PinList(studio: studio) }
        }
    }
}

private struct PinList: View {
    @ObservedObject var studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                studio.popover = nil
                studio.clipboard(pin: true)
            } label: {
                HStack {
                    Label("从剪贴板贴图", systemImage: "doc.on.clipboard")
                    Spacer()
                    Text(studio.shortcutLabel(.pinClipboard)).foregroundStyle(.secondary)
                }.padding(7)
            }.buttonStyle(ActionStyle())
            Divider()
            Text("桌面贴图 · \(studio.pins.count)").font(.headline)
            if !studio.pins.isEmpty {
                ScrollView {
                    ForEach(studio.pins) { pin in
                        HStack {
                            Image(decorative: pin.pixels, scale: 1).resizable().scaledToFill().frame(width: 62, height: 39)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                            Text(pin.shot.title).lineLimit(1)
                            Spacer()
                            IconButton(icon: "pencil", label: "继续标注") { pin.onAction?(.edit) }
                            IconButton(icon: "xmark", label: "关闭", fontSize: 12) { studio.remove(pin) }
                        }
                    }
                }.frame(height: min(260, CGFloat(studio.pins.count) * 49))
                HStack {
                    Button(studio.pinsHidden ? "显示全部" : "隐藏全部") { studio.togglePins() }
                    Spacer()
                    Button("关闭全部") { studio.closePins() }
                }
            } else {
                Text("还没有贴图。点击图钉可置顶当前图片。").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Text("拖动贴图可移动，拖动边缘、四角或滚动可等比缩放。按住 ⌥ 滚动可调节透明度，双击关闭。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(width: 280).padding(16)
    }
}

// A status-menu command must not activate the app and bring its editor along.
final class SettingsPanel: NSPanel {
    private let studio: Studio
    private let helpPopover = NSPopover()
    private weak var helpAnchor: SettingsHelpIcon?
    private var pendingHelp: Task<Void, Never>?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(studio: Studio) {
        self.studio = studio
        let host = NSHostingView(rootView: Preferences(studio: studio))
        super.init(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                   styleMask: [.titled, .closable, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "OreoShot 设置"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        animationBehavior = .none
        contentView = host
        helpPopover.behavior = .applicationDefined
        helpPopover.animates = false
    }

    func present() {
        let pointer = NSEvent.mouseLocation
        if let target = NSScreen.screens.first(where: { $0.frame.containsScreenPoint(pointer) }) ?? NSScreen.main,
           !isVisible || screen != target || !isOnActiveSpace {
            let area = target.visibleFrame
            setFrameOrigin(NSPoint(x: (area.midX - frame.width / 2).rounded(),
                                   y: (area.midY - frame.height / 2).rounded()))
        }
        // Ordering a hideable panel while the app is hidden also unhides its editor.
        canHide = false
        orderFrontRegardless()
        makeKey()
        canHide = true
    }

    override func becomeKey() {
        super.becomeKey()
        studio.refreshLoginStatus()
        studio.refreshEscape()
    }

    override func resignKey() {
        dismissHelp()
        super.resignKey()
        studio.cancelShortcut()
        studio.refreshEscape()
    }

    override func close() {
        dismissHelp()
        super.close()
        if studio.settingsPanel === self { studio.settingsPanel = nil }
    }

    override func cancelOperation(_ sender: Any?) { close() }

    // Keep the short hover delay local to settings. Moving away cancels
    // the pending hint before it can appear over a different setting.
    fileprivate func scheduleHelp(for icon: SettingsHelpIcon) {
        dismissHelp()
        helpAnchor = icon
        pendingHelp = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, self.isKeyWindow,
                  let icon = self.helpAnchor, icon.window === self else { return }
            self.showHelp(for: icon)
        }
    }

    private func showHelp(for icon: SettingsHelpIcon) {
        let label = NSTextField(wrappingLabelWithString: icon.hint)
        label.preferredMaxLayoutWidth = 240
        let stack = NSStackView(views: [label])
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        stack.frame.size = stack.fittingSize
        let controller = NSViewController()
        controller.view = stack
        helpPopover.contentViewController = controller
        helpPopover.contentSize = stack.fittingSize
        helpPopover.show(relativeTo: icon.bounds, of: icon, preferredEdge: .maxY)
    }

    fileprivate func dismissHelp(for icon: SettingsHelpIcon? = nil) {
        if let icon, helpAnchor !== icon { return }
        pendingHelp?.cancel()
        pendingHelp = nil
        helpAnchor = nil
        helpPopover.close()
    }
}

private struct HelpTip: NSViewRepresentable {
    let text: String

    init(_ text: String) { self.text = text }

    func makeNSView(context: Context) -> SettingsHelpIcon {
        SettingsHelpIcon(frame: .zero)
    }

    func updateNSView(_ icon: SettingsHelpIcon, context: Context) {
        guard icon.hint != text else { return }
        (icon.window as? SettingsPanel)?.dismissHelp(for: icon)
        icon.hint = text
        icon.setAccessibilityLabel(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SettingsHelpIcon, context: Context) -> CGSize? {
        CGSize(width: 18, height: 18)
    }
}

private final class SettingsHelpIcon: NSImageView {
    var hint = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageScaling = .scaleProportionallyDown
        contentTintColor = .secondaryLabelColor
        let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        (window as? SettingsPanel)?.scheduleHelp(for: self)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        (window as? SettingsPanel)?.dismissHelp(for: self)
    }
}

private struct Preferences: View {
    @ObservedObject var studio: Studio

    private var shortcutHint: String {
        if let error = studio.shortcutError { return error }
        if !studio.shortcuts.enabled { return "已停用全局快捷键，重新开启后保留原设置。" }
        if studio.editingShortcut != nil { return "按 Esc 取消，按 Delete 清除。" }
        return "取消勾选可停用，点击按键框可修改。"
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try studio.setLaunchAtLogin(enabled)
        } catch {
            guard studio.loginStatus != .requiresApproval,
                  let panel = studio.settingsPanel else { return }
            let alert = NSAlert()
            alert.messageText = "无法更改自动启动设置"
            alert.informativeText = error.localizedDescription
            alert.beginSheetModal(for: panel)
        }
    }

    // Errors, disabled state and shortcut editing need persistent feedback;
    // the resting hint lives in the header's help popover.
    private var inlineShortcutHint: String? {
        if studio.shortcutError != nil || !studio.shortcuts.enabled || studio.editingShortcut != nil {
            return shortcutHint
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("全局快捷键").font(.headline)
                HelpTip(shortcutHint)
                Toggle("启用全局快捷键", isOn: Binding(get: { studio.shortcuts.enabled }, set: studio.setShortcutsEnabled))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button("恢复默认") { studio.restoreShortcuts() }.buttonStyle(.link)
                    .disabled(!studio.shortcuts.enabled)
            }
            VStack(spacing: 6) {
                ForEach(Shortcut.allCases, id: \.self) { key in
                    let editing = studio.editingShortcut == key
                    let combo = studio.shortcuts.values[key]
                    let disabled = studio.shortcuts.disabled.contains(key)
                    HStack {
                        Toggle(key.title, isOn: Binding(
                            get: { combo == nil ? editing : !disabled },
                            set: { enabled in
                                if combo == nil { studio.editShortcut(key) }
                                else { studio.setShortcutEnabled(key, enabled) }
                            }
                        )).toggleStyle(.checkbox)
                        Spacer()
                        if studio.unavailable.contains(key) { Text("已占用").font(.caption).foregroundStyle(.orange) }
                        Button { studio.editShortcut(key) } label: {
                            Text(editing ? "请按快捷键" : combo?.label ?? "未设置")
                                .font(.system(size: 13, weight: .medium)).frame(width: 100, height: 29)
                        }.buttonStyle(ActionStyle(outline: true, selected: editing))
                            .opacity(studio.shortcuts.enabled ? (disabled && !editing ? 0.65 : 1) : 0.4)
                            .accessibilityLabel("修改" + key.title + "快捷键")
                    }
                }
            }
            .disabled(!studio.shortcuts.enabled)
            if let inlineShortcutHint {
                Text(inlineShortcutHint)
                    .font(.callout).foregroundStyle(studio.shortcutError == nil ? Color.secondary : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Toggle("登录时自动启动", isOn: Binding(get: { studio.loginStatus == .enabled }, set: setLaunchAtLogin))
                    .disabled(studio.loginStatus == .requiresApproval)
                if studio.loginStatus == .requiresApproval {
                    Spacer()
                    Button("在系统设置中允许") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.link)
                }
            }
            HStack(spacing: 6) {
                Toggle("截图包含鼠标指针", isOn: $studio.showCursor)
                HelpTip("长截图隐藏指针。\n录屏显示指针，不录制声音。")
            }
            HStack(spacing: 6) {
                Toggle("捕捉时隐藏 OreoShot 自身窗口", isOn: $studio.hideOwnWindowsDuringCapture)
                HelpTip("开启后，截图或录屏前会暂时收起\n编辑器、设置窗口和贴图。")
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("OreoShot  " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Link("产品主页", destination: URL(string: "https://akisaya.github.io/oreoshot/")!)
                        Link("GitHub", destination: URL(string: "https://github.com/akisaya/oreoshot")!)
                    }
                    .font(.callout)
                }
                Spacer()
                Button("退出应用") { NSApp.terminate(nil) }
            }
        }.frame(width: 300).padding(18).tint(violet)
    }
}
