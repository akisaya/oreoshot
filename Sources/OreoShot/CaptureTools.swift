import SwiftUI

enum CaptureCommand {
    case tool(Tool), adjust, crop, undo, redo, cancel, output(Destination)
    case recordMode(RecordingFormat?), startRecording
}

extension Tool {
    // Keep P for pinning in the screenshot overlay.
    var captureKey: String { self == .pen ? "B" : info.key }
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
            button("video", "录制选区", .recordMode(.defaultFormat)).disabled(editor.canvas != nil)
            button("pin", "置顶贴图 (P)", .output(.pin))
            button("square.and.arrow.down", "保存 (S)", .output(.save))
            button("xmark", "取消 (Esc)", .cancel)
            button("doc.on.doc", "复制并结束 (↩ / ⌘C)", .output(.copy), active: true)
        }.barBackground()
    }

    private func button(_ symbol: String, _ label: String, _ action: CaptureCommand, active: Bool = false) -> some View {
        Button { command(action) } label: {
            Group {
                if symbol == Tool.text.info.symbol {
                    Text("T").font(.system(size: 18, weight: .semibold, design: .serif))
                } else {
                    Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                }
            }.frame(width: 30, height: 30)
        }
        .buttonStyle(BarStyle(active: active))
        .accessibilityLabel(label).help(label)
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

struct CaptureStyles: View {
    @ObservedObject var editor: Editor
    var body: some View {
        HStack(spacing: 3) {
            ForEach([2, 4, 6, 8, 10], id: \.self) { width in
                Button { editor.changeWidth(CGFloat(width)) } label: {
                    Circle().frame(width: CGFloat(width), height: CGFloat(width)).frame(width: 24, height: 24)
                }
                .buttonStyle(BarStyle(active: editor.thickness == CGFloat(width)))
                .help("线宽和字号 · \(width) pt").accessibilityLabel("线宽 \(width) pt")
            }
            Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 16).padding(.horizontal, 5)
            ForEach(Editor.inks.indices, id: \.self) { i in
                let color = NSColor(rgb: Editor.inks[i])
                Button { editor.changeInk(color) } label: {
                    Circle().fill(Color(nsColor: color)).frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(.white.opacity(0.3)))
                        .frame(width: 24, height: 24)
                        .overlay {
                            if editor.ink.isEqual(color) {
                                Circle().stroke(.white, lineWidth: 1.5).frame(width: 20, height: 20)
                            }
                        }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(Editor.inkNames[i]).accessibilityLabel(Editor.inkNames[i])
            }
        }.barBackground()
    }
}
