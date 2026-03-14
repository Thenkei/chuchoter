import SwiftUI

@main
struct ChuchoterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = TranscriptionCoordinator.shared

    var body: some Scene {
        Settings {
            SettingsView(settings: coordinator.appSettings, coordinator: coordinator)
                .frame(minWidth: 720, minHeight: 520)
        }
    }
}
