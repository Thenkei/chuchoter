import AVFoundation
import Carbon
import Foundation
import XCTest
@testable import ChuchoterApp

final class CoordinatorAndSettingsTests: XCTestCase {
    private var temporaryRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporaryRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chuchoter-coordinator-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRootDirectory, withIntermediateDirectories: true)
        setenv("CHUCHOTER_APP_SUPPORT_PATH", temporaryRootDirectory.path, 1)
        try AppPaths.ensureDirectoriesExist()
    }

    override func tearDownWithError() throws {
        unsetenv("CHUCHOTER_APP_SUPPORT_PATH")

        if let temporaryRootDirectory {
            try? FileManager.default.removeItem(at: temporaryRootDirectory)
        }

        temporaryRootDirectory = nil
        try super.tearDownWithError()
    }

    @MainActor
    func testAppSettingsUsesLaunchAtLoginControllerState() throws {
        let defaults = try makeDefaults()
        defaults.set(false, forKey: "launch_at_login")
        let controller = FakeLaunchAtLoginController(isEnabled: true)

        let settings = AppSettings(defaults: defaults, launchAtLoginController: controller)

        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertEqual(defaults.object(forKey: "launch_at_login") as? Bool, true)
    }

    @MainActor
    func testAppSettingsReadsPersistedShortChunkDuration() throws {
        let defaults = try makeDefaults()
        defaults.set(1.0, forKey: "chunk_duration_seconds")

        let settings = AppSettings(defaults: defaults, launchAtLoginController: FakeLaunchAtLoginController())

        XCTAssertEqual(settings.chunkDurationSeconds, 1.0)
    }

    @MainActor
    func testAppSettingsUsesDefaultRecordHotKeyWhenUnset() throws {
        let defaults = try makeDefaults()

        let settings = AppSettings(defaults: defaults, launchAtLoginController: FakeLaunchAtLoginController())

        XCTAssertEqual(settings.recordHotKey, .default)
        XCTAssertEqual(settings.recordHotKey.displayString, "Command + Shift + Space")
    }

    @MainActor
    func testAppSettingsPersistsCustomRecordHotKey() throws {
        let defaults = try makeDefaults()
        let settings = AppSettings(defaults: defaults, launchAtLoginController: FakeLaunchAtLoginController())
        let customHotKey = HotKeyDefinition(keyCode: UInt32(kVK_ANSI_R), modifiers: [.command, .option])

        settings.setRecordHotKey(customHotKey)

        let reloadedSettings = AppSettings(defaults: defaults, launchAtLoginController: FakeLaunchAtLoginController())

        XCTAssertEqual(reloadedSettings.recordHotKey, customHotKey)
        XCTAssertEqual(reloadedSettings.recordHotKey.displayString, "Command + Option + R")
    }

    @MainActor
    func testAppSettingsPersistsLaunchAtLoginAfterSuccessfulUpdate() throws {
        let defaults = try makeDefaults()
        let controller = FakeLaunchAtLoginController(isEnabled: false)
        let settings = AppSettings(defaults: defaults, launchAtLoginController: controller)

        try settings.setLaunchAtLoginEnabled(true)

        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertEqual(controller.lastRequestedValue, true)
        XCTAssertEqual(defaults.object(forKey: "launch_at_login") as? Bool, true)
    }

    @MainActor
    func testAppSettingsDoesNotPersistLaunchAtLoginOnFailure() throws {
        let defaults = try makeDefaults()
        let controller = FakeLaunchAtLoginController(isEnabled: false, error: TestError.launchAtLoginFailed)
        let settings = AppSettings(defaults: defaults, launchAtLoginController: controller)

        XCTAssertThrowsError(try settings.setLaunchAtLoginEnabled(true))
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertNil(defaults.object(forKey: "launch_at_login"))
    }

    func testUserDefaultsTranscriptHistoryStoreCapsAndClearsHistory() throws {
        let defaults = try makeDefaults()
        let store = UserDefaultsTranscriptHistoryStore(defaults: defaults, limit: 50)
        let records = (0..<60).map { index in
            TranscriptRecord(id: UUID(), createdAt: Date(timeIntervalSince1970: TimeInterval(index)), text: "record-\(index)")
        }

        store.save(records)

        XCTAssertEqual(store.load().count, 50)

        store.clear()

        XCTAssertTrue(store.load().isEmpty)
    }

    @MainActor
    func testCoordinatorShowsMicrophoneDeniedBanner() throws {
        let settings = try makeSettingsWithInstalledModel()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .denied)
        )

        coordinator.onAppear()

        XCTAssertEqual(coordinator.activeBannerState?.kind, .microphoneDenied)
        XCTAssertEqual(coordinator.activeBannerState?.action?.kind, .openMicrophoneSettings)
    }

    @MainActor
    func testCoordinatorShowsModelMissingBannerWhenRecordingWithoutInstalledModel() throws {
        let defaults = try makeDefaults()
        let settings = AppSettings(defaults: defaults, launchAtLoginController: FakeLaunchAtLoginController())
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized)
        )

        coordinator.toggleRecording()

        XCTAssertEqual(coordinator.activeBannerState?.kind, .modelMissing)
        XCTAssertEqual(coordinator.activeBannerState?.action?.kind, .openModelSetup)
        XCTAssertTrue(coordinator.showingModelSetup)
    }

    @MainActor
    func testCoordinatorSurfacesLaunchAtLoginFailureBanner() throws {
        let defaults = try makeDefaults()
        let settings = AppSettings(
            defaults: defaults,
            launchAtLoginController: FakeLaunchAtLoginController(isEnabled: false, error: TestError.launchAtLoginFailed)
        )
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized)
        )

        coordinator.updateLaunchAtLogin(true)

        XCTAssertEqual(coordinator.activeBannerState?.kind, .launchAtLoginFailure)
        XCTAssertEqual(coordinator.activeBannerState?.action?.kind, .retryLaunchAtLogin(true))
        XCTAssertFalse(settings.launchAtLogin)
    }

    @MainActor
    func testCoordinatorSurfacesInferenceFailureWithoutMutatingTranscriptHistory() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let historyStore = InMemoryHistoryStore()
        let capture = FakeAudioCapture()
        let bridge = FakeWhisperBridge(responses: [.failure(TestError.inferenceFailed)])
        let clipboard = FakeClipboardInjector()
        let hud = FakeHUDPresenter()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            historyStore: historyStore,
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge),
            clipboardInjector: clipboard,
            hudOverlayController: hud
        )

        await coordinator.startRecording()
        capture.emitChunk([0.2, 0.3, 0.4])
        try await eventually {
            coordinator.activeBannerState?.kind == .inferenceFailure
        }

        XCTAssertTrue(coordinator.transcript.isEmpty)
        XCTAssertTrue(coordinator.history.isEmpty)
        XCTAssertTrue(historyStore.records.isEmpty)
        XCTAssertTrue(clipboard.injectedTexts.isEmpty)
    }

    @MainActor
    func testCoordinatorIgnoresEmptyTranscriptionResults() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let historyStore = InMemoryHistoryStore()
        let capture = FakeAudioCapture()
        let bridge = FakeWhisperBridge(
            responses: [
                .success(
                    WhisperTranscriptionResult(
                        text: "",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                )
            ]
        )
        let clipboard = FakeClipboardInjector()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            historyStore: historyStore,
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge),
            clipboardInjector: clipboard,
            hudOverlayController: FakeHUDPresenter()
        )

        await coordinator.startRecording()
        capture.emitChunk([0.2, 0.3, 0.4])
        try await eventually {
            !coordinator.isInferencing
        }
        coordinator.stopRecording(shouldInjectResult: false)

        XCTAssertTrue(coordinator.transcript.isEmpty)
        XCTAssertTrue(coordinator.history.isEmpty)
        XCTAssertTrue(historyStore.records.isEmpty)
        XCTAssertTrue(clipboard.injectedTexts.isEmpty)
    }

    @MainActor
    func testStoppingSilentSessionShowsNoSpeechDetectedWithoutClipboardWrite() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let capture = FakeAudioCapture()
        let clipboard = FakeClipboardInjector()
        let hud = FakeHUDPresenter()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: FakeWhisperBridge()),
            clipboardInjector: clipboard,
            hudOverlayController: hud
        )

        await coordinator.startRecording()
        coordinator.stopRecording(shouldInjectResult: true)

        XCTAssertEqual(hud.feedbackEvents.last, .noSpeechDetected)
        XCTAssertTrue(clipboard.injectedTexts.isEmpty)
    }

    @MainActor
    func testToggleRecordingUsesAutoPasteSettingWhenStoppingFromMenuBar() async throws {
        let settings = try makeSettingsWithInstalledModel()
        settings.injectAtCursor = true
        let capture = FakeAudioCapture()
        let clipboard = FakeClipboardInjector()
        let hud = FakeHUDPresenter()
        let bridge = FakeWhisperBridge(
            responses: [
                .success(
                    WhisperTranscriptionResult(
                        text: "menu bar result",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                )
            ]
        )
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge),
            clipboardInjector: clipboard,
            hudOverlayController: hud
        )

        await coordinator.startRecording()
        capture.emitChunk([0.2, 0.3, 0.4])
        try await eventually {
            coordinator.transcript == "menu bar result" && !coordinator.isInferencing
        }

        coordinator.toggleRecording()

        XCTAssertEqual(clipboard.injectedTexts.count, 1)
        XCTAssertEqual(clipboard.injectedTexts.first?.text, "menu bar result")
        XCTAssertEqual(clipboard.injectedTexts.first?.autoPaste, true)
        XCTAssertEqual(hud.feedbackEvents.last, .insertedAtCursor)
    }

    @MainActor
    func testHotKeyReleaseMatchesMenuBarAutoPasteBehavior() async throws {
        let settings = try makeSettingsWithInstalledModel()
        settings.injectAtCursor = true
        let capture = FakeAudioCapture()
        let clipboard = FakeClipboardInjector()
        let hud = FakeHUDPresenter()
        let remappedHotKey = HotKeyDefinition(keyCode: UInt32(kVK_ANSI_R), modifiers: [.command, .option])
        settings.setRecordHotKey(remappedHotKey)
        let hotKeyController = FakeHotKeyController()
        let bridge = FakeWhisperBridge(
            responses: [
                .success(
                    WhisperTranscriptionResult(
                        text: "hotkey result",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                )
            ]
        )
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge),
            clipboardInjector: clipboard,
            hudOverlayController: hud,
            hotKeyController: hotKeyController,
            registerHotKeyOnInit: true
        )

        hotKeyController.onPress?()
        try await eventually {
            coordinator.recordingState == .recording
        }
        capture.emitChunk([0.2, 0.3, 0.4])
        try await eventually {
            coordinator.transcript == "hotkey result" && !coordinator.isInferencing
        }

        hotKeyController.onRelease?()

        XCTAssertEqual(hotKeyController.currentHotKey, remappedHotKey)
        XCTAssertEqual(clipboard.injectedTexts.count, 1)
        XCTAssertEqual(clipboard.injectedTexts.first?.text, "hotkey result")
        XCTAssertEqual(clipboard.injectedTexts.first?.autoPaste, true)
        XCTAssertEqual(hud.feedbackEvents.last, .insertedAtCursor)
    }

    @MainActor
    func testAccessibilityFallbackKeepsClipboardCopyFeedback() async throws {
        let settings = try makeSettingsWithInstalledModel()
        settings.injectAtCursor = true
        let permissionManager = FakePermissionManager(status: .authorized)
        permissionManager.accessibilityAuthorized = false
        let capture = FakeAudioCapture()
        let clipboard = FakeClipboardInjector()
        let hud = FakeHUDPresenter()
        let bridge = FakeWhisperBridge(
            responses: [
                .success(
                    WhisperTranscriptionResult(
                        text: "copied fallback",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                )
            ]
        )
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: permissionManager,
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge),
            clipboardInjector: clipboard,
            hudOverlayController: hud
        )

        await coordinator.startRecording()
        capture.emitChunk([0.2, 0.3, 0.4])
        try await eventually {
            coordinator.transcript == "copied fallback" && !coordinator.isInferencing
        }

        coordinator.toggleRecording()

        XCTAssertEqual(clipboard.injectedTexts.count, 1)
        XCTAssertEqual(clipboard.injectedTexts.first?.autoPaste, true)
        XCTAssertEqual(hud.feedbackEvents.last, .copiedToClipboard)
    }

    @MainActor
    func testSessionHUDTransitionsFromRecordingToTranscribingAndHidesOnFinalize() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let capture = FakeAudioCapture()
        capture.flushedSamples = [0.2, 0.3, 0.4]
        let hud = FakeHUDPresenter()
        let bridge = FakeWhisperBridge(
            responses: [
                .success(
                    WhisperTranscriptionResult(
                        text: "queued result",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                )
            ],
            responseDelayNanoseconds: 200_000_000
        )
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge),
            hudOverlayController: hud
        )

        await coordinator.startRecording()

        XCTAssertEqual(coordinator.sessionHUDState?.phase, .recording)
        XCTAssertEqual(hud.sessionStates.last?.phase, .recording)

        coordinator.stopRecording(shouldInjectResult: false)

        try await eventually {
            coordinator.sessionHUDState?.phase == .transcribing
        }
        XCTAssertEqual(hud.sessionStates.last?.phase, .transcribing)

        try await eventually {
            coordinator.sessionHUDState == nil && coordinator.recordingState == .idle
        }

        XCTAssertGreaterThanOrEqual(hud.hideSessionHUDCallCount, 1)
    }

    @MainActor
    func testPrepareForLaunchDoesNotPromptForMicrophoneAccess() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let permissionManager = FakePermissionManager(status: .notDetermined)
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: permissionManager
        )

        await coordinator.prepareForLaunch()

        XCTAssertEqual(permissionManager.requestMicrophoneAccessCallCount, 0)
    }

    @MainActor
    func testCoordinatorPersistsOneHistoryRecordPerCompletedSession() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let historyStore = InMemoryHistoryStore()
        let capture = FakeAudioCapture()
        let bridge = FakeWhisperBridge(
            responses: [
                .success(
                    WhisperTranscriptionResult(
                        text: "hello",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                ),
                .success(
                    WhisperTranscriptionResult(
                        text: "world",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                ),
            ]
        )
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            historyStore: historyStore,
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge)
        )

        await coordinator.startRecording()
        capture.emitChunk([0.2, 0.3, 0.4])
        capture.emitChunk([0.5, 0.6, 0.7])
        try await eventually {
            coordinator.transcript == "hello\nworld" && !coordinator.isInferencing
        }

        coordinator.stopRecording(shouldInjectResult: false)

        XCTAssertEqual(coordinator.history.count, 1)
        XCTAssertEqual(coordinator.history.first?.text, "hello world")
        XCTAssertEqual(historyStore.records.count, 1)
        XCTAssertEqual(historyStore.records.first?.text, "hello world")
    }

    @MainActor
    func testCoordinatorFinalizesQueuedSessionWithoutAutoPaste() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let historyStore = InMemoryHistoryStore()
        let capture = FakeAudioCapture()
        capture.flushedSamples = [0.2, 0.3, 0.4]
        let bridge = FakeWhisperBridge(
            responses: [
                .success(
                    WhisperTranscriptionResult(
                        text: "queued result",
                        segments: [],
                        duration: 1,
                        encodeMilliseconds: 1,
                        decodeMilliseconds: 1
                    )
                )
            ]
        )
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            historyStore: historyStore,
            capture: capture,
            bridgeFactory: FakeWhisperBridgeFactory(bridge: bridge)
        )

        await coordinator.startRecording()
        coordinator.stopRecording(shouldInjectResult: false)

        try await eventually {
            coordinator.history.first?.text == "queued result" && coordinator.recordingState == .idle
        }

        XCTAssertEqual(historyStore.records.first?.text, "queued result")
    }

    @MainActor
    func testCoordinatorSurfacesHotKeyRegistrationFailure() throws {
        let settings = try makeSettingsWithInstalledModel()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            hotKeyController: FakeHotKeyController(error: TestError.hotKeyRegistrationFailed),
            registerHotKeyOnInit: true
        )

        XCTAssertEqual(coordinator.activeBannerState?.kind, .hotKeyRegistrationFailure)
    }

    @MainActor
    func testCoordinatorReRegistersHotKeyWhenShortcutChanges() throws {
        let settings = try makeSettingsWithInstalledModel()
        let hotKeyController = FakeHotKeyController()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            hotKeyController: hotKeyController,
            registerHotKeyOnInit: true
        )
        let newHotKey = HotKeyDefinition(keyCode: UInt32(kVK_ANSI_R), modifiers: [.command, .option])

        coordinator.updateRecordHotKey(newHotKey)

        XCTAssertEqual(settings.recordHotKey, newHotKey)
        XCTAssertEqual(hotKeyController.registeredHotKeys, [.default, newHotKey])
        XCTAssertEqual(hotKeyController.currentHotKey, newHotKey)
    }

    @MainActor
    func testCoordinatorKeepsPreviousHotKeyWhenShortcutUpdateFails() throws {
        let settings = try makeSettingsWithInstalledModel()
        let failingHotKey = HotKeyDefinition(keyCode: UInt32(kVK_ANSI_R), modifiers: [.command, .option])
        let hotKeyController = FakeHotKeyController(failingHotKeys: [failingHotKey])
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            hotKeyController: hotKeyController,
            registerHotKeyOnInit: true
        )

        coordinator.updateRecordHotKey(failingHotKey)

        XCTAssertEqual(settings.recordHotKey, .default)
        XCTAssertEqual(hotKeyController.currentHotKey, .default)
        XCTAssertEqual(coordinator.activeBannerState?.kind, .hotKeyRegistrationFailure)
    }

    @MainActor
    func testCoordinatorQuitsImmediatelyWhenIdle() throws {
        let settings = try makeSettingsWithInstalledModel()
        let terminationSpy = TerminationSpy()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            quitHandler: { terminationSpy.terminate() }
        )

        coordinator.requestQuit()

        XCTAssertEqual(terminationSpy.callCount, 1)
        XCTAssertFalse(coordinator.showingQuitConfirmation)
    }

    @MainActor
    func testCoordinatorRequiresConfirmationBeforeQuittingDuringRecording() async throws {
        let settings = try makeSettingsWithInstalledModel()
        let terminationSpy = TerminationSpy()
        let coordinator = makeCoordinator(
            settings: settings,
            permissionManager: FakePermissionManager(status: .authorized),
            quitHandler: { terminationSpy.terminate() }
        )

        await coordinator.startRecording()
        coordinator.requestQuit()

        XCTAssertTrue(coordinator.showingQuitConfirmation)
        XCTAssertEqual(terminationSpy.callCount, 0)

        coordinator.cancelQuit()
        XCTAssertFalse(coordinator.showingQuitConfirmation)

        coordinator.requestQuit()
        coordinator.confirmQuit()

        XCTAssertEqual(terminationSpy.callCount, 1)
        XCTAssertFalse(coordinator.showingQuitConfirmation)
    }

    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "chuchoter.coordinator.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw XCTSkip("Unable to create isolated UserDefaults suite")
        }

        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @MainActor
    private func makeSettingsWithInstalledModel() throws -> AppSettings {
        let defaults = try makeDefaults()
        let modelURL = ModelPreset.mediumQ5.fileURL
        try Data("test-model".utf8).write(to: modelURL)
        let settings = AppSettings(defaults: defaults, launchAtLoginController: FakeLaunchAtLoginController())
        settings.setSelectedModelURL(modelURL)
        return settings
    }

    @MainActor
    private func makeCoordinator(
        settings: AppSettings,
        permissionManager: FakePermissionManager,
        historyStore: InMemoryHistoryStore = InMemoryHistoryStore(),
        capture: FakeAudioCapture = FakeAudioCapture(),
        bridgeFactory: FakeWhisperBridgeFactory = FakeWhisperBridgeFactory(bridge: FakeWhisperBridge()),
        clipboardInjector: FakeClipboardInjector = FakeClipboardInjector(),
        hudOverlayController: FakeHUDPresenter = FakeHUDPresenter(),
        hotKeyController: any HotKeyControlling = FakeHotKeyController(),
        quitHandler: @escaping @MainActor () -> Void = {},
        registerHotKeyOnInit: Bool = false
    ) -> TranscriptionCoordinator {
        TranscriptionCoordinator(
            settings: settings,
            permissionManager: permissionManager,
            modelDownloadClient: ModelDownloadClient(),
            historyStore: historyStore,
            bridgeFactory: bridgeFactory,
            clipboardInjector: clipboardInjector,
            hudOverlayController: hudOverlayController,
            hotKeyController: hotKeyController,
            quitHandler: quitHandler,
            capture: capture,
            registerHotKeyOnInit: registerHotKeyOnInit
        )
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
}

