import AVFoundation
import Foundation
import OSLog

final class AudioCapture {
    enum AudioCaptureError: LocalizedError {
        case unavailableInputDevice
        case unsupportedInputFormat
        case resampleFailed
        case alreadyRunning

        var errorDescription: String? {
            switch self {
            case .unavailableInputDevice:
                return "No audio input device is currently available."
            case .unsupportedInputFormat:
                return "The microphone format could not be converted to 16 kHz mono PCM float."
            case .resampleFailed:
                return "Audio resampling failed."
            case .alreadyRunning:
                return "Audio capture is already running."
            }
        }
    }

    struct ChunkConfiguration {
        let durationSeconds: Double
        let silenceThreshold: Double

        var frameCount: Int {
            max(16_000, Int(durationSeconds * 16_000))
        }
    }

    private final class SampleAccumulator {
        private let chunkFrameCount: Int
        private var buffer: [Float] = []

        init(chunkFrameCount: Int) {
            self.chunkFrameCount = chunkFrameCount
            self.buffer.reserveCapacity(chunkFrameCount * 2)
        }

        func append(_ samples: [Float]) -> [[Float]] {
            buffer.append(contentsOf: samples)

            var readyChunks: [[Float]] = []
            while buffer.count >= chunkFrameCount {
                readyChunks.append(Array(buffer.prefix(chunkFrameCount)))
                buffer.removeFirst(chunkFrameCount)
            }

            return readyChunks
        }

        func flush(minimumFrameCount: Int = 8_000) -> [Float]? {
            guard buffer.count >= minimumFrameCount else {
                buffer.removeAll(keepingCapacity: true)
                return nil
            }

            defer { buffer.removeAll(keepingCapacity: true) }
            return buffer
        }

    }

    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "audio-capture")
    private let engine = AVAudioEngine()
    private let processingQueue = DispatchQueue(label: "com.sinkneath.chuchoter.audio", qos: .userInitiated)

    private var converter: AVAudioConverter?
    private var targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var configurationObserver: NSObjectProtocol?
    private var accumulator: SampleAccumulator
    private var configuration: ChunkConfiguration

    var onChunkReady: (@Sendable ([Float]) -> Void)?

    init(configuration: ChunkConfiguration) {
        self.configuration = configuration
        self.accumulator = SampleAccumulator(chunkFrameCount: configuration.frameCount)
    }

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    func updateConfiguration(_ configuration: ChunkConfiguration) {
        self.configuration = configuration
        self.accumulator = SampleAccumulator(chunkFrameCount: configuration.frameCount)
    }

    func start() throws {
        guard !engine.isRunning else {
            throw AudioCaptureError.alreadyRunning
        }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else {
            throw AudioCaptureError.unavailableInputDevice
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.unsupportedInputFormat
        }

        self.converter = converter
        inputNode.removeTap(onBus: 0)

        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }

        inputNode.installTap(onBus: 0, bufferSize: 2_048, format: inputFormat) { [weak self] buffer, _ in
            self?.processingQueue.async {
                self?.handleInputBuffer(buffer)
            }
        }

        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.processingQueue.async {
                self?.restartForConfigurationChange()
            }
        }

        engine.prepare()
        try engine.start()
        logger.info("Audio engine started")
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()

        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }

        logger.info("Audio engine stopped")
    }

    func flushRemainingSamples() -> [Float]? {
        accumulator.flush()
    }

    private func restartForConfigurationChange() {
        do {
            stop()
            try start()
        } catch {
            logger.error("Failed to restart audio engine after configuration change: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleInputBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let converter else {
            return
        }

        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outputCapacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            return
        }

        var sourceConsumed = false
        var conversionError: NSError?

        let status = converter.convert(to: convertedBuffer, error: &conversionError) { _, outputStatus in
            if sourceConsumed {
                outputStatus.pointee = .noDataNow
                return nil
            }

            sourceConsumed = true
            outputStatus.pointee = .haveData
            return buffer
        }

        guard conversionError == nil, status != .error else {
            logger.error("Audio conversion failed: \(conversionError?.localizedDescription ?? "unknown", privacy: .public)")
            return
        }

        guard let channelData = convertedBuffer.floatChannelData?.pointee else {
            return
        }

        let frameCount = Int(convertedBuffer.frameLength)
        let samples = Array(UnsafeBufferPointer(start: channelData, count: frameCount))

        for chunk in accumulator.append(samples) where rms(chunk) >= configuration.silenceThreshold {
            onChunkReady?(chunk)
        }
    }

    private func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else {
            return 0
        }

        let meanSquare = samples.reduce(0.0) { partialResult, value in
            partialResult + Double(value * value)
        } / Double(samples.count)

        return sqrt(meanSquare)
    }
}
