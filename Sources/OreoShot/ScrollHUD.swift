import AppKit
import SwiftUI

@MainActor
final class ScrollTransition {
    private var panels: [OverlayPanel]

    init(panels: [OverlayPanel]) {
        self.panels = panels
    }

    func onCancel(_ cancel: @escaping () -> Void) {
        for panel in panels { panel.selector.cancelPendingScroll = cancel }
    }

    func reveal(completion: @escaping @MainActor () -> Void) {
        // The HUD and outline are already behind the selection. Remove the
        // frozen pixels before any wheel input so moving text never doubles.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for panel in panels {
            panel.ignoresMouseEvents = true
            panel.selector.layer?.contents = nil
        }
        CATransaction.commit()
        // Keep the same opacity-only handoff with Reduce Motion. Closing the
        // window synchronously would race WindowServer's hit-test update.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.08 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for panel in panels { panel.animator().alphaValue = 0 }
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.dismiss()
                completion()
            }
        }
    }

    func dismiss() {
        for panel in panels {
            panel.selector.cancelPendingScroll = nil
            panel.dismiss()
        }
        panels.removeAll()
    }
}

// The controls never move as the preview grows. The preview is a separate,
// click-through panel so the area between them stays usable.
struct ScrollLayout {
    static let barSize = CGSize(width: 318, height: 54)
    static let compactWidth: CGFloat = 276
    let bar: CGRect
    let preview: CGRect
    let showPreview: Bool

    @MainActor
    init(region: CaptureRegion) {
        let display = region.display.frame
        let screen = NSScreen.screens.first { $0.frame == display }?.visibleFrame ?? display
        self.init(clip: region.placement, screen: screen)
    }

    init(clip: CGRect, screen: CGRect) {
        let safe = screen.insetBy(dx: 12, dy: 12)
        var size = Self.barSize
        let gap: CGFloat = 12
        let below = clip.minY - size.height - gap
        let above = clip.maxY + gap
        let right = clip.maxX + gap
        let left = clip.minX - gap
        var x = clip.midX - size.width / 2
        var y = below
        if below < safe.minY {
            if above + size.height <= safe.maxY { y = above }
            else {
                y = safe.minY + 4
                let room = max(safe.maxX - right, left - safe.minX)
                if room < size.width && room >= Self.compactWidth { size.width = Self.compactWidth }
                if right + size.width <= safe.maxX { x = right }
                else if left - size.width >= safe.minX { x = left - size.width }
            }
        }
        let bar = CGRect(x: min(max(x.rounded(), safe.minX), safe.maxX - size.width),
                         y: min(max(y.rounded(), safe.minY), safe.maxY - size.height),
                         width: size.width, height: size.height)
        self.bar = bar

        // Include space for the shadow without reducing the visible gutter.
        let width: CGFloat = 164
        let fitsRight = right + width - 10 <= safe.maxX
        let fitsLeft = left - width + 10 >= safe.minX
        let px = fitsRight ? right - 10 : (fitsLeft ? left - width + 10 : safe.maxX - width)
        var bottom = safe.minY
        var top = safe.maxY
        if bar.maxX > px && bar.minX < px + width {
            if bar.midY < safe.midY { bottom = bar.maxY + 4 }
            else { top = bar.minY - 4 }
        }
        let h = min(580, max(200, clip.height + 20), top - bottom)
        let py = min(top - h, max(bottom, clip.maxY + 10 - h))
        preview = CGRect(x: px.rounded(), y: py.rounded(), width: width, height: h)
        showPreview = fitsRight || fitsLeft
    }
}