private enum TestError: LocalizedError {
    case launchAtLoginFailed
    case inferenceFailed
    case hotKeyRegistrationFailed

    var errorDescription: String? {
        switch self {
        case .launchAtLoginFailed:
            return "Launch at login failed"
        case .inferenceFailed:
            return "Inference failed"
        case .hotKeyRegistrationFailed:
            return "Hotkey registration failed"
        }
    }
}

private final class FakeLaunchAtLoginController: LaunchAtLoginControlling {
    private let currentValue: Bool
    private let error: Error?
    private(set) var lastRequestedValue: Bool?

    init(isEnabled: Bool = false, error: Error? = nil) {
        self.currentValue = isEnabled
        self.error = error
    }

    func isEnabled() -> Bool {
        currentValue
    }

    func setEnabled(_ enabled: Bool) throws {
        lastRequestedValue = enabled
        if let error {
            throw error
        }
    }
}

@MainActor
private final class FakePermissionManager: PermissionManaging {
    private let status: AVAuthorizationStatus
    private(set) var requestMicrophoneAccessCallCount = 0

    var microphoneStatus: AVAuthorizationStatus { status }
    var microphoneAuthorized: Bool { status == .authorized }
    var accessibilityAuthorized = true

    init(status: AVAuthorizationStatus) {
        self.status = status
    }

