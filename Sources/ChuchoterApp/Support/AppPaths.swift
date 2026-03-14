import Foundation

enum AppPaths {
    static let appSupportDirectoryName = "Chuchoter"
    static let historyDefaultsKey = "transcript_history"
    private static let overrideEnvironmentKey = "CHUCHOTER_APP_SUPPORT_PATH"

    static var applicationSupportDirectory: URL {
        if let overridePathPointer = getenv(overrideEnvironmentKey) {
            let overridePath = String(cString: overridePathPointer)
            if !overridePath.isEmpty {
                return URL(fileURLWithPath: overridePath, isDirectory: true)
            }
        }

        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent(appSupportDirectoryName, isDirectory: true)
    }

    static var modelsDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("models", isDirectory: true)
    }

    static var downloadsDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("downloads", isDirectory: true)
    }

    static func ensureDirectoriesExist() throws {
        let fileManager = FileManager.default

        try fileManager.createDirectory(at: applicationSupportDirectory, withIntermediateDirectories: true, attributes: nil)
        try fileManager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true, attributes: nil)
        try fileManager.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true, attributes: nil)
    }
}
