import SwiftUI

enum CaptureCommand {
    case tool(Tool), adjust, crop, undo, redo, cancel, output(Destination)
    case recordMode(RecordingFormat?), startRecording, chooseScrollMode, startScrolling(ScrollMode)
}

extension Tool {
    // Keep P for pinning in the screenshot overlay.
    var captureKey: String { self == .pen ? "B" : info.key }
}

extension ToolbarIcon {
    @ViewBuilder
    func image(size: CGFloat) -> some View {
        switch self {
        case .system(let name):
            Image(systemName: name).font(.system(size: size, weight: .medium))
        case .text:
            Text("T").font(.system(size: size + 3, weight: .semibold, design: .serif))
        case .mosaic:
            PixelPattern().frame(width: 16, height: 16)
        }
    }

    // Balance the visible strokes in the capture bar's 30 pt buttons.
    // The pin carries its weight at the head, the save symbol at the tray.
    // Apply offsets inside the button so hover and hit areas stay centered.
    fileprivate var captureImage: some View {
        let metrics: (size: CGFloat, x: CGFloat, y: CGFloat)
        switch self {
        case .system("arrow.up.right"):        metrics = (16, -0.5, 0.5)
        case .system("pencil.tip"):            metrics = (16, 0, 0)
        case .system("highlighter"):           metrics = (15, 0, -0.5)
        case .text:                            metrics = (15, 0, 1)
        case .system("square.and.pencil"):     metrics = (15, -0.5, -0.5)
        case .system("video"):                 metrics = (15, -1, 0)
        case .system("pin"):                   metrics = (14.5, 0, 1)
        case .system("square.and.arrow.down"): metrics = (15, 0, -1.5)
        case .system("doc.on.doc"):            metrics = (14, 0, 0)
        default:                               metrics = (15, 0, 0)
        }
        return image(size: metrics.size).offset(x: metrics.x, y: metrics.y)
    }

    func help(_ label: String) -> String {
        if case .mosaic = self { return label + " · 拖动框选要打码的区域" }
        return label
    }
}

