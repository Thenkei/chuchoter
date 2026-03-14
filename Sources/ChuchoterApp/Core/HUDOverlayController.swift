import AppKit
import Foundation

@MainActor
final class HUDOverlayController: HUDPresenting {
    private let panel: NSPanel
    private let label: NSTextField
    private var dismissTask: Task<Void, Never>?

    init() {
        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.label = NSTextField(labelWithString: "")

        panel.isOpaque = false
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.82)
        panel.level = .statusBar
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        label.font = .systemFont(ofSize: 18, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 24, y: 28, width: 292, height: 34)

        let contentView = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        contentView.addSubview(label)
        panel.contentView = contentView
    }

    func show(message: String) {
        dismissTask?.cancel()
        label.stringValue = message

        if let screenFrame = NSScreen.main?.visibleFrame {
            let origin = CGPoint(
                x: screenFrame.midX - (panel.frame.width / 2),
                y: screenFrame.maxY - 140
            )
            panel.setFrameOrigin(origin)
        }

        panel.orderFrontRegardless()

        dismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            panel.orderOut(nil)
        }
    }
}