    func refresh() {}
    func requestMicrophoneAccess() async -> Bool {
        requestMicrophoneAccessCallCount += 1
        return microphoneAuthorized
    }
    func requestAccessibilityAccess() {}
    func openMicrophoneSettings() {}
    func openAccessibilitySettings() {}
}

private final class FakeAudioCapture: AudioCapturing {
    var onChunkReady: (@Sendable ([Float]) -> Void)?
    var onFailure: (@Sendable (Error) -> Void)?
    var flushedSamples: [Float]?

    func updateConfiguration(_ configuration: AudioCapture.ChunkConfiguration) {}
    func start() throws {}
    func stop() {}
    func flushRemainingSamples() -> [Float]? { flushedSamples }
    func requestRestart(reason: AudioCapture.RestartReason) {}

    func emitChunk(_ chunk: [Float]) {
        onChunkReady?(chunk)
    }
}

private final class FakeHotKeyController: HotKeyControlling {
    private let error: Error?
    private let failingHotKeys: Set<HotKeyDefinition>

    var onPress: (@MainActor () -> Void)?
    var onRelease: (@MainActor () -> Void)?
    private(set) var registeredHotKeys: [HotKeyDefinition] = []
    private(set) var currentHotKey: HotKeyDefinition?

    init(error: Error? = nil, failingHotKeys: Set<HotKeyDefinition> = []) {
        self.error = error
        self.failingHotKeys = failingHotKeys
    }

