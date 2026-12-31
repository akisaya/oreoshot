import SwiftUI
import ScreenCaptureKit

/// The swatch and clipboard use the same 8-bit sRGB value.
struct PickedColor: Equatable {
    let rgb: Int

    init(rgb: Int) { self.rgb = rgb }

    init?(_ source: NSColor) {
        guard let color = source.usingColorSpace(.sRGB) else { return nil }
        func byte(_ component: CGFloat) -> Int {
            Int((min(1, max(0, component)) * 255).rounded())
        }
        rgb = byte(color.redComponent) << 16 | byte(color.greenComponent) << 8 | byte(color.blueComponent)
    }

    var hex: String { String(format: "#%06X", rgb) }
    var label: String { "RGB  \(rgb >> 16), \(rgb >> 8 & 255), \(rgb & 255)" }
    var color: NSColor { NSColor(rgb: rgb) }
}

/// Keep the system sampler available without asking for new screen recording access.
@MainActor
private func sampleScreen() async -> NSColor? {
    let displays = CaptureDisplay.connected
    if !displays.isEmpty, CGPreflightScreenCaptureAccess(),
       let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
        // Freeze each display before showing any UI, including OreoShot's own
        // visible pins. Nothing is written to the screenshot history or disk.
        var panels = [PickerPanel]()
        for display in displays {
            guard let target = content.displays.first(where: { $0.displayID == display.id }),
                  let region = display.region(display.bounds) else { break }
            let filter = SCContentFilter(display: target, excludingWindows: [])
            guard let pixels = try? await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: region.configuration(cursor: false)
            ) else { break }
            panels.append(PickerPanel(frame: display.frame, image: pixels))
        }
        if panels.count == displays.count {
            return await PickerSession(panels: panels).run()
        }
    }
    return await withCheckedContinuation { continuation in
        NSColorSampler().show { continuation.resume(returning: $0) }
    }
}

@MainActor
final class ScreenColorPicker {
    typealias Sampler = @MainActor () async -> NSColor?
    private let sampler: Sampler
    private let pasteboard: NSPasteboard
    private var confirmation: NSPanel?
    private var dismissal: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general, sampler: @escaping Sampler = { await sampleScreen() }) {
        self.pasteboard = pasteboard
        self.sampler = sampler
    }

    func pick() async {
        dismissConfirmation()
        guard let source = await sampler(), !Task.isCancelled, let value = PickedColor(source) else { return }
        pasteboard.clearContents()
        let copied = pasteboard.setString(value.hex, forType: .string)
        showConfirmation(value, copied: copied)
    }

    func dismissConfirmation() {
        dismissal?.cancel()
        dismissal = nil
        confirmation?.orderOut(nil)
        confirmation = nil
    }

    private func showConfirmation(_ value: PickedColor, copied: Bool) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.containsScreenPoint(pointer) }) ?? NSScreen.main else { return }
        let host = NSHostingView(rootView: HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: value.color))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: PickerPalette.border)))
                .frame(width: 23, height: 23)
            Text(value.hex).font(.system(size: 14, weight: .semibold, design: .monospaced))
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "exclamationmark.circle")
                    .font(.system(size: 11, weight: .bold))
                Text(copied ? "已复制" : "复制失败").font(.system(size: 11, weight: .medium))
            }.foregroundStyle(.secondary)
        }
        .padding(.leading, 10).padding(.trailing, 13).padding(.vertical, 9)
        .background(Color(nsColor: PickerPalette.background), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(nsColor: PickerPalette.border)))
        .fixedSize())
        let rect = colorPanelFrame(near: pointer, size: host.fittingSize, in: screen.visibleFrame)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = host
        confirmation = panel
        panel.orderFrontRegardless()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1150))
            if !Task.isCancelled { self?.dismissConfirmation() }
        }
    }
}