// Keep the same 4 pt pixels in the square tool icon and the wider effect samples.
private struct PixelPattern: View {
    var body: some View {
        Canvas { context, size in
            let tones = [
                1.00, 0.40, 0.75, 0.25,
                0.55, 0.85, 0.22, 1.00,
                0.90, 0.28, 1.00, 0.52,
                0.36, 1.00, 0.58, 0.84
            ]
            let columns = Int(ceil(size.width / 4))
            for row in 0..<4 {
                for column in 0..<columns {
                    context.opacity = tones[(row * 4 + column) % tones.count]
                    let tile = CGRect(x: column * 4, y: row * 4, width: 4, height: 4)
                    context.fill(Path(tile), with: .foreground)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

private typealias HoverState = SwiftUI.State<Bool>

private struct BarStyle: ButtonStyle {
    var active = false
    @HoverState private var hover = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .opacity(enabled ? 1 : 0.32)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? Color(red: 0.39, green: 0.32, blue: 0.95) : .white.opacity(hover && enabled ? 0.14 : 0))
            }
            .brightness(configuration.isPressed ? -0.12 : 0)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

private extension View {
    func barBackground() -> some View {
        self.fixedSize().padding(6)
            .background(Color(red: 0.12, green: 0.12, blue: 0.145, opacity: 0.98), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.24)))
            .environment(\.colorScheme, .dark)
    }
}

struct BarGrip: NSViewRepresentable {
    let move: (CGSize) -> Void
    final class Handle: NSView {
        var move: ((CGSize) -> Void)?
        private var previous = CGPoint.zero
        override func resetCursorRects() { registerCursor(.openHand, in: bounds) }
        override func mouseDown(with event: NSEvent) { previous = event.locationInWindow }
        override func mouseDragged(with event: NSEvent) {
            let point = event.locationInWindow
            move?(CGSize(width: point.x - previous.x, height: previous.y - point.y))
            previous = point
        }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.withAlphaComponent(0.48).setFill()
            for x in [-2.5, 2.5] {
                for y in [-5.0, 0, 5] {
                    NSBezierPath(ovalIn: CGRect(x: bounds.midX + x - 1.25, y: bounds.midY + y - 1.25,
                                               width: 2.5, height: 2.5)).fill()
                }
            }
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.move = move }
}

struct CaptureBar: View {
    @ObservedObject var editor: Editor
    @ObservedObject var markup: Markup
    let command: (CaptureCommand) -> Void
    let move: (CGSize) -> Void

    // Resolve SwiftUI layout and symbols once, without creating a window or
    // requesting any screen content. The first mouse-up can then show the bar.
    @MainActor static func warmUp() {
        let bar = CaptureBar(editor: Editor(), markup: Markup(), command: { _ in }, move: { _ in })
        _ = NSHostingView(rootView: bar).fittingSize
    }

    private var separator: some View {
        Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 19).padding(.horizontal, 4)
    }

    var body: some View {
        HStack(spacing: 2) {
            BarGrip(move: move).frame(width: 17, height: 30).help("拖动工具栏 · Tab 隐藏或显示")
            let adjustable = markup.marks.isEmpty && markup.cropRect == nil
            button("viewfinder", adjustable ? "调整选区" : "撤销裁切和标注后可调整选区", .adjust, active: editor.canvas == nil)
                .disabled(!adjustable)
            button("crop", "裁切 (⌘K)", .crop)
            separator
            ForEach(Tool.allCases, id: \.self) { tool in
                button(tool.info.symbol, "\(tool.info.title) (\(tool.captureKey))", .tool(tool),
                       active: editor.canvas != nil && editor.tool == tool)
            }
            separator
            button("arrow.uturn.backward", "撤销 (⌘Z)", .undo).disabled(!markup.canUndo)
            button("arrow.uturn.forward", "重做 (⇧⌘Z)", .redo).disabled(!markup.canRedo)
            separator
            button("square.and.pencil", "打开编辑器 (E)", .output(.edit))
            button("arrow.down.square", editor.canvas == nil ? "长截图 · 手动 (⇧G) 或自动 (G)" : "调整选区后可开始长截图",
                   .chooseScrollMode).disabled(editor.canvas != nil)
            button("video", "录制选区", .recordMode(.defaultFormat)).disabled(editor.canvas != nil)
            button("pin", "置顶贴图 (P)", .output(.pin))
            button("square.and.arrow.down", "导出图片与压缩 (S)", .output(.save))
            button("xmark", "取消 (Esc)", .cancel)
            button("doc.on.doc", "复制并结束 (↩ / ⌘C)", .output(.copy), active: true)
        }.barBackground()
    }

    private func button(_ icon: ToolbarIcon, _ label: String, _ action: CaptureCommand, active: Bool = false) -> some View {
        Button { command(action) } label: {
            icon.captureImage.frame(width: 30, height: 30)
        }
        .buttonStyle(BarStyle(active: active))
        .accessibilityLabel(label).help(icon.help(label))
    }
}

struct ScrollSelectionBar: View {
    let region: CaptureRegion
    let command: (CaptureCommand) -> Void

    var body: some View {
        let valid = ScrollStitcher.supports(width: region.width, height: region.height)
        let compact = ScrollLayout(region: region).bar.width == ScrollLayout.compactWidth
        HStack(spacing: 6) {
            Button { command(.recordMode(nil)) } label: {
                Image(systemName: "camera").font(.system(size: 14, weight: .medium)).frame(width: 30, height: 30)
            }.buttonStyle(ScrollButtonStyle(quiet: true)).help("切换到截图").accessibilityLabel("切换到截图")
            Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 16)
            if valid {
                Button { command(.startScrolling(.manual)) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "computermouse").font(.system(size: 13, weight: .medium))
                        Text("手动滚动")
                    }.frame(maxWidth: .infinity).frame(height: 34)
                }
                .buttonStyle(ScrollButtonStyle())
                .help("用滚轮或触控板在截图框内向下滚动 (⇧↩)")
                Button { command(.startScrolling(.automatic)) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down.2").font(.system(size: 11, weight: .bold))
                        Text("自动滚动")
                    }.frame(maxWidth: .infinity).frame(height: 34)
                }
                .buttonStyle(ScrollButtonStyle(primary: true))
                .help("自动向下滚动 (↩) · 请把要滚动的内容放在截图框中央，避开侧栏")
            } else {
                Text("选区至少需 64 × 120 像素")
                    .foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity)
            }
            Button { command(.cancel) } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 30)
            }.buttonStyle(ScrollButtonStyle(quiet: true)).help("取消 (Esc)").accessibilityLabel("取消")
        }
        .padding(.horizontal, 7)
        .font(.system(size: 13, weight: .semibold))
        .scrollBarBackground(compact: compact)
    }
}

