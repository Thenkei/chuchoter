import Foundation
import OSLog
import os.signpost

#if canImport(whisper)
import whisper
#endif

enum WhisperBridgeError: LocalizedError {
    case frameworkUnavailable
    case noModelSelected
    case modelNotFound(String)
    case contextInitializationFailed(String)
    case transcriptionFailed(Int32)
    case emptyAudio
    case modelDownloadInProgress

    var errorDescription: String? {
        switch self {
        case .frameworkUnavailable:
            return "The local whisper.xcframework has not been built yet. Run ./scripts/build_whisper_xcframework.sh after switching xcode-select to full Xcode."
        case .noModelSelected:
            return "No Whisper model is selected. Download or choose a model before transcribing."
        case let .modelNotFound(path):
            return "Model file not found at \(path)"
        case let .contextInitializationFailed(path):
            return "Failed to initialize whisper context using model at \(path)"
        case let .transcriptionFailed(code):
            return "whisper_full failed with code \(code)"
        case .emptyAudio:
            return "Audio chunk was empty"
        case .modelDownloadInProgress:
            return "A Whisper model download is still in progress."
        }
    }
}

struct WhisperTranscriptionRequest: Sendable {
    let samples: [Float]
    let languageCode: String?
    let singleSegment: Bool
}

actor WhisperBridge: WhisperTranscribing {
    #if canImport(whisper)
    private final class ContextBox: @unchecked Sendable {
        let pointer: OpaquePointer

        init(pointer: OpaquePointer) {
            self.pointer = pointer
        }

        deinit {
            whisper_free(pointer)
        }
    }
    #endif

    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "whisper")
    private let signpostLog = OSLog(subsystem: "com.sinkneath.chuchoter", category: .pointsOfInterest)
    private let modelPath: String

#if canImport(whisper)
    private var contextBox: ContextBox?
#endif

    init(modelPath: String) throws {
        self.modelPath = modelPath
#if canImport(whisper)
        let signpostID = OSSignpostID(log: signpostLog)
        os_signpost(.begin, log: signpostLog, name: "WhisperContextInit", signpostID: signpostID, "%{public}s", modelPath)
        defer {
            os_signpost(.end, log: signpostLog, name: "WhisperContextInit", signpostID: signpostID)
        }
        self.contextBox = ContextBox(pointer: try Self.makeContext(modelPath: modelPath, logger: logger))
#endif
    }

    func warmUp() async throws {
        let silentBuffer = [Float](repeating: 0, count: 16_000)
        let signpostID = OSSignpostID(log: signpostLog)
        os_signpost(.begin, log: signpostLog, name: "WhisperWarmUp", signpostID: signpostID)
        defer {
            os_signpost(.end, log: signpostLog, name: "WhisperWarmUp", signpostID: signpostID)
        }
        _ = try await transcribe(WhisperTranscriptionRequest(samples: silentBuffer, languageCode: "en", singleSegment: true))
    }

    func transcribe(_ request: WhisperTranscriptionRequest) async throws -> WhisperTranscriptionResult {
        guard !request.samples.isEmpty else {
            throw WhisperBridgeError.emptyAudio
        }

#if canImport(whisper)
        try initializeContextIfNeeded()
        guard let context = contextBox?.pointer else {
            throw WhisperBridgeError.contextInitializationFailed(modelPath)
        }

        let signpostID = OSSignpostID(log: signpostLog)
        os_signpost(.begin, log: signpostLog, name: "WhisperTranscribeChunk", signpostID: signpostID, "samples=%d", request.samples.count)
        defer {
            os_signpost(.end, log: signpostLog, name: "WhisperTranscribeChunk", signpostID: signpostID)
        }

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.print_realtime = false
        params.print_progress = false
        params.print_timestamps = false
        params.print_special = false
        params.translate = false
        params.no_context = true
        params.single_segment = request.singleSegment
        params.no_timestamps = request.singleSegment
        params.offset_ms = 0
        params.n_threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))

        whisper_reset_timings(context)

        let resultCode: Int32
        if let languageCode = request.languageCode {
            resultCode = languageCode.withCString { languagePointer in
                params.language = languagePointer
                return request.samples.withUnsafeBufferPointer { samples in
                    whisper_full(context, params, samples.baseAddress, Int32(samples.count))
                }
            }
        } else {
            params.language = nil
            resultCode = request.samples.withUnsafeBufferPointer { samples in
                whisper_full(context, params, samples.baseAddress, Int32(samples.count))
            }
        }

        guard resultCode == 0 else {
            logger.error("whisper_full failed with code \(resultCode)")
            throw WhisperBridgeError.transcriptionFailed(resultCode)
        }

        let segmentCount = Int(whisper_full_n_segments(context))
        var segments: [WhisperSegmentResult] = []
        segments.reserveCapacity(segmentCount)

        for index in 0..<segmentCount {
            let text = String(cString: whisper_full_get_segment_text(context, Int32(index))).trimmingCharacters(in: .whitespacesAndNewlines)
            segments.append(
                WhisperSegmentResult(
                    index: index,
                    startTimestampMs: Int(whisper_full_get_segment_t0(context, Int32(index)) * 10),
                    endTimestampMs: Int(whisper_full_get_segment_t1(context, Int32(index)) * 10),
                    text: text
                )
            )
        }

        let fullText = segments
            .map(\.text)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let timings = whisper_get_timings(context).pointee

        return WhisperTranscriptionResult(
            text: fullText,
            segments: segments,
            duration: Double(request.samples.count) / 16_000,
            encodeMilliseconds: Double(timings.encode_ms),
            decodeMilliseconds: Double(timings.decode_ms)
        )
#else
        throw WhisperBridgeError.frameworkUnavailable
#endif
    }

    private func initializeContextIfNeeded() throws {
#if canImport(whisper)
        guard contextBox == nil else {
            return
        }
        self.contextBox = ContextBox(pointer: try Self.makeContext(modelPath: modelPath, logger: logger))
#endif
    }

#if canImport(whisper)
    private nonisolated static func makeContext(modelPath: String, logger: Logger) throws -> OpaquePointer {
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw WhisperBridgeError.modelNotFound(modelPath)
        }

        var gpuParams = whisper_context_default_params()
        gpuParams.use_gpu = true
        gpuParams.flash_attn = true

        if let gpuContext = whisper_init_from_file_with_params(modelPath, gpuParams) {
            logger.info("Loaded whisper model with GPU enabled from \(modelPath, privacy: .public)")
            return gpuContext
        }

        logger.notice("GPU initialization failed for model at \(modelPath, privacy: .public); retrying on CPU")

        var cpuParams = whisper_context_default_params()
        cpuParams.use_gpu = false
        cpuParams.flash_attn = false

        guard let cpuContext = whisper_init_from_file_with_params(modelPath, cpuParams) else {
            throw WhisperBridgeError.contextInitializationFailed(modelPath)
        }

        logger.info("Loaded whisper model on CPU from \(modelPath, privacy: .public)")
        return cpuContext
    }
#endif
}
