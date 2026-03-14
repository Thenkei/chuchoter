import ApplicationServices
import AVFoundation
import AppKit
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
        accessibilityAuthorized = AXIsProcessTrusted()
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
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func openMicrophoneSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else {
            return
        }

        NSWorkspace.shared.open(url)
    }
}