final class ScrollPanel: NSPanel {
    private let preview: NSPanel
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(capture: ScrollCapture) {
        let layout = ScrollLayout(region: capture.region)
        let style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        preview = NSPanel(contentRect: layout.preview, styleMask: style, backing: .buffered, defer: false)
        super.init(contentRect: layout.bar, styleMask: style, backing: .buffered, defer: false)
        capture.showsPreview = layout.showPreview
        for panel in [self, preview] {
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .statusBar
            panel.identifier = .captureOverlay
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        }
        preview.ignoresMouseEvents = true
        preview.hasShadow = false
        let sheet = NSHostingView(rootView: ScrollPreview(capture: capture))
        sheet.sizingOptions = []
        preview.contentView = sheet
        preview.setFrame(layout.preview, display: false)
        hasShadow = true
        isMovableByWindowBackground = true
        let host = NSHostingView(rootView: ScrollHUD(capture: capture, compact: layout.bar.width == ScrollLayout.compactWidth))
        host.sizingOptions = []
        contentView = host
        setFrame(layout.bar, display: false)
    }

    func present() {
        preview.orderFrontRegardless()
        orderFrontRegardless()
        makeKey()
    }

    func dismiss() {
        preview.close()
        close()
    }
}

struct ScrollPreview: View {
    @ObservedObject var capture: ScrollCapture

    var body: some View {
        ZStack(alignment: .top) {
            if capture.showsPreview, let progress = capture.progress, let image = progress.thumbnail {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                Image(decorative: image, scale: 2)
                    .resizable().interpolation(.high).scaledToFit()
                    .overlay(alignment: .top) {
                        if progress.height > capture.region.width * 6 {
                            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 26)
                                .overlay(Image(systemName: "ellipsis").foregroundStyle(.white).font(.caption))
                        }
                    }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(.white.opacity(0.6), lineWidth: 1))
                    .background(shape.stroke(.black.opacity(0.18), lineWidth: 1))
                    .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(10).accessibilityHidden(true)
    }
}

private typealias HoverState = SwiftUI.State<Bool>

extension View {
    func scrollBarBackground(compact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return frame(width: compact ? ScrollLayout.compactWidth : ScrollLayout.barSize.width,
                     height: ScrollLayout.barSize.height)
            .background(LinearGradient(colors: [Color(nsColor: NSColor(rgb: 0x313137)),
                                                 Color(nsColor: NSColor(rgb: 0x222228))],
                                       startPoint: .top, endPoint: .bottom).opacity(0.98), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
            .environment(\.colorScheme, .dark)
    }
}

struct ScrollButtonStyle: ButtonStyle {
    var primary = false
    var quiet = false
    @Environment(\.isEnabled) private var enabled
    @HoverState private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule()
        configuration.label
            .foregroundStyle(.white.opacity(quiet && !hover ? 0.65 : 1))
            .background {
                if primary {
                    shape.fill(LinearGradient(colors: [Color(nsColor: NSColor(rgb: 0x7967FF)),
                                                       Color(nsColor: NSColor(rgb: 0x604BE7))],
                                              startPoint: .top, endPoint: .bottom))
                        .overlay(shape.strokeBorder(.white.opacity(0.2), lineWidth: 0.75))
                } else {
                    shape.fill(.white.opacity(quiet ? 0 : 0.10))
                }
            }
            .overlay(shape.fill(.white.opacity(hover && enabled ? 0.09 : 0)))
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.38)
            .brightness(configuration.isPressed ? -0.14 : 0)
            .onHover { hover = $0 }
    }
}

struct ScrollHUD: View {
    @ObservedObject var capture: ScrollCapture
    var compact = false
    private var progress: ScrollProgress? { capture.progress }
    private var running: Bool { capture.automatic == .running }

