import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await PhaseOneSmokeTestController.shared.runOnLaunch()
        }
    }
}
