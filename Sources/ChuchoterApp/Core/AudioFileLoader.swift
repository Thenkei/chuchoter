@preconcurrency import AVFoundation
import Foundation

enum AudioFileLoaderError: LocalizedError {
    case couldNotCreateInputBuffer
    case couldNotCreateOutputBuffer
    case couldNotCreateConverter
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .couldNotCreateInputBuffer:
            return "Could not allocate an input audio buffer."
        case .couldNotCreateOutputBuffer:
            return "Could not allocate an output audio buffer."
        case .couldNotCreateConverter:
            return "Could not create an audio converter for the sample file."
        case let .conversionFailed(message):
            return "Audio conversion failed: \(message)"
        }
    }
}

enum AudioFileLoader {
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

    static func loadMonoFloat16kSamples(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let sourceFormat = file.processingFormat
        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        )!

        guard let inputBuffer = AVAudioPCMBuffer(
            pcmFormat: sourceFormat,
            frameCapacity: AVAudioFrameCount(file.length)
        ) else {
            throw AudioFileLoaderError.couldNotCreateInputBuffer
        }

        try file.read(into: inputBuffer)

        if sourceFormat.sampleRate == targetFormat.sampleRate,
           sourceFormat.channelCount == targetFormat.channelCount,
           sourceFormat.commonFormat == targetFormat.commonFormat,
           let channelData = inputBuffer.floatChannelData?.pointee {
            return Array(UnsafeBufferPointer(start: channelData, count: Int(inputBuffer.frameLength)))
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw AudioFileLoaderError.couldNotCreateConverter
        }

        let estimatedOutputFrames = AVAudioFrameCount(
            (Double(inputBuffer.frameLength) * (targetFormat.sampleRate / sourceFormat.sampleRate)).rounded(.up)
        ) + 64

        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedOutputFrames) else {
            throw AudioFileLoaderError.couldNotCreateOutputBuffer
        }

        var conversionError: NSError?
        let inputSource = ConversionInputSource(buffer: inputBuffer)
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            inputSource.nextBuffer(outStatus)
        }

        guard status != .error, conversionError == nil else {
            throw AudioFileLoaderError.conversionFailed(conversionError?.localizedDescription ?? "unknown")
        }

        guard let outputData = outputBuffer.floatChannelData?.pointee else {
            throw AudioFileLoaderError.couldNotCreateOutputBuffer
        }

        return Array(UnsafeBufferPointer(start: outputData, count: Int(outputBuffer.frameLength)))
    }
}
