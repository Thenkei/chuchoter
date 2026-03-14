import ApplicationServices
import AVFoundation
import AppKit
import CoreGraphics
import Foundation

@MainActor
final class PermissionManager: ObservableObject, PermissionManaging {
    var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    @Published private(set) var microphoneAuthorized = false
    @Published private(set) var accessibilityAuthorized = false

    init() {
        refresh()
    }

    func refresh() {
        microphoneAuthorized = microphoneStatus == .authorized
        accessibilityAuthorized = hasAccessibilityEventPostingAccess()
    }

    func requestMicrophoneAccess() async -> Bool {
        let granted = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
        refresh()
        return granted
    }

    func requestAccessibilityAccess() {
        let granted = CGRequestPostEventAccess()
        refresh()

        guard granted || accessibilityAuthorized else {
            openAccessibilitySettings()
            return
        }
    }

    func openMicrophoneSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    private func hasAccessibilityEventPostingAccess() -> Bool {
        // Auto-paste only needs permission to post synthetic keyboard events.
        // macOS surfaces that under Accessibility, but the dedicated runtime check
        // for this capability is CGPreflightPostEventAccess().
        AXIsProcessTrusted() || CGPreflightPostEventAccess()
    }
}
