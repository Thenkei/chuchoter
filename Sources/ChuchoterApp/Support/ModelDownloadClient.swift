import Foundation
import OSLog

actor ModelDownloadClient {
    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "model-download")
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func download(
        preset: ModelPreset,
        progressHandler: @escaping @Sendable (ModelDownloadProgress) async -> Void
    ) async throws -> URL {
        try AppPaths.ensureDirectoriesExist()

        let destinationURL = AppPaths.modelsDirectory.appendingPathComponent(preset.fileName, isDirectory: false)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            logger.info("Model already present at \(destinationURL.path, privacy: .public)")
            return destinationURL
        }

        let partialURL = AppPaths.downloadsDirectory.appendingPathComponent("\(preset.fileName).part", isDirectory: false)
        let existingBytes = (try? FileManager.default.attributesOfItem(atPath: partialURL.path)[.size] as? Int64) ?? 0

        var request = URLRequest(url: preset.downloadURL)
        if existingBytes > 0 {
            request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
        }

        let (bytes, response) = try await session.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) || httpResponse.statusCode == 206 else {
            throw URLError(.badServerResponse)
        }

        let expectedContentLength = response.expectedContentLength
        let totalBytes: Int64
        if httpResponse.statusCode == 206 {
            totalBytes = max(existingBytes + expectedContentLength, existingBytes)
        } else {
            totalBytes = expectedContentLength
            if existingBytes > 0, FileManager.default.fileExists(atPath: partialURL.path) {
                try FileManager.default.removeItem(at: partialURL)
            }
        }

        if !FileManager.default.fileExists(atPath: partialURL.path) {
            FileManager.default.createFile(atPath: partialURL.path, contents: nil)
        }

        let handle = try FileHandle(forWritingTo: partialURL)
        defer {
            try? handle.close()
        }

        try handle.seekToEnd()
        var writtenBytes = existingBytes

        var chunkBuffer = Data()
        chunkBuffer.reserveCapacity(64 * 1024)

        for try await byte in bytes {
            chunkBuffer.append(byte)

            if chunkBuffer.count >= 64 * 1024 {
                try handle.write(contentsOf: chunkBuffer)
                writtenBytes += Int64(chunkBuffer.count)
                chunkBuffer.removeAll(keepingCapacity: true)

                await progressHandler(
                    ModelDownloadProgress(
                        modelIdentifier: preset.rawValue,
                        bytesWritten: writtenBytes,
                        totalBytes: max(totalBytes, writtenBytes)
                    )
                )
            }
        }

        if !chunkBuffer.isEmpty {
            try handle.write(contentsOf: chunkBuffer)
            writtenBytes += Int64(chunkBuffer.count)

            await progressHandler(
                ModelDownloadProgress(
                    modelIdentifier: preset.rawValue,
                    bytesWritten: writtenBytes,
                    totalBytes: max(totalBytes, writtenBytes)
                )
            )
        }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        try FileManager.default.moveItem(at: partialURL, to: destinationURL)
        return destinationURL
    }
}
