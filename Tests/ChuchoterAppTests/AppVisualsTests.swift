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
}
