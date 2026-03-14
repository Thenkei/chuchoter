import Foundation
import OSLog

enum ModelDownloadError: LocalizedError {
    case downloadAlreadyInProgress(String)

    var errorDescription: String? {
        switch self {
        case let .downloadAlreadyInProgress(identifier):
            return "A model download is already in progress for \(identifier). Wait for it to finish before starting another download."
        }
    }
}

actor ModelDownloadClient {
    private let logger = Logger(subsystem: "com.sinkneath.chuchoter", category: "model-download")
    private let session: URLSession
    private var activeDownloadIdentifier: String?

    init(session: URLSession = .shared) {
        self.session = session
    }

    func download(
        preset: ModelPreset,
        progressHandler: @escaping @Sendable (ModelDownloadProgress) async -> Void
    ) async throws -> URL {
        if let activeDownloadIdentifier {
            throw ModelDownloadError.downloadAlreadyInProgress(activeDownloadIdentifier)
        }

        activeDownloadIdentifier = preset.rawValue
        defer {
            activeDownloadIdentifier = nil
        }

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

        let resumedBytes = httpResponse.statusCode == 206 ? existingBytes : 0
        if httpResponse.statusCode == 200, existingBytes > 0, FileManager.default.fileExists(atPath: partialURL.path) {
            try FileManager.default.removeItem(at: partialURL)
        }

        if !FileManager.default.fileExists(atPath: partialURL.path) {
            FileManager.default.createFile(atPath: partialURL.path, contents: nil)
        }

        let totalBytes = resolvedTotalBytes(
            from: httpResponse,
            expectedContentLength: response.expectedContentLength,
            existingBytes: resumedBytes
        )

        let handle = try FileHandle(forWritingTo: partialURL)
        defer {
            try? handle.close()
        }

        if resumedBytes > 0 {
            try handle.seekToEnd()
        } else {
            try handle.truncate(atOffset: 0)
        }

        var writtenBytes = resumedBytes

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
            _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: partialURL)
        } else {
            try FileManager.default.moveItem(at: partialURL, to: destinationURL)
        }

        return destinationURL
    }

    private func resolvedTotalBytes(
        from response: HTTPURLResponse,
        expectedContentLength: Int64,
        existingBytes: Int64
    ) -> Int64 {
        if let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
           let total = parseTotalBytes(fromContentRange: contentRange) {
            return total
        }

        if expectedContentLength > 0 {
            return response.statusCode == 206 ? existingBytes + expectedContentLength : expectedContentLength
        }

        return max(existingBytes, 0)
    }

    private func parseTotalBytes(fromContentRange contentRange: String) -> Int64? {
        guard let totalString = contentRange.split(separator: "/").last,
              totalString != "*",
              let total = Int64(totalString)
        else {
            return nil
        }

        return total
    }
}
