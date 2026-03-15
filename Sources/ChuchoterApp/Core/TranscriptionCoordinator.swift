import AppKit
import AVFoundation
import Foundation
import OSLog

@MainActor
final class TranscriptionCoordinator: ObservableObject {
    static let shared = TranscriptionCoordinator()

    enum RecordingState: Equatable {
        case idle
        case recording
        case transcribing
    }

    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "coordinator")
    private let settings: AppSettings
    private let permissionManager: any PermissionManaging
    private let modelDownloadClient: ModelDownloadClient
    private let historyStore: any TranscriptHistoryStore
    private let bridgeFactory: any WhisperBridgeFactory
    private let clipboardInjector: any ClipboardInjecting
    private let hudOverlayController: any HUDPresenting
    private let hotKeyController: any HotKeyControlling
    private let quitHandler: @MainActor () -> Void

    private var bridge: (any WhisperTranscribing)?
    private var capture: any AudioCapturing
    private var queuedChunks: [[Float]] = []
    private var isProcessingQueue = false
    private var sessionTranscript = ""
    private var didPersistSessionHistory = false
    private var sessionStartedAt: Date?
    private var sessionHUDTickerTask: Task<Void, Never>?
    private var hasWarmedUpBridge = false
    private var hasPreparedForLaunch = false
    private var wakeObserver: NSObjectProtocol?

    @Published private(set) var transcript = ""
    @Published private(set) var history: [TranscriptRecord] = []
    @Published private(set) var recordingState: RecordingState = .idle
    @Published private(set) var bannerState: TranscriptionBannerState?
    @Published private(set) var downloadProgress: ModelDownloadProgress?
    @Published private(set) var modelStates: [ManagedModelState] = []
    @Published private(set) var isModelReady = false
    @Published private(set) var needsModelSetup = false
    @Published private(set) var sessionHUDState: SessionHUDState?
    @Published var showingQuitConfirmation = false
    @Published var showingModelSetup = false

    init(
        settings: AppSettings = AppSettings(),
        permissionManager: any PermissionManaging = PermissionManager(),
        modelDownloadClient: ModelDownloadClient = ModelDownloadClient(),
        historyStore: any TranscriptHistoryStore = UserDefaultsTranscriptHistoryStore(),
        bridgeFactory: any WhisperBridgeFactory = DefaultWhisperBridgeFactory(),
        clipboardInjector: any ClipboardInjecting = ClipboardInjector(),
        hudOverlayController: any HUDPresenting = HUDOverlayController(),
        hotKeyController: any HotKeyControlling = GlobalHotKeyController(),
        quitHandler: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
        capture: (any AudioCapturing)? = nil,
        registerHotKeyOnInit: Bool = true
    ) {
        self.settings = settings
        self.permissionManager = permissionManager
        self.modelDownloadClient = modelDownloadClient
        self.historyStore = historyStore
        self.bridgeFactory = bridgeFactory
        self.clipboardInjector = clipboardInjector
        self.hudOverlayController = hudOverlayController
        self.hotKeyController = hotKeyController
        self.quitHandler = quitHandler
        self.capture = capture ?? AudioCapture(
            configuration: .init(
                durationSeconds: settings.chunkDurationSeconds,
                silenceThreshold: settings.silenceThreshold
            )
        )

        do {
            try AppPaths.ensureDirectoriesExist()
        } catch {
            self.bannerState = Self.makeInferenceFailureBanner(message: error.localizedDescription)
        }

        restoreHistory()
        wireAudioCapture()
        if registerHotKeyOnInit {
            do {
                try configureHotKey()
            } catch {
                logger.error("Failed to register global hotkey: \(error.localizedDescription, privacy: .public)")
                bannerState = Self.makeHotKeyFailureBanner(message: error.localizedDescription)
            }
        }
        refreshModelState()
        observeWakeNotifications()
    }

    var appSettings: AppSettings { settings }

    var isRecording: Bool {
        recordingState == .recording
    }

    var isInferencing: Bool {
        recordingState == .transcribing || isProcessingQueue
    }

    var selectedModelState: ManagedModelState? {
        modelStates.first(where: \.isSelected)
    }

    var hasInstalledModels: Bool {
        modelStates.contains(where: \.isInstalled)
    }

    var microphoneAuthorized: Bool {
        permissionManager.microphoneAuthorized
    }

    var microphonePermissionStatus: AVAuthorizationStatus {
        permissionManager.microphoneStatus
    }

    var microphonePermissionRequiresSettings: Bool {
        permissionManager.microphoneStatus == .denied
    }

    var accessibilityAuthorized: Bool {
        permissionManager.accessibilityAuthorized
    }

    var microphonePermissionStatusDescription: String {
        switch permissionManager.microphoneStatus {
        case .authorized:
            return "Granted"
        case .denied:
            return "Denied in System Settings"
        case .restricted:
            return "Restricted by macOS"
        case .notDetermined:
            return "Not requested"
        @unknown default:
            return "Unknown"
        }
    }

    var accessibilityPermissionStatusDescription: String {
        permissionManager.accessibilityAuthorized ? "Granted" : "Not granted"
    }

    var recordHotKeyDisplayString: String {
        settings.recordHotKey.displayString
    }

    var recentHistory: [TranscriptRecord] {
        Array(history.prefix(10))
    }

    var activeBannerState: TranscriptionBannerState? {
        if permissionManager.microphoneStatus == .denied {
            return TranscriptionBannerState(
                kind: .microphoneDenied,
                tone: .warning,
                title: "Microphone permission is denied",
                message: "Open System Settings and re-enable microphone access for Chuchoter before recording.",
                action: .init(title: "Open System Settings", kind: .openMicrophoneSettings)
            )
        }

        return bannerState
    }

    var canStartRecording: Bool {
        recordingState == .idle &&
            !isProcessingQueue &&
            queuedChunks.isEmpty &&
            downloadProgress == nil &&
            isModelReady
    }

    func onAppear() {
        permissionManager.refresh()
        refreshModelState()
        objectWillChange.send()
    }

    func prepareForLaunch() async {
        guard !hasPreparedForLaunch else {
            return
        }

        hasPreparedForLaunch = true

        do {
            try AppPaths.ensureDirectoriesExist()
        } catch {
            bannerState = Self.makeInferenceFailureBanner(message: error.localizedDescription)
        }

        permissionManager.refresh()
        resolveSelectedModel()
        refreshModelState()

        guard isModelReady else {
            if needsModelSetup {
                showingModelSetup = true
            }
            return
        }

        do {
            _ = try await ensureBridgeLoaded()
        } catch {
            logger.error("Failed to warm the whisper bridge during launch: \(error.localizedDescription, privacy: .public)")
            presentBanner(for: error)
        }
    }

    func toggleRecording() {
        if isRecording {
            stopRecording(shouldInjectResult: settings.injectAtCursor)
            return
        }

        guard canStartRecording else {
            presentRecordingUnavailableState()
            return
        }

        Task {
            await startRecording()
        }
    }

    func startRecording() async {
        guard canStartRecording else {
            presentRecordingUnavailableState()
            return
        }

        bannerState = nil
        sessionTranscript = ""
        didPersistSessionHistory = false
        capture.updateConfiguration(.init(durationSeconds: settings.chunkDurationSeconds, silenceThreshold: settings.silenceThreshold))

        guard await ensureMicrophoneAccess() else {
            presentMicrophoneAccessBannerIfNeeded()
            return
        }

        do {
            _ = try await ensureBridgeLoaded()
            try capture.start()
            recordingState = .recording
            startSessionHUD()
        } catch {
            stopSessionHUD(resetSessionStart: true)
            presentBanner(for: error)
        }
    }

    func stopRecording(shouldInjectResult: Bool) {
        capture.stop()

        if let tailChunk = capture.flushRemainingSamples() {
            enqueueChunk(tailChunk)
        }

        if queuedChunks.isEmpty, !isProcessingQueue {
            completeSession(shouldInject: shouldInjectResult)
        } else {
            recordingState = .transcribing
            refreshSessionHUD()
            Task {
                await waitForQueueAndFinalize(shouldInject: shouldInjectResult)
            }
        }
    }

    func copyTranscript() {
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            hudOverlayController.show(feedback: .nothingToCopy)
            return
        }

        clipboardInjector.inject(transcript, autoPaste: false)
        hudOverlayController.show(feedback: .copiedToClipboard)
    }

    func clearTranscript() {
        transcript = ""
        sessionTranscript = ""
    }

    func clearHistory() {
        history = []
        historyStore.clear()
    }

    func copyHistoryRecord(_ record: TranscriptRecord) {
        clipboardInjector.inject(record.text, autoPaste: false)
        hudOverlayController.show(feedback: .copiedToClipboard)
    }

    func refreshModelState() {
        let activeDownloadIdentifier = downloadProgress?.modelIdentifier

        modelStates = ModelPreset.preferredOrder.map { preset in
            let fileURL = preset.fileURL
            let isInstalled = FileManager.default.fileExists(atPath: fileURL.path)
            let isSelected = settings.selectedModelURL?.standardizedFileURL == fileURL.standardizedFileURL
            let isDownloading = activeDownloadIdentifier == preset.rawValue

            return ManagedModelState(
                preset: preset,
                fileURL: fileURL,
                isInstalled: isInstalled,
                isSelected: isSelected,
                isDownloading: isDownloading
            )
        }

        isModelReady = selectedModelState?.isInstalled == true
        needsModelSetup = !modelStates.contains(where: \.isInstalled)

        if needsModelSetup {
            showingModelSetup = true
        }
    }

    func requestAccessibilityPrompt() {
        permissionManager.requestAccessibilityAccess()
        objectWillChange.send()
    }

    func requestMicrophoneAccess() async {
        _ = await permissionManager.requestMicrophoneAccess()
        objectWillChange.send()
    }

    func openMicrophoneSettings() {
        permissionManager.openMicrophoneSettings()
    }

    func openAccessibilitySettings() {
        permissionManager.openAccessibilitySettings()
    }

    func refreshPermissions() {
        permissionManager.refresh()
        objectWillChange.send()
    }

    func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            try settings.setLaunchAtLoginEnabled(enabled)
            bannerState = nil
        } catch {
            bannerState = TranscriptionBannerState(
                kind: .launchAtLoginFailure,
                tone: .error,
                title: "Launch at login could not be updated",
                message: error.localizedDescription,
                action: .init(title: "Retry", kind: .retryLaunchAtLogin(enabled))
            )
        }
    }

    func updateRecordHotKey(_ hotKey: HotKeyDefinition) {
        if let validationError = hotKey.validationError {
            bannerState = Self.makeHotKeyFailureBanner(message: validationError)
            return
        }

        let previousHotKey = settings.recordHotKey

        do {
            try registerHotKey(hotKey)
            settings.setRecordHotKey(hotKey)
            bannerState = nil
        } catch {
            logger.error("Failed to update global hotkey: \(error.localizedDescription, privacy: .public)")
            settings.setRecordHotKey(previousHotKey)
            bannerState = Self.makeHotKeyFailureBanner(message: error.localizedDescription)
        }
    }

    func requestQuit() {
        if isRecording || isInferencing {
            showingQuitConfirmation = true
            return
        }

        quitHandler()
    }

    func confirmQuit() {
        showingQuitConfirmation = false
        quitHandler()
    }

    func cancelQuit() {
        showingQuitConfirmation = false
    }

    func performBannerAction(_ action: TranscriptionBannerAction) {
        switch action {
        case .requestMicrophoneAccess:
            Task {
                await requestMicrophoneAccess()
            }
        case .openMicrophoneSettings:
            openMicrophoneSettings()
        case .openModelSetup:
            showingModelSetup = true
        case let .retryLaunchAtLogin(enabled):
            updateLaunchAtLogin(enabled)
        }
    }

    func activateModel(_ preset: ModelPreset) {
        refreshModelState()

        guard let state = modelStates.first(where: { $0.preset == preset }) else {
            return
        }

        guard state.isInstalled else {
            bannerState = TranscriptionBannerState(
                kind: .modelMissing,
                tone: .warning,
                title: "Model is not installed",
                message: "\(preset.title) is not installed yet.",
                action: .init(title: "Choose Model", kind: .openModelSetup)
            )
            showingModelSetup = true
            return
        }

        bannerState = nil
        settings.setSelectedModelURL(state.fileURL)
        resetLoadedModel()
        refreshModelState()
        logger.info("Activated model at \(state.fileURL.path, privacy: .public)")
    }

    func downloadAndActivateModel(_ preset: ModelPreset) {
        bannerState = nil

        if let state = modelStates.first(where: { $0.preset == preset }), state.isInstalled {
            activateModel(preset)
            return
        }

        Task {
            do {
                let downloadedURL = try await modelDownloadClient.download(preset: preset) { [weak self] progress in
                    await MainActor.run {
                        self?.downloadProgress = progress
                        self?.refreshModelState()
                    }
                }

                await MainActor.run {
                    self.settings.setSelectedModelURL(downloadedURL)
                    self.downloadProgress = nil
                    self.resetLoadedModel()
                    self.refreshModelState()
                    self.showingModelSetup = false
                    self.bannerState = nil
                    self.logger.info("Downloaded model to \(downloadedURL.path, privacy: .public)")
                }
            } catch {
                await MainActor.run {
                    self.downloadProgress = nil
                    self.refreshModelState()
                    self.showingModelSetup = true
                    self.presentBanner(for: error)
                }
            }
        }
    }

    func openModelsDirectory() {
        NSWorkspace.shared.open(AppPaths.modelsDirectory)
    }

    func reloadModel() {
        resetLoadedModel()
        resolveSelectedModel()
        refreshModelState()
    }

    private func resetLoadedModel() {
        bridge = nil
        hasWarmedUpBridge = false
    }

    private func resolveSelectedModel() {
        let fileManager = FileManager.default
        let installedModelURLsByPreset = Dictionary(uniqueKeysWithValues: ModelPreset.preferredOrder.compactMap { preset in
            let fileURL = preset.fileURL
            return fileManager.fileExists(atPath: fileURL.path) ? (preset, fileURL) : nil
        })

        let resolvedModelURL = ModelSelectionResolver.resolveSelectedModelURL(
            currentSelectedURL: settings.selectedModelURL,
            legacyPreset: settings.legacySelectedModelPreset,
            installedModelURLsByPreset: installedModelURLsByPreset
        )

        settings.setSelectedModelURL(resolvedModelURL)

        if resolvedModelURL != nil {
            settings.markLegacyModelSelectionMigrated()
        }
    }

    private func wireAudioCapture() {
        capture.onChunkReady = { [weak self] chunk in
            Task { @MainActor in
                self?.enqueueChunk(chunk)
            }
        }

        capture.onFailure = { [weak self] error in
            Task { @MainActor in
                self?.handleCaptureFailure(error)
            }
        }
    }

    private func configureHotKey() throws {
        hotKeyController.onPress = { [weak self] in
            guard let self, self.canStartRecording else {
                return
            }

            Task {
                await self.startRecording()
            }
        }

        hotKeyController.onRelease = { [weak self] in
            guard let self, self.isRecording else { return }
            self.stopRecording(shouldInjectResult: self.settings.injectAtCursor)
        }

        try registerHotKey(settings.recordHotKey)
    }

    private func observeWakeNotifications() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRecording else {
                    return
                }

                self.capture.requestRestart(reason: .wake)
            }
        }
    }

    private func enqueueChunk(_ chunk: [Float]) {
        guard !chunk.isEmpty else {
            return
        }

        queuedChunks.append(chunk)
        if !isProcessingQueue {
            isProcessingQueue = true
            if recordingState != .recording {
                recordingState = .transcribing
                refreshSessionHUD()
            }

            Task {
                await processQueuedChunks()
            }
        }
    }

    private func processQueuedChunks() async {
        defer {
            isProcessingQueue = false
            refreshSessionHUD()
        }

        while !queuedChunks.isEmpty {
            let chunk = queuedChunks.removeFirst()

            do {
                let bridge = try await ensureBridgeLoaded()
                let result = try await bridge.transcribe(
                    WhisperTranscriptionRequest(
                        samples: chunk,
                        languageCode: settings.languageSelection.whisperLanguageCode,
                        singleSegment: false
                    )
                )

                logger.notice(
                    "Transcription finished for chunk with \(chunk.count) samples. Text length: \(result.text.count). Text: \(result.text, privacy: .public)"
                )

                guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    logger.notice("Transcription result was empty after trimming whitespace")
                    continue
                }

                appendTranscript(result.text)
            } catch {
                logger.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
                presentBanner(for: error)
            }
        }
    }

    private func appendTranscript(_ text: String) {
        if transcript.isEmpty {
            transcript = text
        } else {
            transcript += "\n" + text
        }

        if sessionTranscript.isEmpty {
            sessionTranscript = text
        } else {
            sessionTranscript += " " + text
        }
    }

    private func restoreHistory() {
        history = historyStore.load()
    }

    private func persistHistory() {
        historyStore.save(history)
    }

    private func ensureBridgeLoaded() async throws -> any WhisperTranscribing {
        resolveSelectedModel()
        refreshModelState()

        guard downloadProgress == nil else {
            throw WhisperBridgeError.modelDownloadInProgress
        }

        guard let selectedModelURL = settings.selectedModelURL else {
            showingModelSetup = true
            throw WhisperBridgeError.noModelSelected
        }

        guard isModelReady else {
            showingModelSetup = true
            throw WhisperBridgeError.modelNotFound(selectedModelURL.path)
        }

        if let bridge {
            return bridge
        }

        let bridge = try bridgeFactory.makeBridge(modelPath: selectedModelURL.path)
        self.bridge = bridge

        if !hasWarmedUpBridge {
            try await bridge.warmUp()
            hasWarmedUpBridge = true
        }

        return bridge
    }

    private func ensureMicrophoneAccess() async -> Bool {
        if permissionManager.microphoneAuthorized {
            return true
        }

        let granted = await permissionManager.requestMicrophoneAccess()
        objectWillChange.send()
        return granted
    }

    private func waitForQueueAndFinalize(shouldInject: Bool) async {
        while isProcessingQueue || !queuedChunks.isEmpty {
            try? await Task.sleep(for: .milliseconds(150))
        }

        completeSession(shouldInject: shouldInject)
    }

    private func completeSession(shouldInject: Bool) {
        finalizeSessionInjectionIfNeeded(shouldInject: shouldInject)
        recordingState = .idle
    }

    private func finalizeSessionInjectionIfNeeded(shouldInject: Bool) {
        let trimmed = sessionTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            logger.notice("Finalizing session without transcript content")
            stopSessionHUD(resetSessionStart: true)
            hudOverlayController.show(feedback: .noSpeechDetected)
            return
        }

        persistSessionHistoryIfNeeded(text: trimmed)
        logger.notice(
            "Finalizing session transcript. shouldInject=\(shouldInject, privacy: .public) length=\(trimmed.count) text=\(trimmed, privacy: .public)"
        )

        guard shouldInject else {
            stopSessionHUD(resetSessionStart: true)
            return
        }

        permissionManager.refresh()
        clipboardInjector.inject(trimmed, autoPaste: settings.injectAtCursor)
        logger.notice(
            "Clipboard injection attempted. autoPaste=\(self.settings.injectAtCursor, privacy: .public) accessibilityAuthorized=\(self.permissionManager.accessibilityAuthorized, privacy: .public)"
        )
        stopSessionHUD(resetSessionStart: true)
        hudOverlayController.show(
            feedback: settings.injectAtCursor && permissionManager.accessibilityAuthorized
                ? .insertedAtCursor
                : .copiedToClipboard
        )
    }

    private func recordingUnavailableMessage() -> String {
        if downloadProgress != nil {
            return "Wait for the current model download to finish before recording."
        }

        if !isModelReady {
            return "Download or select a Whisper model before recording."
        }

        return "Wait for the current transcription to finish before starting another recording."
    }

    private func presentRecordingUnavailableState() {
        if !isModelReady {
            showingModelSetup = true
            bannerState = TranscriptionBannerState(
                kind: .modelMissing,
                tone: .warning,
                title: "A Whisper model is required",
                message: "Download or select a Whisper model before recording.",
                action: .init(title: "Choose Model", kind: .openModelSetup)
            )
            return
        }

        bannerState = Self.makeInferenceFailureBanner(message: recordingUnavailableMessage())
    }

    private func presentBanner(for error: Error) {
        if case WhisperBridgeError.modelNotFound = error {
            showingModelSetup = true
        } else if case WhisperBridgeError.noModelSelected = error {
            showingModelSetup = true
        }

        bannerState = bannerState(for: error)
    }

    private func bannerState(for error: Error) -> TranscriptionBannerState {
        if let whisperError = error as? WhisperBridgeError {
            switch whisperError {
            case .noModelSelected:
                return TranscriptionBannerState(
                    kind: .modelMissing,
                    tone: .warning,
                    title: "No Whisper model is selected",
                    message: whisperError.localizedDescription,
                    action: .init(title: "Choose Model", kind: .openModelSetup)
                )
            case .modelNotFound:
                return TranscriptionBannerState(
                    kind: .modelMissing,
                    tone: .warning,
                    title: "Selected model is unavailable",
                    message: whisperError.localizedDescription,
                    action: .init(title: "Choose Model", kind: .openModelSetup)
                )
            default:
                return Self.makeInferenceFailureBanner(message: whisperError.localizedDescription)
            }
        }

        return Self.makeInferenceFailureBanner(message: error.localizedDescription)
    }

    private func presentMicrophoneAccessBannerIfNeeded() {
        if permissionManager.microphoneStatus == .denied {
            objectWillChange.send()
            return
        }

        bannerState = TranscriptionBannerState(
            kind: .inferenceFailure,
            tone: .warning,
            title: "Microphone access is required",
            message: "Grant microphone access before recording can start.",
            action: .init(title: "Grant Access", kind: .requestMicrophoneAccess)
        )
    }

    private func handleCaptureFailure(_ error: Error) {
        queuedChunks.removeAll()
        isProcessingQueue = false
        persistSessionHistoryIfNeeded(text: sessionTranscript.trimmingCharacters(in: .whitespacesAndNewlines))
        sessionTranscript = ""
        recordingState = .idle
        stopSessionHUD(resetSessionStart: true)
        presentBanner(for: error)
    }

    private func persistSessionHistoryIfNeeded(text: String) {
        guard !text.isEmpty, !didPersistSessionHistory else {
            return
        }

        history.insert(TranscriptRecord(id: UUID(), createdAt: Date(), text: text), at: 0)
        history = Array(history.prefix(50))
        persistHistory()
        didPersistSessionHistory = true
    }

    private func startSessionHUD() {
        sessionStartedAt = Date()
        refreshSessionHUD()

        sessionHUDTickerTask?.cancel()
        sessionHUDTickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await MainActor.run {
                    self?.refreshSessionHUD()
                }
            }
        }
    }

    private func refreshSessionHUD() {
        guard let sessionStartedAt else {
            stopSessionHUD(resetSessionStart: false)
            return
        }

        let phase: SessionHUDState.Phase?
        if recordingState == .recording {
            phase = .recording
        } else if recordingState == .transcribing || isProcessingQueue || !queuedChunks.isEmpty {
            phase = .transcribing
        } else {
            phase = nil
        }

        guard let phase else {
            stopSessionHUD(resetSessionStart: false)
            return
        }

        let state = SessionHUDState(
            phase: phase,
            elapsedSeconds: Date().timeIntervalSince(sessionStartedAt)
        )
        sessionHUDState = state
        hudOverlayController.showSessionHUD(state: state)
    }

    private func stopSessionHUD(resetSessionStart: Bool) {
        sessionHUDTickerTask?.cancel()
        sessionHUDTickerTask = nil
        sessionHUDState = nil
        hudOverlayController.hideSessionHUD()

        if resetSessionStart {
            sessionStartedAt = nil
        }
    }

    private static func makeInferenceFailureBanner(message: String) -> TranscriptionBannerState {
        TranscriptionBannerState(
            kind: .inferenceFailure,
            tone: .error,
            title: "Transcription failed",
            message: message,
            action: nil
        )
    }

    private static func makeHotKeyFailureBanner(message: String) -> TranscriptionBannerState {
        TranscriptionBannerState(
            kind: .hotKeyRegistrationFailure,
            tone: .warning,
            title: "Global hotkey is unavailable",
            message: message,
            action: nil
        )
    }

    private func registerHotKey(_ hotKey: HotKeyDefinition) throws {
        try hotKeyController.register(hotKey: hotKey)
    }
}
