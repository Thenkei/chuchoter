import Foundation

struct TranscriptRecord: Codable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let text: String

    var previewText: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 120 {
            return trimmed
        }

        return String(trimmed.prefix(117)) + "..."
    }
}

struct SessionHUDState: Equatable, Sendable {
    enum Phase: String, Sendable {
        case recording
        case transcribing

        var title: String {
            switch self {
            case .recording:
                return "Recording"
            case .transcribing:
                return "Transcribing"
            }
        }
    }

    let phase: Phase
    let elapsedSeconds: TimeInterval

    var elapsedText: String {
        let totalSeconds = max(Int(elapsedSeconds.rounded(.down)), 0)
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }

        return String(format: "%02d:%02d", minutes, seconds)
    }
}

enum HUDFeedbackTone: Equatable, Sendable {
    case success
    case neutral
    case warning
}

enum HUDFeedback: Equatable, Sendable {
    case copiedToClipboard
    case insertedAtCursor
    case nothingToCopy
    case noSpeechDetected

    var title: String {
        switch self {
        case .copiedToClipboard:
            return "Copied to clipboard"
        case .insertedAtCursor:
            return "Inserted at cursor"
        case .nothingToCopy:
            return "No transcript to copy"
        case .noSpeechDetected:
            return "No speech detected"
        }
    }

    var tone: HUDFeedbackTone {
        switch self {
        case .copiedToClipboard, .insertedAtCursor:
            return .success
        case .nothingToCopy:
            return .neutral
        case .noSpeechDetected:
            return .warning
        }
    }

    var symbolName: String {
        switch self {
        case .copiedToClipboard:
            return "checkmark.circle.fill"
        case .insertedAtCursor:
            return "arrow.down.doc.fill"
        case .nothingToCopy:
            return "doc.text"
        case .noSpeechDetected:
            return "waveform.slash"
        }
    }

    var dismissDuration: Duration {
        switch tone {
        case .success, .neutral:
            return .milliseconds(900)
        case .warning:
            return .milliseconds(1300)
        }
    }
}

enum TranscriptionBannerAction: Equatable, Sendable {
    case requestMicrophoneAccess
    case openMicrophoneSettings
    case openModelSetup
    case retryLaunchAtLogin(Bool)
}

struct TranscriptionBannerState: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable {
        case microphoneDenied
        case modelMissing
        case launchAtLoginFailure
        case hotKeyRegistrationFailure
        case inferenceFailure
    }

    enum Tone: Sendable {
        case warning
        case error
    }

    struct Action: Equatable, Sendable {
        let title: String
        let kind: TranscriptionBannerAction
    }

    let kind: Kind
    let tone: Tone
    let title: String
    let message: String
    let action: Action?

    var id: Kind { kind }
}

struct WhisperSegmentResult: Equatable, Sendable {
    let index: Int
    let startTimestampMs: Int
    let endTimestampMs: Int
    let text: String
}

struct WhisperTranscriptionResult: Equatable, Sendable {
    let text: String
    let segments: [WhisperSegmentResult]
    let duration: TimeInterval
    let encodeMilliseconds: Double
    let decodeMilliseconds: Double
}

struct ModelDownloadProgress: Equatable, Sendable {
    let modelIdentifier: String
    let bytesWritten: Int64
    let totalBytes: Int64

    var preset: ModelPreset? {
        ModelPreset(rawValue: modelIdentifier)
    }

    var fractionCompleted: Double {
        guard totalBytes > 0 else {
            return 0
        }

        return Double(bytesWritten) / Double(totalBytes)
    }

    var downloadedMegabytes: Double {
        Double(bytesWritten) / 1_048_576
    }

    var totalMegabytes: Double {
        Double(totalBytes) / 1_048_576
    }
}

enum ManagedModelAction: Equatable, Sendable {
    case download
    case downloading
    case useModel
    case selected

    var title: String {
        switch self {
        case .download:
            return "Download"
        case .downloading:
            return "Downloading…"
        case .useModel:
            return "Use Model"
        case .selected:
            return "Selected"
        }
    }
}

struct ManagedModelState: Equatable, Identifiable, Sendable {
    let preset: ModelPreset
    let fileURL: URL
    let isInstalled: Bool
    let isSelected: Bool
    let isDownloading: Bool

    var id: String { preset.rawValue }

    var action: ManagedModelAction {
        if isDownloading {
            return .downloading
        }

        if isSelected {
            return .selected
        }

        return isInstalled ? .useModel : .download
    }
}

enum ModelSelectionResolver {
    static func resolveSelectedModelURL(
        currentSelectedURL: URL?,
        legacyPreset: ModelPreset?,
        installedModelURLsByPreset: [ModelPreset: URL]
    ) -> URL? {
        if let currentSelectedURL {
            let normalizedURL = currentSelectedURL.standardizedFileURL
            if installedModelURLsByPreset.values.contains(where: { $0.standardizedFileURL == normalizedURL }) {
                return normalizedURL
            }
        }

        if let legacyPreset, let legacyURL = installedModelURLsByPreset[legacyPreset] {
            return legacyURL.standardizedFileURL
        }

        for preset in ModelPreset.preferredOrder {
            if let installedURL = installedModelURLsByPreset[preset] {
                return installedURL.standardizedFileURL
            }
        }

        return nil
    }
}

enum LanguageSelection: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case english
    case french
    case spanish
    case german

    var id: String { rawValue }

    var whisperLanguageCode: String? {
        switch self {
        case .auto:
            return nil
        case .english:
            return "en"
        case .french:
            return "fr"
        case .spanish:
            return "es"
        case .german:
            return "de"
        }
    }

    var displayName: String {
        switch self {
        case .auto:
            return "Auto-detect"
        case .english:
            return "English"
        case .french:
            return "French"
        case .spanish:
            return "Spanish"
        case .german:
            return "German"
        }
    }
}

enum ModelPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case baseEnglish = "base.en"
    case mediumQ5 = "medium-q5_0"
    case largeV3Q5 = "large-v3-q5_0"

    static let preferredOrder: [ModelPreset] = [
        .mediumQ5,
        .baseEnglish,
        .largeV3Q5,
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .baseEnglish:
            return "base.en"
        case .mediumQ5:
            return "medium-q5_0"
        case .largeV3Q5:
            return "large-v3-q5_0"
        }
    }

    var subtitle: String {
        switch self {
        case .baseEnglish:
            return "Fastest, English only"
        case .mediumQ5:
            return "Balanced latency and accuracy"
        case .largeV3Q5:
            return "Highest accuracy, largest memory footprint"
        }
    }

    var approximateSizeDescription: String {
        switch self {
        case .baseEnglish:
            return "~140 MB"
        case .mediumQ5:
            return "~500 MB"
        case .largeV3Q5:
            return "~1.1 GB"
        }
    }

    var downloadURL: URL {
        URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-\(rawValue).bin")!
    }

    var fileName: String {
        "ggml-\(rawValue).bin"
    }

    var fileURL: URL {
        AppPaths.modelsDirectory.appendingPathComponent(fileName, isDirectory: false)
    }

    static func fromFileURL(_ fileURL: URL) -> ModelPreset? {
        allCases.first(where: { $0.fileName == fileURL.lastPathComponent })
    }
}
