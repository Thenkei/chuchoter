import XCTest
@testable import ChuchoterApp

final class AppVisualsTests: XCTestCase {
    func testStatusItemAppearanceUsesAssetBackedIdleVisual() {
        let appearance = StatusItemAppearanceResolver.resolve(recordingState: .idle, isDownloading: false)

        XCTAssertEqual(appearance.assetName, AppVisualAssetName.statusIcon)
        XCTAssertEqual(appearance.tintRole, .idle)
    }

    func testStatusItemAppearanceUsesRecordingTintWhenCapturing() {
        let appearance = StatusItemAppearanceResolver.resolve(recordingState: .recording, isDownloading: false)

        XCTAssertEqual(appearance.assetName, AppVisualAssetName.statusIcon)
        XCTAssertEqual(appearance.tintRole, .recording)
    }

    func testStatusItemAppearanceUsesTranscribingTintWhenProcessing() {
        let appearance = StatusItemAppearanceResolver.resolve(recordingState: .transcribing, isDownloading: false)

        XCTAssertEqual(appearance.assetName, AppVisualAssetName.statusIcon)
        XCTAssertEqual(appearance.tintRole, .transcribing)
    }

    func testStatusItemAppearanceUsesDownloadingTintWhenModelTransferIsActive() {
        let appearance = StatusItemAppearanceResolver.resolve(recordingState: .idle, isDownloading: true)

        XCTAssertEqual(appearance.assetName, AppVisualAssetName.statusIcon)
        XCTAssertEqual(appearance.tintRole, .downloading)
    }

    func testHUDOverlayStyleUsesGlassWhenAvailableAndTransparencyIsAllowed() {
        let style = HUDOverlayStyleResolver.resolve(
            osMajorVersion: 26,
            reduceTransparency: false,
            reduceMotion: false
        )

        XCTAssertEqual(style.surfaceKind, .glass)
        XCTAssertTrue(style.animateScale)
    }

    func testHUDOverlayStyleUsesOpaqueFallbackWhenTransparencyIsReduced() {
        let style = HUDOverlayStyleResolver.resolve(
            osMajorVersion: 26,
            reduceTransparency: true,
            reduceMotion: false
        )

        XCTAssertEqual(style.surfaceKind, .opaque)
        XCTAssertTrue(style.animateScale)
    }

    func testHUDOverlayStyleUsesMaterialFallbackBeforeMacOS26() {
        let style = HUDOverlayStyleResolver.resolve(
            osMajorVersion: 14,
            reduceTransparency: false,
            reduceMotion: false
        )

        XCTAssertEqual(style.surfaceKind, .material)
        XCTAssertTrue(style.animateScale)
    }

    func testHUDOverlayStyleDisablesScaleAnimationWhenMotionIsReduced() {
        let style = HUDOverlayStyleResolver.resolve(
            osMajorVersion: 26,
            reduceTransparency: false,
            reduceMotion: true
        )

        XCTAssertEqual(style.surfaceKind, .glass)
        XCTAssertFalse(style.animateScale)
    }

    func testHUDFeedbackMetadataForClipboardCopy() {
        XCTAssertEqual(HUDFeedback.copiedToClipboard.title, "Copied to clipboard")
        XCTAssertEqual(HUDFeedback.copiedToClipboard.tone, .success)
        XCTAssertEqual(HUDFeedback.copiedToClipboard.symbolName, "checkmark.circle.fill")
        XCTAssertEqual(HUDFeedback.copiedToClipboard.dismissDuration, .milliseconds(900))
    }

    func testHUDFeedbackMetadataForNoSpeechWarning() {
        XCTAssertEqual(HUDFeedback.noSpeechDetected.title, "No speech detected")
        XCTAssertEqual(HUDFeedback.noSpeechDetected.tone, .warning)
        XCTAssertEqual(HUDFeedback.noSpeechDetected.symbolName, "waveform.slash")
        XCTAssertEqual(HUDFeedback.noSpeechDetected.dismissDuration, .milliseconds(1300))
    }
}
