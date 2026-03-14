import AppKit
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
    private let permissionManager: PermissionManager
    private let modelDownloadClient: ModelDownloadClient
    private let clipboardInjector = ClipboardInjector()
    private let hudOverlayController = HUDOverlayController()
    private let hotKeyController = GlobalHotKeyController()

    private var bridge: WhisperBridge?
    private var capture: AudioCapture
    private var queuedChunks: [[Float]] = []
    private var isProcessingQueue = false
    private var sessionTranscript = ""
    private var hasWarmedUpBridge = false
    private var hasPreparedForLaunch = false
    private var wakeObserver: NSObjectProtocol?

    @Published private(set) var transcript = ""
    @Published private(set) var history: [TranscriptRecord] = []
    @Published private(set) var recordingState: RecordingState = .idle
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var downloadProgress: ModelDownloadProgress?
    @Published private(set) var modelStates: [ManagedModelState] = []
    @Published private(set) var isModelReady = false
    @Published private(set) var needsModelSetup = false
    @Published var showingModelSetup = false

    init(
        settings: AppSettings = AppSettings(),
        permissionManager: PermissionManager = PermissionManager(),
        modelDownloadClient: ModelDownloadClient = ModelDownloadClient()
    ) {
        self.settings = settings
        self.permissionManager = permissionManager
        self.modelDownloadClient = modelDownloadClient
        self.capture = AudioCapture(
            configuration: .init(
                durationSeconds: settings.chunkDurationSeconds,
                silenceThreshold: settings.silenceThreshold
            )
        )

        do {
            try AppPaths.ensureDirectoriesExist()
        } catch {
            self.lastErrorMessage = error.localizedDescription
        }

        restoreHistory()
        wireAudioCapture()
        configureHotKey()
        refreshModelState()
        observeWakeNotifications()
    }

    var appSettings: AppSettings { settings }
    var permissions: PermissionManager { permissionManager }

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
    }

    func prepareForLaunch() async {
        guard !hasPreparedForLaunch else {
            return
        }

        hasPreparedForLaunch = true

        do {
            try AppPaths.ensureDirectoriesExist()
        } catch {
            lastErrorMessage = error.localizedDescription
        }

        permissionManager.refresh()
        resolveSelectedModel()
        refreshModelState()

        if permissionManager.microphoneStatus == .notDetermined {
            _ = await permissionManager.requestMicrophoneAccess()
        }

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
            lastErrorMessage = error.localizedDescription
        }
    }

    func toggleRecording() {
        if isRecording {
            stopRecording(shouldInjectResult: false)
            return
        }

        guard canStartRecording else {
            lastErrorMessage = recordingUnavailableMessage()
            if !isModelReady {
                showingModelSetup = true
            }
            return
        }

        Task {
            await startRecording()
        }
    }

    func startRecording() async {
        guard canStartRecording else {
            lastErrorMessage = recordingUnavailableMessage()
            if !isModelReady {
                showingModelSetup = true
            }
            return
        }

        lastErrorMessage = nil
        sessionTranscript = ""
        capture.updateConfiguration(.init(durationSeconds: settings.chunkDurationSeconds, silenceThreshold: settings.silenceThreshold))

        guard await ensureMicrophoneAccess() else {
            lastErrorMessage = "Microphone access is required before recording can start."
            return
        }

        do {
            _ = try await ensureBridgeLoaded()
            try capture.start()
            recordingState = .recording
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func stopRecording(shouldInjectResult: Bool) {
        capture.stop()

        if let tailChunk = capture.flushRemainingSamples() {
            enqueueChunk(tailChunk)
        }

        if queuedChunks.isEmpty, !isProcessingQueue {
            recordingState = .idle
            finalizeSessionInjectionIfNeeded(shouldInject: shouldInjectResult)
        } else {
            recordingState = .transcribing
            if shouldInjectResult {
                Task {
                    await waitForQueueAndInject()
                }
            }
        }
    }

    func copyTranscript() {
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            hudOverlayController.show(message: "Nothing to copy")
            return
        }

        clipboardInjector.inject(transcript, autoPaste: false)
        hudOverlayController.show(message: "Transcript copied")
    }

    func clearTranscript() {
        transcript = ""
        sessionTranscript = ""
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
    }

    func activateModel(_ preset: ModelPreset) {
        refreshModelState()

        guard let state = modelStates.first(where: { $0.preset == preset }) else {
            return
        }

        guard state.isInstalled else {
            lastErrorMessage = "\(preset.title) is not installed yet."
            showingModelSetup = true
            return
        }

        lastErrorMessage = nil
        settings.setSelectedModelURL(state.fileURL)
        resetLoadedModel()
        refreshModelState()
        logger.info("Activated model at \(state.fileURL.path, privacy: .public)")
    }

    func downloadAndActivateModel(_ preset: ModelPreset) {
        lastErrorMessage = nil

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
                    self.lastErrorMessage = nil
                    self.logger.info("Downloaded model to \(downloadedURL.path, privacy: .public)")
                }
            } catch {
                await MainActor.run {
                    self.downloadProgress = nil
                    self.refreshModelState()
                    self.showingModelSetup = true
                    self.lastErrorMessage = error.localizedDescription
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
    }

    private func configureHotKey() {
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

        hotKeyController.registerDefaultHotKey()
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

                self.capture.stop()
                do {
                    try self.capture.start()
                } catch {
                    self.lastErrorMessage = error.localizedDescription
                }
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
            }

            Task {
                await processQueuedChunks()
            }
        }
    }

    private func processQueuedChunks() async {
        defer {
            isProcessingQueue = false
            if !isRecording {
                recordingState = .idle
            }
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

                guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }

                appendTranscript(result.text)
            } catch {
                logger.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
                lastErrorMessage = error.localizedDescription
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

        history.insert(TranscriptRecord(id: UUID(), createdAt: Date(), text: text), at: 0)
        history = Array(history.prefix(50))
        persistHistory()
    }

    private func restoreHistory() {
        guard let data = UserDefaults.standard.data(forKey: AppPaths.historyDefaultsKey) else {
            return
        }

        history = (try? JSONDecoder().decode([TranscriptRecord].self, from: data)) ?? []
    }

    private func persistHistory() {
        let data = try? JSONEncoder().encode(history)
        UserDefaults.standard.set(data, forKey: AppPaths.historyDefaultsKey)
    }

    private func ensureBridgeLoaded() async throws -> WhisperBridge {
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

        let bridge = try WhisperBridge(modelPath: selectedModelURL.path)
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

        return await permissionManager.requestMicrophoneAccess()
    }

    private func waitForQueueAndInject() async {
        while isProcessingQueue || !queuedChunks.isEmpty {
            try? await Task.sleep(for: .milliseconds(150))
        }

        finalizeSessionInjectionIfNeeded(shouldInject: true)
    }

    private func finalizeSessionInjectionIfNeeded(shouldInject: Bool) {
        let trimmed = sessionTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard shouldInject, !trimmed.isEmpty else {
            return
        }

        permissionManager.refresh()
        clipboardInjector.inject(trimmed, autoPaste: settings.injectAtCursor)
        hudOverlayController.show(message: settings.injectAtCursor && permissionManager.accessibilityAuthorized ? "Transcript inserted" : "Transcript copied")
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
}
