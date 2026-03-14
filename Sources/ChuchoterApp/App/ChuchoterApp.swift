import SwiftUI

@main
struct ChuchoterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var smokeTestController = PhaseOneSmokeTestController.shared

    var body: some Scene {
        WindowGroup {
            PhaseOneBootstrapView(controller: smokeTestController)
                .frame(minWidth: 720, minHeight: 520)
        }
    }
}