struct RecordBar: View {
    let format: RecordingFormat
    let region: CaptureRegion
    let command: (CaptureCommand) -> Void

    var body: some View {
        let size = format.dimensions(region)
        let valid = size.width >= 16 && size.height >= 16
        HStack(spacing: 4) {
            Button { command(.recordMode(nil)) } label: {
                Image(systemName: "camera").frame(width: 30, height: 30)
            }.buttonStyle(BarStyle()).help("切换到截图")
            Divider().frame(height: 19).padding(.horizontal, 3)
            ForEach(RecordingFormat.allCases, id: \.self) { option in
                Button { command(.recordMode(option)) } label: {
                    Text(option.rawValue.uppercased()).font(.system(size: 12, weight: .semibold))
                        .frame(width: 48, height: 30)
                }.buttonStyle(BarStyle(active: option == format))
                    .help(option == .gif ? "循环动图，适合短演示" : "H.264 视频，适合长时间录制")
            }
            let details = "\(size.width) × \(size.height) · \(format.fps) fps"
            Text(valid ? details : "请扩大选区")
                .foregroundStyle(.white.opacity(0.8)).font(.system(size: 12)).monospacedDigit()
                .padding(.horizontal, 8)
            Button { command(.cancel) } label: {
                Image(systemName: "xmark").frame(width: 30, height: 30)
            }.buttonStyle(BarStyle()).help("取消 (Esc)")
            Button { command(.startRecording) } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 10, height: 10)
                    Text("开始录制").font(.system(size: 13, weight: .semibold))
                }.frame(width: 91, height: 30).background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(BarStyle()).disabled(!valid).help("开始无声录制 (↩)")
        }.barBackground()
    }
}

struct MosaicPicker<Style: ButtonStyle>: View {
    @ObservedObject var editor: Editor
    let sampleWidth: CGFloat
    let buttonSize: CGSize
    let buttonStyle: (Bool) -> Style

    var body: some View {
        HStack(spacing: 4) {
            ForEach(MosaicStyle.allCases, id: \.self) { style in
                let selected = editor.mosaicStyle == style
                let label = style.rawValue + "打码"
                Button { editor.changeMosaic(style) } label: {
                    Group {
                        switch style {
                        case .pixelated:
                            PixelPattern()
                        case .solid:
                            RoundedRectangle(cornerRadius: 2).fill(Color(nsColor: editor.mosaicInk))
                                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.primary.opacity(0.3)))
                        }
                    }
                    .frame(width: sampleWidth, height: 16)
                    .frame(width: buttonSize.width, height: buttonSize.height)
                }
                .buttonStyle(buttonStyle(selected))
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(style == .pixelated ? "像素打码 · 将框选区域像素化" : "纯色打码 · 用不透明的颜色覆盖框选区域")
            }
        }
    }
}

struct CaptureStyles: View {
    @ObservedObject var editor: Editor
    // The selection can change without a tool change (V, undo or delete).
    @ObservedObject var markup: Markup
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Editor.inks.indices, id: \.self) { i in
                let color = editor.swatch(at: i)
                Button { editor.changeInk(color) } label: {
                    Circle().fill(Color(nsColor: color)).frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(.white.opacity(0.3)))
                        .frame(width: 24, height: 24)
                        .overlay {
                            if editor.isInkSelected(color) {
                                Circle().stroke(.white, lineWidth: 1.5).frame(width: 20, height: 20)
                            }
                        }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(Editor.inkNames[i]).accessibilityLabel(Editor.inkNames[i])
            }
            Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 16).padding(.horizontal, 5)
            if editor.editingMosaic {
                // Match the width of the five line weights so the floating bar stays put.
                MosaicPicker(editor: editor, sampleWidth: 48, buttonSize: CGSize(width: 64, height: 24)) {
                    BarStyle(active: $0)
                }
            } else {
                ForEach([2, 4, 6, 8, 10], id: \.self) { width in
                    Button { editor.changeWidth(CGFloat(width)) } label: {
                        Circle().frame(width: CGFloat(width), height: CGFloat(width)).frame(width: 24, height: 24)
                    }
                    .buttonStyle(BarStyle(active: editor.thickness == CGFloat(width)))
                    .help("线宽和字号 · \(width) pt").accessibilityLabel("线宽 \(width) pt")
                }
            }
        }.barBackground()
    }
}