    func register(hotKey: HotKeyDefinition) throws {
        if let error {
            throw error
        }

        if failingHotKeys.contains(hotKey) {
            throw TestError.hotKeyRegistrationFailed
        }

        registeredHotKeys.append(hotKey)
        currentHotKey = hotKey
    }

    func unregister() {
        currentHotKey = nil
    }
}

private actor FakeWhisperBridge: WhisperTranscribing {
    private var responses: [Result<WhisperTranscriptionResult, Error>]
    private let responseDelayNanoseconds: UInt64

    init(
        responses: [Result<WhisperTranscriptionResult, Error>] = [],
        responseDelayNanoseconds: UInt64 = 0
    ) {
        self.responses = responses
        self.responseDelayNanoseconds = responseDelayNanoseconds
    }

    func warmUp() async throws {}

    func transcribe(_ request: WhisperTranscriptionRequest) async throws -> WhisperTranscriptionResult {
        if responseDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: responseDelayNanoseconds)
        }

        if responses.isEmpty {
            return WhisperTranscriptionResult(
                text: "",
                segments: [],
                duration: 1,
                encodeMilliseconds: 1,
                decodeMilliseconds: 1
            )
        }

        let response = responses.removeFirst()
        return try response.get()
    }
}

@MainActor
private final class TerminationSpy {
    private(set) var callCount = 0