    private var permissionInstructions: String {
        if #available(macOS 27.3, *) {
            return """
            在「隐私与安全 → 系统与 App 保护覆盖」中选择 OreoShot。若未列出，点「+」从「最近请求」中添加。

            在系统弹窗中点「覆盖系统保护」，允许控制整台 Mac 和所有 App。
            若只授权部分 App，点「选取 App」。
            """
        }
        if #available(macOS 27, *) {
            return "在「隐私与安全 → 设备控制和数据访问」中为 OreoShot 开启控制权限。"
        }
        return "在「隐私与安全性 → 辅助功能」中打开 OreoShot 旁边的开关。找不到 OreoShot 时，点「+」添加。"
    }

    private var status: (title: String, color: Color) {
        let mint = Color(nsColor: NSColor(rgb: 0x55DFB2))
        let amber = Color(nsColor: NSColor(rgb: 0xFFC363))
        if capture.stopping { return ("正在生成长图", .secondary) }
        guard let progress else { return ("正在准备", .secondary) }
        if progress.status == .limit { return ("已达长度上限", amber) }
        if progress.status == .lost { return ("未对齐，请回滚", amber) }
        if progress.status == .revisiting { return ("请滚回拼接处", amber) }
        switch capture.automatic {
        case .running: return ("自动滚动", mint)
        case .manual: return ("手动滚动", Color(nsColor: NSColor(rgb: 0xA99DFF)))
        case .stationary: return progress.height > capture.region.height ? ("滚动已停止", mint) : ("页面未滚动", amber)
        case .permission: return ("设置控制权限", amber)
        case .windowChanged: return ("请恢复原窗口", amber)
        }
    }

    private var thumbnail: some View {
        Button { capture.showsPreview.toggle() } label: {
            let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            ZStack {
                if let image = progress?.thumbnail {
                    Image(decorative: image, scale: 2)
                        .resizable().interpolation(.high).scaledToFill()
                        .frame(width: 29, height: 34, alignment: .bottom).clipped()
                } else {
                    Image(systemName: "arrow.down.square").foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: 29, height: 34)
            .background(.white.opacity(0.1)).clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.32), lineWidth: 0.75))
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(status.color)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color(nsColor: NSColor(rgb: 0x27272D)), lineWidth: 2))
                    .offset(x: 2, y: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(capture.showsPreview ? "收起长截图预览" : "展开长截图预览")
        .help(capture.showsPreview ? "收起预览" : "展开预览")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            if capture.automatic == .permission && progress?.status != .lost {
                Button(action: capture.openControlSettings) {
                    HStack(spacing: 3) {
                        Text("设置控制权限")
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                    }.foregroundStyle(status.color)
                }
                .buttonStyle(.plain)
                .help(permissionInstructions + "已授权仍无法滚动时，请先保存图片，再退出并重新打开 OreoShot。也可继续手动滚动。")
                .accessibilityHint(permissionInstructions)
            } else {
                Text(status.title).foregroundStyle(.white)
            }
            Text(verbatim: "\(capture.region.width) × \(progress?.height ?? capture.region.height) px")
                .monospacedDigit().font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
        }
        .lineLimit(1).minimumScaleFactor(0.86)
        .font(.system(size: 13, weight: .semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        HStack(spacing: 0) {
            thumbnail.padding(.trailing, 12)
            details
            Button { capture.toggleAutomatic() } label: {
                Image(systemName: running ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .offset(x: running ? 0 : 1).frame(width: 34, height: 34)
            }
            .buttonStyle(ScrollButtonStyle()).disabled(!capture.canToggle)
            .accessibilityLabel(running ? "暂停自动滚动，切换到手动" : "开启自动滚动")
            .help(running ? "暂停并切换到手动滚动 (空格)" : "自动向下滚动 (空格)")
            .padding(.trailing, 8)
            Button { capture.stop() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                    if !compact { Text("完成").font(.system(size: 13, weight: .semibold)) }
                }.frame(width: compact ? 34 : 76, height: 34)
            }
            .buttonStyle(ScrollButtonStyle(primary: true)).disabled(!capture.canFinish)
            .help("完成并打开编辑器 (↩)").accessibilityLabel("完成")
            .padding(.trailing, 4)
            Button { capture.stop(keep: false) } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(ScrollButtonStyle(quiet: true)).disabled(capture.stopping)
            .help("取消长截图 (Esc)").accessibilityLabel("取消长截图")
        }
        .padding(.leading, 12).padding(.trailing, 7)
        .scrollBarBackground(compact: compact)
        .alert("自动滚动需要控制权限", isPresented: $capture.showsPermissionAlert) {
            Button("打开系统设置", action: capture.openControlSettings)
            Button("继续手动滚动", role: .cancel, action: capture.continueManually)
        } message: {
            Text("\(permissionInstructions)\n\n授权后回到原窗口，点播放继续。")
        }
    }
}
