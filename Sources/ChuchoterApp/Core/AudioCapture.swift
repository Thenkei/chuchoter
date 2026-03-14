@preconcurrency import AVFoundation
import Foundation
import OSLog

final class AudioCapture: NSObject {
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
        private var readIndex = 0

        init(chunkFrameCount: Int) {
            self.chunkFrameCount = chunkFrameCount
            self.buffer.reserveCapacity(chunkFrameCount * 2)
        }

        func append(_ samples: [Float]) -> [[Float]] {
            buffer.append(contentsOf: samples)

            var readyChunks: [[Float]] = []
            while availableFrameCount >= chunkFrameCount {
                let chunkEndIndex = readIndex + chunkFrameCount
                readyChunks.append(Array(buffer[readIndex..<chunkEndIndex]))
                readIndex = chunkEndIndex
            }

            compactIfNeeded()
            return readyChunks
        }

        func flush(minimumFrameCount: Int = 8_000) -> [Float]? {
            guard availableFrameCount >= minimumFrameCount else {
                reset()
                return nil
            }

            let tail = Array(buffer[readIndex...])
            reset()
            return tail
        }

        private var availableFrameCount: Int {
            buffer.count - readIndex
        }

        private func compactIfNeeded() {
            guard readIndex > 0, readIndex * 2 >= buffer.count else {
                return
            }

            buffer.removeFirst(readIndex)
            readIndex = 0
        }

        private func reset() {
            buffer.removeAll(keepingCapacity: true)
            readIndex = 0
        }
    }

    private final class ConversionInputSource: @unchecked Sendable {
        private var didConsumeBuffer = false
        private let buffer: AVAudioPCMBuffer

        init(buffer: AVAudioPCMBuffer) {
            self.buffer = buffer
        }

        func nextBuffer(_ outputStatus: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            guard !didConsumeBuffer else {
                outputStatus.pointee = .noDataNow
                return nil
            }

            didConsumeBuffer = true
            outputStatus.pointee = .haveData
            return buffer
        }
    }

    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "audio-capture")
    private let engine = AVAudioEngine()
    private let configurationQueue = DispatchQueue(label: "com.sinkneath.chuchoter.audio.configuration", qos: .userInitiated)

    private var converter: AVAudioConverter?
    private var targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var accumulator: SampleAccumulator
    private var configuration: ChunkConfiguration
    private var shouldBeRunning = false
    private var isTransitioningEngineState = false
    private var pendingRestartWorkItem: DispatchWorkItem?
    private var lastSuccessfulStartUptime = 0.0

    var onChunkReady: (@Sendable ([Float]) -> Void)?

    init(configuration: ChunkConfiguration) {
        self.configuration = configuration
        self.accumulator = SampleAccumulator(chunkFrameCount: configuration.frameCount)
        super.init()
    }

    deinit {
        NotificationCenter.default.removeObserver(
            self,
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )
    }

    func updateConfiguration(_ configuration: ChunkConfiguration) {
        self.configuration = configuration
        self.accumulator = SampleAccumulator(chunkFrameCount: configuration.frameCount)
    }

    func start() throws {
        guard !shouldBeRunning, !isTransitioningEngineState else {
            throw AudioCaptureError.alreadyRunning
        }

        shouldBeRunning = true

        do {
            try startEngine()
        } catch {
            shouldBeRunning = false
            throw error
        }
    }

    func stop() {
        shouldBeRunning = false
        pendingRestartWorkItem?.cancel()
        pendingRestartWorkItem = nil
        stopEngine()
    }

    func flushRemainingSamples() -> [Float]? {
        guard let remainingSamples = accumulator.flush(),
              rms(remainingSamples) >= configuration.silenceThreshold else {
            return nil
        }

        return remainingSamples
    }

    private func restartForConfigurationChange() {
        guard shouldBeRunning, !isTransitioningEngineState else {
            return
        }

        do {
            logger.notice("Restarting audio engine after configuration change")
            stopEngine()
            try startEngine()
        } catch {
            logger.error("Failed to restart audio engine after configuration change: \(error.localizedDescription, privacy: .public)")
        }
    }

    @objc
    private func handleAudioEngineConfigurationChange() {
        guard shouldBeRunning else {
            logger.debug("Ignoring audio engine configuration change because capture is not active")
            return
        }

        let uptimeSinceStart = ProcessInfo.processInfo.systemUptime - lastSuccessfulStartUptime
        guard uptimeSinceStart > 1 else {
            logger.debug("Ignoring audio engine configuration change during startup stabilization")
            return
        }

        pendingRestartWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.restartForConfigurationChange()
        }
        pendingRestartWorkItem = workItem
        configurationQueue.asyncAfter(deadline: .now() + .milliseconds(250), execute: workItem)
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

        var conversionError: NSError?
        let inputSource = ConversionInputSource(buffer: buffer)

        let status = converter.convert(to: convertedBuffer, error: &conversionError) { _, outputStatus in
            inputSource.nextBuffer(outputStatus)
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

    private func startEngine() throws {
        guard !engine.isRunning else {
            return
        }

        isTransitioningEngineState = true
        defer { isTransitioningEngineState = false }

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

        NotificationCenter.default.removeObserver(
            self,
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )

        inputNode.installTap(onBus: 0, bufferSize: 2_048, format: inputFormat) { [weak self] buffer, _ in
            self?.handleInputBuffer(buffer)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioEngineConfigurationChange),
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )

        engine.prepare()
        try engine.start()
        lastSuccessfulStartUptime = ProcessInfo.processInfo.systemUptime
        logger.info("Audio engine started")
    }

    private func stopEngine() {
        guard engine.isRunning || converter != nil else {
            return
        }

        isTransitioningEngineState = true
        defer { isTransitioningEngineState = false }

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil

        NotificationCenter.default.removeObserver(
            self,
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )

        logger.info("Audio engine stopped")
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
