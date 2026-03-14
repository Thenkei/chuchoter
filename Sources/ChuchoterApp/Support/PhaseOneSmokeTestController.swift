import Foundation
import OSLog

@MainActor
final class PhaseOneSmokeTestController: ObservableObject {
    static let shared = PhaseOneSmokeTestController()
    private static let logFileURL = AppPaths.applicationSupportDirectory.appendingPathComponent("phase1-smoke-test.log")

    enum Status: Equatable {
        case idle
        case preparing
        case loadingModel(String)
        case transcribing
        case success(String)
        case failure(String)

        var title: String {
            switch self {
            case .idle:
                return "Ready"
            case .preparing:
                return "Preparing sample and model"
            case let .loadingModel(path):
                return "Loading model at \(path)"
            case .transcribing:
                return "Running whisper_full on bundled jfk.wav"
            case .success:
                return "Transcription complete"
            case let .failure(message):
                return "Failed: \(message)"
            }
        }
    }

    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "phase-one")
    private var hasStarted = false

    @Published private(set) var status: Status = .idle
    @Published private(set) var transcript = ""
    @Published private(set) var modelPath = ""
    @Published private(set) var samplePath = ""

    func runOnLaunch() async {
        guard !hasStarted else {
            return
        }

        hasStarted = true
        status = .preparing

        do {
            try AppPaths.ensureDirectoriesExist()
            writeMarker("launch started")

            let resolvedModelURL = try resolveModelURL()
            modelPath = resolvedModelURL.path
            status = .loadingModel(resolvedModelURL.lastPathComponent)
            writeMarker("resolved model: \(resolvedModelURL.path)")

            let resolvedSampleURL = try resolveSampleURL()
            samplePath = resolvedSampleURL.path
            writeMarker("resolved sample: \(resolvedSampleURL.path)")

            let samples = try AudioFileLoader.loadMonoFloat16kSamples(from: resolvedSampleURL)
            writeMarker("loaded sample frames: \(samples.count)")
            let bridge = try WhisperBridge(modelPath: resolvedModelURL.path)
            writeMarker("whisper context initialized")

            status = .transcribing
            writeMarker("about to call whisper_full")
            let result = try await bridge.transcribe(
                WhisperTranscriptionRequest(
                    samples: samples,
                    languageCode: "en",
                    singleSegment: false
                )
            )

            transcript = result.text
            status = .success(result.text)
            writeMarker("transcription complete: \(result.text)")

            logger.info("Phase 1 transcription result: \(result.text, privacy: .public)")
            print("----- Chuchoter Phase 1 Transcription -----")
            print(result.text)
            print("------------------------------------------")
        } catch {
            status = .failure(error.localizedDescription)
            writeMarker("failure: \(error.localizedDescription)")
            logger.error("Phase 1 smoke test failed: \(error.localizedDescription, privacy: .public)")
            print("Phase 1 smoke test failed: \(error.localizedDescription)")
        }
    }

    func rerun() {
        hasStarted = false
        transcript = ""
        Task {
            await runOnLaunch()
        }
    }

    private func resolveSampleURL() throws -> URL {
        if let bundleURL = Bundle.main.url(forResource: "jfk", withExtension: "wav") {
            return bundleURL
        }

        throw WhisperBridgeError.modelNotFound("Bundled sample jfk.wav is missing from the app resources.")
    }

    private func resolveModelURL() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let explicitModelPath = environment["CHUCHOTER_MODEL_PATH"], !explicitModelPath.isEmpty {
            let url = URL(fileURLWithPath: explicitModelPath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw WhisperBridgeError.modelNotFound(url.path)
            }

            return url
        }

        if let configuredModelURL = AppSettings().selectedModelURL,
           FileManager.default.fileExists(atPath: configuredModelURL.path) {
            return configuredModelURL
        }

        let modelCandidates = (try? FileManager.default.contentsOfDirectory(
            at: AppPaths.modelsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []

        if let firstMatch = modelCandidates.first(where: { $0.pathExtension == "bin" && $0.lastPathComponent.hasPrefix("ggml-") }) {
            return firstMatch
        }

        throw WhisperBridgeError.modelNotFound(
            "\(AppPaths.modelsDirectory.path). Set CHUCHOTER_MODEL_PATH in the Xcode scheme or place a ggml model in Application Support."
        )
    }

    private func writeMarker(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"

        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: Self.logFileURL.path),
               let handle = try? FileHandle(forWritingTo: Self.logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: Self.logFileURL, options: .atomic)
            }
        }
    }
}
