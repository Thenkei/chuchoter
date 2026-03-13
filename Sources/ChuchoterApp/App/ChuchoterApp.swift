import SwiftUI

@main
struct ChuchoterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = TranscriptionCoordinator()

    var body: some Scene {
        MenuBarExtra("Chuchoter", systemImage: coordinator.isRecording ? "waveform.circle.fill" : "waveform.circle") {
            MenuBarRootView(coordinator: coordinator)
                .frame(width: 420, height: 560)
                .onAppear {
                    coordinator.onAppear()
                }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(settings: coordinator.appSettings, coordinator: coordinator)
                .frame(width: 460, height: 420)
        }
    }
}
