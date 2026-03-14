import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let coordinator = TranscriptionCoordinator.shared
    private let popover = NSPopover()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        configurePopover()
        configureStatusItem()
        bindStatusItemAppearance()

        Task { @MainActor in
            await coordinator.prepareForLaunch()

            if coordinator.showingModelSetup {
                showPopover()
            }
        }
    }

    @objc
    private func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }

        showPopover()
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 440, height: 560)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarRootView(coordinator: coordinator)
                .frame(width: 440, height: 560)
        )
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else {
            return
        }

        button.action = #selector(togglePopover(_:))
        button.target = self
        button.imagePosition = .imageOnly
        button.toolTip = "Chuchoter"
        updateStatusItemAppearance(for: coordinator.recordingState, isDownloading: coordinator.downloadProgress != nil)
    }

    private func showPopover() {
        guard let button = statusItem.button, !popover.isShown else {
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.becomeKey()
    }

    private func bindStatusItemAppearance() {
        coordinator.$recordingState
            .combineLatest(coordinator.$downloadProgress)
            .receive(on: RunLoop.main)
            .sink { [weak self] recordingState, downloadProgress in
                self?.updateStatusItemAppearance(for: recordingState, isDownloading: downloadProgress != nil)
            }
            .store(in: &cancellables)
    }

    private func updateStatusItemAppearance(
        for recordingState: TranscriptionCoordinator.RecordingState,
        isDownloading: Bool
    ) {
        guard let button = statusItem.button else {
            return
        }

        let symbolName: String
        let tintColor: NSColor

        if isDownloading {
            symbolName = "arrow.down.circle"
            tintColor = .controlAccentColor
        } else {
            switch recordingState {
            case .idle:
                symbolName = "waveform.badge.mic"
                tintColor = .labelColor
            case .recording:
                symbolName = "record.circle.fill"
                tintColor = .systemRed
            case .transcribing:
                symbolName = "waveform.and.magnifyingglass"
                tintColor = .controlAccentColor
            }
        }

        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Chuchoter")
        button.contentTintColor = tintColor
    }
}