    func terminate() {
        callCount += 1
    }
}

private struct FakeWhisperBridgeFactory: WhisperBridgeFactory {
    let bridge: FakeWhisperBridge

    func makeBridge(modelPath: String) throws -> any WhisperTranscribing {
        bridge
    }
}

@MainActor
private final class FakeClipboardInjector: ClipboardInjecting {
    private(set) var injectedTexts: [(text: String, autoPaste: Bool)] = []

    func inject(_ text: String, autoPaste: Bool) {
        injectedTexts.append((text, autoPaste))
    }
}

@MainActor
private final class FakeHUDPresenter: HUDPresenting {
    private(set) var feedbackEvents: [HUDFeedback] = []
    private(set) var sessionStates: [SessionHUDState] = []
    private(set) var hideSessionHUDCallCount = 0

    func show(feedback: HUDFeedback) {
        feedbackEvents.append(feedback)
    }

    func showSessionHUD(state: SessionHUDState) {
        sessionStates.append(state)
    }

    func hideSessionHUD() {
        hideSessionHUDCallCount += 1
    }
}

private final class InMemoryHistoryStore: TranscriptHistoryStore {
    var records: [TranscriptRecord] = []

    func load() -> [TranscriptRecord] {
        records
    }

    func save(_ records: [TranscriptRecord]) {
        self.records = records
    }

    func clear() {
        records = []
    }
}
