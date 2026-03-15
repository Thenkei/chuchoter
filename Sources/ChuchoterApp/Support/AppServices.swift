import AVFoundation
import Foundation
#if canImport(ServiceManagement)
import ServiceManagement
#endif

@MainActor
protocol PermissionManaging: AnyObject {
    var microphoneStatus: AVAuthorizationStatus { get }
    var microphoneAuthorized: Bool { get }
    var accessibilityAuthorized: Bool { get }

    func refresh()
    func requestMicrophoneAccess() async -> Bool
    func requestAccessibilityAccess()
    func openMicrophoneSettings()
    func openAccessibilitySettings()
}

protocol LaunchAtLoginControlling {
    func isEnabled() -> Bool
    func setEnabled(_ enabled: Bool) throws
}

struct SMAppServiceLaunchAtLoginController: LaunchAtLoginControlling {
    func isEnabled() -> Bool {
#if canImport(ServiceManagement)
        SMAppService.mainApp.status == .enabled
#else
        false
#endif
    }

    func setEnabled(_ enabled: Bool) throws {
#if canImport(ServiceManagement)
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
#endif
    }
}

protocol TranscriptHistoryStore {
    func load() -> [TranscriptRecord]
    func save(_ records: [TranscriptRecord])
    func clear()
}

struct UserDefaultsTranscriptHistoryStore: TranscriptHistoryStore {
    private let defaults: UserDefaults
    private let key: String
    private let limit: Int

    init(defaults: UserDefaults = .standard, key: String = AppPaths.historyDefaultsKey, limit: Int = 50) {
        self.defaults = defaults
        self.key = key
        self.limit = limit
    }

    func load() -> [TranscriptRecord] {
        guard let data = defaults.data(forKey: key) else {
            return []
        }

        return (try? JSONDecoder().decode([TranscriptRecord].self, from: data)) ?? []
    }

    func save(_ records: [TranscriptRecord]) {
        let cappedRecords = Array(records.prefix(limit))
        let data = try? JSONEncoder().encode(cappedRecords)
        defaults.set(data, forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}

protocol AudioCapturing: AnyObject {
    var onChunkReady: (@Sendable ([Float]) -> Void)? { get set }
    var onFailure: (@Sendable (Error) -> Void)? { get set }

    func updateConfiguration(_ configuration: AudioCapture.ChunkConfiguration)
    func start() throws
    func stop()
    func flushRemainingSamples() -> [Float]?
    func requestRestart(reason: AudioCapture.RestartReason)
}

protocol HotKeyControlling: AnyObject {
    var onPress: (@MainActor () -> Void)? { get set }
    var onRelease: (@MainActor () -> Void)? { get set }

    func register(hotKey: HotKeyDefinition) throws
    func unregister()
}

protocol WhisperTranscribing: Sendable {
    func warmUp() async throws
    func transcribe(_ request: WhisperTranscriptionRequest) async throws -> WhisperTranscriptionResult
}

protocol WhisperBridgeFactory: Sendable {
    func makeBridge(modelPath: String) throws -> any WhisperTranscribing
}

struct DefaultWhisperBridgeFactory: WhisperBridgeFactory {
    func makeBridge(modelPath: String) throws -> any WhisperTranscribing {
        try WhisperBridge(modelPath: modelPath)
    }
}

@MainActor
protocol ClipboardInjecting {
    func inject(_ text: String, autoPaste: Bool)
}

@MainActor
protocol HUDPresenting {
    func show(feedback: HUDFeedback)
    func showSessionHUD(state: SessionHUDState)
    func hideSessionHUD()
}
