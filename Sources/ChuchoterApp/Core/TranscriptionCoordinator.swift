import AppKit
import Foundation
import OSLog

@MainActor
final class TranscriptionCoordinator: ObservableObject {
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

    @Published private(set) var transcript = ""
    @Published private(set) var history: [TranscriptRecord] = []
    @Published private(set) var recordingState: RecordingState = .idle
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var downloadProgress: ModelDownloadProgress?
    @Published private(set) var isModelReady = false
    @Published var showingModelSetup = false

    private var wakeObserver: NSObjectProtocol?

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
        refreshModelAvailability()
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

    func onAppear() {
        permissionManager.refresh()
        refreshModelAvailability()
    }

    func toggleRecording() {
        if isRecording {
            stopRecording(shouldInjectResult: false)
        } else {
            Task {
                await startRecording()
            }
        }
    }

    func startRecording() async {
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
        clipboardInjector.inject(transcript, autoPaste: false)
        hudOverlayController.show(message: "Transcript copied")
    }

    func clearTranscript() {
        transcript = ""
        sessionTranscript = ""
    }

    func refreshModelAvailability() {
        isModelReady = FileManager.default.fileExists(atPath: settings.selectedModelFileURL.path)
        showingModelSetup = !isModelReady
    }

    func requestAccessibilityPrompt() {
        permissionManager.requestAccessibilityAccess()
    }

    func downloadModel(_ preset: ModelPreset) {
        lastErrorMessage = nil
        downloadProgress = nil

        Task {
            do {
                let downloadedURL = try await modelDownloadClient.download(preset: preset) { [weak self] progress in
                    await MainActor.run {
                        self?.downloadProgress = progress
                    }
                }

                await MainActor.run {
                    self.settings.selectedModelIdentifier = preset.rawValue
                    self.downloadProgress = nil
                    self.showingModelSetup = false
                    self.isModelReady = true
                    self.hasWarmedUpBridge = false
                    self.bridge = nil
                    self.lastErrorMessage = nil
                    self.logger.info("Downloaded model to \(downloadedURL.path, privacy: .public)")
                }
            } catch {
                await MainActor.run {
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }
    }

    func openModelsDirectory() {
        NSWorkspace.shared.open(AppPaths.modelsDirectory)
    }

    func reloadModel() {
        bridge = nil
        hasWarmedUpBridge = false
        refreshModelAvailability()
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
            guard let self else { return }
            if !self.isRecording {
                Task {
                    await self.startRecording()
                }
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
        refreshModelAvailability()
        guard isModelReady else {
            showingModelSetup = true
            throw WhisperBridgeError.modelNotFound(settings.selectedModelFileURL.path)
        }

        if let bridge {
            return bridge
        }

        let bridge = try WhisperBridge(modelPath: settings.selectedModelFileURL.path)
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

        clipboardInjector.inject(trimmed, autoPaste: settings.injectAtCursor)
        hudOverlayController.show(message: settings.injectAtCursor && permissionManager.accessibilityAuthorized ? "Transcript inserted" : "Transcript copied")
    }

}
