import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

@MainActor
protocol PasteboardHandling: AnyObject {
    var changeCount: Int { get }

    func snapshotItems() -> [PasteboardItemSnapshot]
    func writeString(_ text: String)
    func restoreItems(_ items: [PasteboardItemSnapshot])
}

protocol PasteCommandPosting {
    func postPasteCommand()
}

struct PasteboardItemSnapshot: Equatable {
    let dataByType: [String: Data]
}

@MainActor
final class SystemPasteboard: PasteboardHandling {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int {
        pasteboard.changeCount
    }

    func snapshotItems() -> [PasteboardItemSnapshot] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let dataByType = item.types.reduce(into: [String: Data]()) { partialResult, type in
                guard let data = item.data(forType: type) else {
                    return
                }
                partialResult[type.rawValue] = data
            }

            return PasteboardItemSnapshot(dataByType: dataByType)
        }
    }

    func writeString(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func restoreItems(_ items: [PasteboardItemSnapshot]) {
        pasteboard.clearContents()

        guard !items.isEmpty else {
            return
        }

        let pasteboardItems = items.map { snapshot in
            let item = NSPasteboardItem()
            for (type, data) in snapshot.dataByType {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return item
        }

        pasteboard.writeObjects(pasteboardItems)
    }
}

struct CGEventPasteCommandPoster: PasteCommandPosting {
    func postPasteCommand() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
        keyDown?.flags = .maskCommand

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        keyUp?.flags = .maskCommand

        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}

@MainActor
final class ClipboardInjector: ClipboardInjecting {
    private let pasteboard: any PasteboardHandling
    private let pasteCommandPoster: any PasteCommandPosting
    private let accessibilityChecker: @Sendable () -> Bool
    private let restoreDelay: Duration

    init(
        pasteboard: any PasteboardHandling = SystemPasteboard(),
        pasteCommandPoster: any PasteCommandPosting = CGEventPasteCommandPoster(),
        accessibilityChecker: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() || CGPreflightPostEventAccess() },
        restoreDelay: Duration = .seconds(1)
    ) {
        self.pasteboard = pasteboard
        self.pasteCommandPoster = pasteCommandPoster
        self.accessibilityChecker = accessibilityChecker
        self.restoreDelay = restoreDelay
    }

    func inject(_ text: String, autoPaste: Bool) {
        let shouldRestoreClipboard = autoPaste && accessibilityChecker()
        let originalItems = shouldRestoreClipboard ? pasteboard.snapshotItems() : []

        pasteboard.writeString(text)

        guard shouldRestoreClipboard else {
            return
        }

        let injectedChangeCount = pasteboard.changeCount
        pasteCommandPoster.postPasteCommand()
        restoreClipboardIfStillOwned(
            originalItems: originalItems,
            injectedChangeCount: injectedChangeCount
        )
    }

    private func restoreClipboardIfStillOwned(
        originalItems: [PasteboardItemSnapshot],
        injectedChangeCount: Int
    ) {
        let pasteboard = self.pasteboard
        let restoreDelay = self.restoreDelay

        Task { @MainActor in
            try? await Task.sleep(for: restoreDelay)

            guard pasteboard.changeCount == injectedChangeCount else {
                return
            }

            pasteboard.restoreItems(originalItems)
        }
    }
}
