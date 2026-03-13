import Foundation

struct TranscriptRecord: Codable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let text: String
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
}
