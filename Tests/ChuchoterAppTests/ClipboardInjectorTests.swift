import Foundation
import XCTest
@testable import ChuchoterApp

final class ClipboardInjectorTests: XCTestCase {
    @MainActor
    func testAutoPasteRestoresPreviousClipboardContents() async throws {
        let pasteboard = FakePasteboard(items: [makeSnapshot(text: "previous")])
        let poster = FakePasteCommandPoster()
        let injector = ClipboardInjector(
            pasteboard: pasteboard,
            pasteCommandPoster: poster,
            accessibilityChecker: { true },
            restoreDelay: .milliseconds(10)
        )

        injector.inject("transcript", autoPaste: true)

        XCTAssertEqual(poster.callCount, 1)
        XCTAssertEqual(pasteboard.items, [makeSnapshot(text: "transcript")])

        try await eventually {
            pasteboard.items == [self.makeSnapshot(text: "previous")]
        }
    }

    @MainActor
    func testAutoPasteDoesNotOverwriteClipboardChangesAfterInjection() async throws {
        let pasteboard = FakePasteboard(items: [makeSnapshot(text: "previous")])
        let poster = FakePasteCommandPoster()
        let injector = ClipboardInjector(
            pasteboard: pasteboard,
            pasteCommandPoster: poster,
            accessibilityChecker: { true },
            restoreDelay: .milliseconds(10)
        )

        injector.inject("transcript", autoPaste: true)
        pasteboard.writeString("user-updated")

        try await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(poster.callCount, 1)
        XCTAssertEqual(pasteboard.items, [makeSnapshot(text: "user-updated")])
    }

    @MainActor
    func testCopyModeLeavesTranscriptOnClipboard() {
        let pasteboard = FakePasteboard(items: [makeSnapshot(text: "previous")])
        let poster = FakePasteCommandPoster()
        let injector = ClipboardInjector(
            pasteboard: pasteboard,
            pasteCommandPoster: poster,
            accessibilityChecker: { true },
            restoreDelay: .milliseconds(10)
        )

        injector.inject("transcript", autoPaste: false)

        XCTAssertEqual(poster.callCount, 0)
        XCTAssertEqual(pasteboard.items, [makeSnapshot(text: "transcript")])
    }

    @MainActor
    private func eventually(
        timeoutNanoseconds: UInt64 = 1_000_000_000,
        pollIntervalNanoseconds: UInt64 = 20_000_000,
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds

        while DispatchTime.now().uptimeNanoseconds < deadline {
            if condition() {
                return
            }

            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }

        XCTFail("Condition was not satisfied before timeout")
    }

    private func makeSnapshot(text: String) -> PasteboardItemSnapshot {
        PasteboardItemSnapshot(dataByType: ["public.utf8-plain-text": Data(text.utf8)])
    }
}

@MainActor
private final class FakePasteboard: PasteboardHandling {
    private(set) var items: [PasteboardItemSnapshot]
    private(set) var changeCount: Int

    init(items: [PasteboardItemSnapshot] = [], changeCount: Int = 0) {
        self.items = items
        self.changeCount = changeCount
    }

    func snapshotItems() -> [PasteboardItemSnapshot] {
        items
    }

    func writeString(_ text: String) {
        items = [PasteboardItemSnapshot(dataByType: ["public.utf8-plain-text": Data(text.utf8)])]
        changeCount += 1
    }

    func restoreItems(_ items: [PasteboardItemSnapshot]) {
        self.items = items
        changeCount += 1
    }
}

private final class FakePasteCommandPoster: PasteCommandPosting {
    private(set) var callCount = 0

    func postPasteCommand() {
        callCount += 1
    }
}
