import AppKit
import Foundation
import SwiftUI

@MainActor
final class HUDOverlayController: HUDPresenting {
    private let toastPanel: NSPanel
    private let toastLabel: NSTextField
    private let sessionPanel: NSPanel
    private let sessionHostingController: NSHostingController<SessionHUDView>
    private var dismissToastTask: Task<Void, Never>?

    init() {
        self.toastPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.toastLabel = NSTextField(labelWithString: "")
        self.sessionPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.sessionHostingController = NSHostingController(
            rootView: SessionHUDView(
                state: SessionHUDState(phase: .recording, elapsedSeconds: 0),
                icon: AppVisualCatalog.hudImage()
            )
        )

        configureToastPanel()
        configureSessionPanel()
    }

    func show(message: String) {
        dismissToastTask?.cancel()
        toastLabel.stringValue = message
        position(panel: toastPanel, topOffset: 140)
        toastPanel.orderFrontRegardless()

        dismissToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            toastPanel.orderOut(nil)
        }
    }

    func showSessionHUD(state: SessionHUDState) {
        sessionHostingController.rootView = SessionHUDView(state: state, icon: AppVisualCatalog.hudImage())
        position(panel: sessionPanel, topOffset: 96)
        sessionPanel.orderFrontRegardless()
    }

    func hideSessionHUD() {
        sessionPanel.orderOut(nil)
    }

    private func configureToastPanel() {
        toastPanel.isOpaque = false
        toastPanel.backgroundColor = NSColor.black.withAlphaComponent(0.82)
        toastPanel.level = .statusBar
        toastPanel.hasShadow = true
        toastPanel.ignoresMouseEvents = true
        toastPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        toastLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastLabel.frame = NSRect(x: 24, y: 28, width: 292, height: 34)

        let contentView = NSView(frame: toastPanel.contentRect(forFrameRect: toastPanel.frame))
        contentView.addSubview(toastLabel)
        toastPanel.contentView = contentView
    }

    private func configureSessionPanel() {
        sessionPanel.isOpaque = false
        sessionPanel.backgroundColor = .clear
        sessionPanel.level = .statusBar
        sessionPanel.hasShadow = true
        sessionPanel.ignoresMouseEvents = true
        sessionPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        sessionPanel.contentViewController = sessionHostingController
    }

    private func position(panel: NSPanel, topOffset: CGFloat) {
        guard let screenFrame = NSScreen.main?.visibleFrame else {
            return
        }

        let origin = CGPoint(
            x: screenFrame.midX - (panel.frame.width / 2),
            y: screenFrame.maxY - topOffset
        )
        panel.setFrameOrigin(origin)
    }
}
