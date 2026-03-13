import Foundation
import OSLog
#if canImport(ServiceManagement)
import ServiceManagement
#endif

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let selectedModel = "selected_model_identifier"
        static let language = "language_selection"
        static let chunkDuration = "chunk_duration_seconds"
        static let silenceThreshold = "silence_threshold"
        static let injectAtCursor = "inject_at_cursor"
        static let launchAtLogin = "launch_at_login"
    }

    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "settings")
    private let defaults: UserDefaults

    @Published var selectedModelIdentifier: String {
        didSet { defaults.set(selectedModelIdentifier, forKey: Keys.selectedModel) }
    }

    @Published var languageSelection: LanguageSelection {
        didSet { defaults.set(languageSelection.rawValue, forKey: Keys.language) }
    }

    @Published var chunkDurationSeconds: Double {
        didSet { defaults.set(chunkDurationSeconds, forKey: Keys.chunkDuration) }
    }

    @Published var silenceThreshold: Double {
        didSet { defaults.set(silenceThreshold, forKey: Keys.silenceThreshold) }
    }

    @Published var injectAtCursor: Bool {
        didSet { defaults.set(injectAtCursor, forKey: Keys.injectAtCursor) }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: Keys.launchAtLogin)
            configureLaunchAtLogin(enabled: launchAtLogin)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.selectedModelIdentifier = defaults.string(forKey: Keys.selectedModel) ?? ModelPreset.mediumQ5.rawValue
        self.languageSelection = LanguageSelection(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .auto
        self.chunkDurationSeconds = defaults.object(forKey: Keys.chunkDuration) as? Double ?? 10
        self.silenceThreshold = defaults.object(forKey: Keys.silenceThreshold) as? Double ?? 0.012
        self.injectAtCursor = defaults.object(forKey: Keys.injectAtCursor) as? Bool ?? true
        self.launchAtLogin = defaults.object(forKey: Keys.launchAtLogin) as? Bool ?? false
    }

    var selectedModelPreset: ModelPreset? {
        ModelPreset(rawValue: selectedModelIdentifier)
    }

    var selectedModelFileURL: URL {
        AppPaths.modelsDirectory.appendingPathComponent("ggml-\(selectedModelIdentifier).bin", isDirectory: false)
    }

    private func configureLaunchAtLogin(enabled: Bool) {
#if canImport(ServiceManagement)
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            logger.error("Failed to update launch at login: \(error.localizedDescription, privacy: .public)")
        }
#else
        logger.notice("ServiceManagement unavailable in this environment; launch-at-login toggle is a no-op")
#endif
    }
}
