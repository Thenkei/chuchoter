import Foundation
import XCTest
@testable import ChuchoterApp

final class ModelManagementTests: XCTestCase {
    private var temporaryRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporaryRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chuchoter-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRootDirectory, withIntermediateDirectories: true)
        setenv("CHUCHOTER_APP_SUPPORT_PATH", temporaryRootDirectory.path, 1)
        try AppPaths.ensureDirectoriesExist()
    }

    override func tearDownWithError() throws {
        MockURLProtocol.requestHandler = nil
        MockURLProtocol.requestObserver = nil
        unsetenv("CHUCHOTER_APP_SUPPORT_PATH")

        if let temporaryRootDirectory {
            try? FileManager.default.removeItem(at: temporaryRootDirectory)
        }

        temporaryRootDirectory = nil
        try super.tearDownWithError()
    }

    @MainActor
    func testAppSettingsReadsPersistedSelectedModelPath() throws {
        let defaults = try makeDefaults()
        let persistedURL = ModelPreset.mediumQ5.fileURL
        defaults.set(persistedURL.path, forKey: "selected_model_path")

        let settings = AppSettings(defaults: defaults)

        XCTAssertEqual(settings.selectedModelURL?.path, persistedURL.path)
        XCTAssertEqual(settings.selectedModelPreset, .mediumQ5)
    }

    @MainActor
    func testAppSettingsExposesLegacySelectionForMigration() throws {
        let defaults = try makeDefaults()
        defaults.set(ModelPreset.baseEnglish.rawValue, forKey: "selected_model_identifier")

        let settings = AppSettings(defaults: defaults)

        XCTAssertNil(settings.selectedModelURL)
        XCTAssertEqual(settings.legacySelectedModelPreset, .baseEnglish)
        XCTAssertEqual(settings.selectedModelPreset, .baseEnglish)
    }

    func testModelSelectionResolverKeepsValidCurrentPath() {
        let baseURL = ModelPreset.baseEnglish.fileURL
        let largeURL = ModelPreset.largeV3Q5.fileURL

        let resolvedURL = ModelSelectionResolver.resolveSelectedModelURL(
            currentSelectedURL: largeURL,
            legacyPreset: .baseEnglish,
            installedModelURLsByPreset: [
                .baseEnglish: baseURL,
                .largeV3Q5: largeURL,
            ]
        )

        XCTAssertEqual(resolvedURL, largeURL)
    }

    func testModelSelectionResolverFallsBackToPreferredInstalledModelWhenCurrentSelectionIsMissing() {
        let baseURL = ModelPreset.baseEnglish.fileURL
        let largeURL = ModelPreset.largeV3Q5.fileURL
        let missingURL = temporaryRootDirectory.appendingPathComponent("missing.bin")

        let resolvedURL = ModelSelectionResolver.resolveSelectedModelURL(
            currentSelectedURL: missingURL,
            legacyPreset: nil,
            installedModelURLsByPreset: [
                .baseEnglish: baseURL,
                .largeV3Q5: largeURL,
            ]
        )

        XCTAssertEqual(resolvedURL, baseURL)
    }

    func testModelSelectionResolverReturnsNilWhenNoModelsAreInstalled() {
        let resolvedURL = ModelSelectionResolver.resolveSelectedModelURL(
            currentSelectedURL: nil,
            legacyPreset: .mediumQ5,
            installedModelURLsByPreset: [:]
        )

        XCTAssertNil(resolvedURL)
    }

    func testFreshDownloadWritesDestinationAndReportsProgress() async throws {
        let payload = Data("fresh-download".utf8)
        let client = ModelDownloadClient(session: makeSession())
        let progressRecorder = ProgressRecorder()

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Length": "\(payload.count)"]
            )!
            return (response, payload)
        }

        let destinationURL = try await client.download(preset: .baseEnglish) { progress in
            await progressRecorder.append(progress)
        }
        let observedProgress = await progressRecorder.snapshot()

        XCTAssertEqual(try Data(contentsOf: destinationURL), payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.downloadsDirectory.appendingPathComponent("\(ModelPreset.baseEnglish.fileName).part").path))
        XCTAssertEqual(observedProgress.last?.bytesWritten, Int64(payload.count))
        XCTAssertEqual(observedProgress.last?.totalBytes, Int64(payload.count))
    }

    func testResumedDownloadUsesRangeAndContentRangeTotal() async throws {
        let fullPayload = Data("0123456789".utf8)
        let partialPayload = fullPayload.prefix(3)
        let client = ModelDownloadClient(session: makeSession())
        let partialURL = AppPaths.downloadsDirectory.appendingPathComponent("\(ModelPreset.mediumQ5.fileName).part")
        try Data(partialPayload).write(to: partialURL)
        let progressRecorder = ProgressRecorder()

        MockURLProtocol.requestObserver = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=3-")
        }
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 206,
                httpVersion: nil,
                headerFields: ["Content-Range": "bytes 3-9/10"]
            )!
            return (response, fullPayload.suffix(from: 3))
        }

        let destinationURL = try await client.download(preset: .mediumQ5) { progress in
            await progressRecorder.append(progress)
        }
        let observedProgress = await progressRecorder.snapshot()

        XCTAssertEqual(try Data(contentsOf: destinationURL), fullPayload)
        XCTAssertEqual(observedProgress.last?.totalBytes, Int64(fullPayload.count))
    }

    func testRangeIgnoredByServerRestartsDownloadFromScratch() async throws {
        let stalePartialPayload = Data("stale".utf8)
        let fullPayload = Data("replacement".utf8)
        let client = ModelDownloadClient(session: makeSession())
        let partialURL = AppPaths.downloadsDirectory.appendingPathComponent("\(ModelPreset.largeV3Q5.fileName).part")
        try stalePartialPayload.write(to: partialURL)
        let progressRecorder = ProgressRecorder()

        MockURLProtocol.requestObserver = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=\(stalePartialPayload.count)-")
        }
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Length": "\(fullPayload.count)"]
            )!
            return (response, fullPayload)
        }

        let destinationURL = try await client.download(preset: .largeV3Q5) { progress in
            await progressRecorder.append(progress)
        }
        let observedProgress = await progressRecorder.snapshot()

        XCTAssertEqual(try Data(contentsOf: destinationURL), fullPayload)
        XCTAssertEqual(observedProgress.last?.bytesWritten, Int64(fullPayload.count))
        XCTAssertEqual(observedProgress.last?.totalBytes, Int64(fullPayload.count))
    }

    func testFailedDownloadPreservesPartialFile() async throws {
        let partialPayload = Data("ab".utf8)
        let client = ModelDownloadClient(session: makeSession())
        let partialURL = AppPaths.downloadsDirectory.appendingPathComponent("\(ModelPreset.baseEnglish.fileName).part")
        try partialPayload.write(to: partialURL)

        MockURLProtocol.requestHandler = { _ in
            throw URLError(.notConnectedToInternet)
        }

        do {
            _ = try await client.download(preset: .baseEnglish) { _ in }
            XCTFail("Expected download to fail")
        } catch {
            XCTAssertEqual(try Data(contentsOf: partialURL), partialPayload)
        }
    }

    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "chuchoter.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw XCTSkip("Unable to create isolated UserDefaults suite")
        }

        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestObserver: (@Sendable (URLRequest) -> Void)?
    nonisolated(unsafe) static var requestHandler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            Self.requestObserver?(request)
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private actor ProgressRecorder {
    private var progressValues: [ModelDownloadProgress] = []

    func append(_ progress: ModelDownloadProgress) {
        progressValues.append(progress)
    }

    func snapshot() -> [ModelDownloadProgress] {
        progressValues
    }
}
