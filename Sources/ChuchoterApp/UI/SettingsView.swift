import AppKit
import Carbon
import SwiftUI

private enum SettingsRanges {
    static let minimumChunkDuration = 1.0
    static let maximumChunkDuration = 30.0
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case transcription
    case models
    case behavior
    case permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .transcription:
            return "Transcription"
        case .models:
            return "Models"
        case .behavior:
            return "Behavior"
        case .permissions:
            return "Permissions"
        }
    }

    var subtitle: String {
        switch self {
        case .transcription:
            return "Language, chunk size, and silence sensitivity."
        case .models:
            return "Download, switch, and reload Whisper models."
        case .behavior:
            return "System integration and launch preferences."
        case .permissions:
            return "Current macOS grants, update links, and unlocked features."
        }
    }

    var systemImage: String {
        switch self {
        case .transcription:
            return "waveform"
        case .models:
            return "shippingbox"
        case .behavior:
            return "switch.2"
        case .permissions:
            return "lock.shield"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var coordinator: TranscriptionCoordinator
    @State private var selection: SettingsSection? = .models

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            Divider()

            detailView(for: selection ?? .models)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 720, minHeight: 520)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(SettingsSection.allCases) { section in
                Button {
                    selection = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.systemImage)
                            .frame(width: 18)

                        Text(section.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(selection == section ? Color.accentColor.opacity(0.14) : Color.clear)
                )
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: 190)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func detailView(for section: SettingsSection) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(section.title)
                    .font(.largeTitle.weight(.semibold))

                Text(section.subtitle)
                    .foregroundStyle(.secondary)
            }

            Form {
                if let banner = coordinator.activeBannerState {
                    Section {
                        TranscriptionBannerView(state: banner) { action in
                            coordinator.performBannerAction(action)
                        }
                    }
                }

                switch section {
                case .transcription:
                    transcriptionPanel
                case .models:
                    modelPanel
                case .behavior:
                    behaviorPanel
                case .permissions:
                    permissionsPanel
                }
            }
        }
        .padding(24)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            coordinator.refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            coordinator.refreshPermissions()
        }
    }

    private var transcriptionPanel: some View {
        Group {
            Section("Language") {
                Picker("Language", selection: $settings.languageSelection) {
                    ForEach(LanguageSelection.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .help("Choose Auto-detect to let whisper.cpp infer the language, or lock a specific language to reduce detection overhead.")
            }

            Section("Chunk duration") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Audio context window")
                        Spacer()
                        Text("\(Int(settings.chunkDurationSeconds)) s")
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        Text("\(Int(SettingsRanges.minimumChunkDuration)) s")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Slider(
                            value: $settings.chunkDurationSeconds,
                            in: SettingsRanges.minimumChunkDuration...SettingsRanges.maximumChunkDuration,
                            step: 1
                        )
                        
                        Text("\(Int(SettingsRanges.maximumChunkDuration)) s")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                        .help("Shorter chunks reduce latency. Longer chunks improve context and accuracy but delay visible output.")

                    Text("Longer chunks improve context but add latency before text appears.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Silence threshold") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Skip quiet chunks")
                        Spacer()
                        Text(String(format: "%.3f", settings.silenceThreshold))
                            .foregroundStyle(.secondary)
                    }

                    Slider(value: $settings.silenceThreshold, in: 0.001...0.05, step: 0.001)
                        .help("Lower values make voice activation more sensitive. Higher values reject more background noise and silence.")

                    Text("Lower values make the app more eager to transcribe. Higher values reject more background noise.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var modelPanel: some View {
        Group {
            Section("Available models") {
                ForEach(coordinator.modelStates) { state in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Text(state.preset.title)
                                .font(.headline)

                            if state.isSelected {
                                Text("Active")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                        }

                        Text("\(state.preset.subtitle) • \(state.preset.approximateSizeDescription)")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack {
                            Text(footerText(for: state))
                                .font(.footnote)
                                .foregroundStyle(.secondary)

                            Spacer()

                            Button(buttonTitle(for: state)) {
                                handleModelAction(for: state)
                            }
                            .disabled(state.action == .downloading || state.action == .selected)
                            .fixedSize()
                        }

                        if state.isDownloading, let progress = coordinator.downloadProgress {
                            VStack(alignment: .leading, spacing: 8) {
                                ProgressView(value: progress.fractionCompleted)
                                Text(String(format: "%.1f MB / %.1f MB", progress.downloadedMegabytes, progress.totalMegabytes))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
            }

            Section("Model library") {
                HStack {
                    Button("Reload Model") {
                        coordinator.reloadModel()
                    }

                    Button("Open Models Folder") {
                        coordinator.openModelsDirectory()
                    }
                }
            }
        }
    }

    private var behaviorPanel: some View {
        Group {
            Section("Paste behavior") {
                Toggle("Auto-paste at cursor when hotkey recording stops", isOn: $settings.injectAtCursor)
            }

            Section("Launch behavior") {
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { coordinator.updateLaunchAtLogin($0) }
                ))
            }

            Section("Hotkey") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Current shortcut")
                        .font(.subheadline.weight(.medium))
                    Text(settings.recordHotKey.displayString)
                        .foregroundStyle(.secondary)

                    HotKeyRecorderControl(hotKey: settings.recordHotKey) { hotKey in
                        coordinator.updateRecordHotKey(hotKey)
                    }

                    Text("Press a key combination with at least one modifier. Press Escape to cancel recording a new shortcut.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var permissionsPanel: some View {
        Group {
            Section("Privacy access") {
                PermissionStatusCard(
                    title: "Microphone",
                    statusText: coordinator.microphonePermissionStatusDescription,
                    statusTone: microphoneStatusTone,
                    featureSummary: "Unlocks recording and transcription. Without it, the hold-to-record shortcut cannot start a session.",
                    detail: microphonePermissionDetail,
                    primaryActionTitle: microphonePrimaryActionTitle,
                    primaryAction: microphonePrimaryAction,
                    secondaryActionTitle: microphoneSecondaryActionTitle,
                    secondaryAction: microphoneSecondaryAction
                )

                PermissionStatusCard(
                    title: "Auto-paste access",
                    statusText: coordinator.accessibilityPermissionStatusDescription,
                    statusTone: coordinator.accessibilityAuthorized ? .granted : .attention,
                    featureSummary: "Unlocks only the synthetic paste event used to insert text automatically after recording stops.",
                    detail: accessibilityPermissionDetail,
                    primaryActionTitle: accessibilityPrimaryActionTitle,
                    primaryAction: accessibilityPrimaryAction,
                    secondaryActionTitle: "Open System Settings",
                    secondaryAction: {
                        coordinator.openAccessibilitySettings()
                    }
                )
            }

            Section("How permissions affect features") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Without microphone access, Chuchoter cannot capture audio and recording stays unavailable.")
                    Text(settings.injectAtCursor
                         ? "Without auto-paste access, transcripts are still copied to the clipboard, but insertion at the cursor falls back to copy-only behavior."
                         : "Auto-paste access is optional while auto-paste is disabled. Grant it only if you want transcripts inserted directly at the cursor.")
                    Text("The global hotkey uses Carbon hotkey registration, so Input Monitoring is not required for the current implementation.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
            }
        }
    }

    private var microphoneStatusTone: PermissionStatusCard.StatusTone {
        switch coordinator.microphonePermissionStatus {
        case .authorized:
            return .granted
        case .notDetermined:
            return .attention
        case .denied, .restricted:
            return .critical
        @unknown default:
            return .attention
        }
    }

    private var microphonePermissionDetail: String {
        switch coordinator.microphonePermissionStatus {
        case .authorized:
            return "macOS currently allows Chuchoter to access the microphone."
        case .notDetermined:
            return "Chuchoter has not requested microphone access yet. Grant it once to enable recording."
        case .denied:
            return "Microphone access was denied. Update it in System Settings before recording again."
        case .restricted:
            return "Microphone access is restricted by macOS or device policy and may not be changeable from this account."
        @unknown default:
            return "Microphone status could not be resolved."
        }
    }

    private var microphonePrimaryActionTitle: String {
        switch coordinator.microphonePermissionStatus {
        case .notDetermined:
            return "Grant Access"
        case .authorized, .denied, .restricted:
            return "Open System Settings"
        @unknown default:
            return "Refresh"
        }
    }

    private var microphonePrimaryAction: () -> Void {
        switch coordinator.microphonePermissionStatus {
        case .notDetermined:
            return {
                Task {
                    await coordinator.requestMicrophoneAccess()
                }
            }
        case .authorized, .denied, .restricted:
            return {
                coordinator.openMicrophoneSettings()
            }
        @unknown default:
            return {
                coordinator.refreshPermissions()
            }
        }
    }

    private var microphoneSecondaryActionTitle: String? {
        guard coordinator.microphonePermissionStatus == .notDetermined else {
            return nil
        }

        return "Open System Settings"
    }

    private var microphoneSecondaryAction: (() -> Void)? {
        guard coordinator.microphonePermissionStatus == .notDetermined else {
            return nil
        }

        return {
            coordinator.openMicrophoneSettings()
        }
    }

    private var accessibilityPermissionDetail: String {
        if coordinator.accessibilityAuthorized {
            return "macOS currently allows Chuchoter to post the paste shortcut event used for auto-paste. This permission only affects insertion at the cursor and is managed from the Accessibility privacy pane."
        }

        if settings.injectAtCursor {
            return "Auto-paste is enabled, but macOS has not granted the access exposed in the Accessibility pane. Chuchoter will still capture audio and copy the transcript, but it will not insert text directly."
        }

        return "This access is not granted. It stays optional until you enable auto-paste at the cursor, and it is not required for the global hotkey."
    }

    private var accessibilityPrimaryActionTitle: String {
        coordinator.accessibilityAuthorized ? "Refresh Status" : "Open Settings"
    }

    private var accessibilityPrimaryAction: () -> Void {
        if coordinator.accessibilityAuthorized {
            return {
                coordinator.refreshPermissions()
            }
        }

        return {
            coordinator.requestAccessibilityPrompt()
        }
    }

    private func buttonTitle(for state: ManagedModelState) -> String {
        switch state.action {
        case .download:
            return "Download & Use"
        case .downloading:
            return "Downloading…"
        case .useModel:
            return "Use Model"
        case .selected:
            return "Selected"
        }
    }

    private func handleModelAction(for state: ManagedModelState) {
        switch state.action {
        case .download:
            coordinator.downloadAndActivateModel(state.preset)
        case .useModel:
            coordinator.activateModel(state.preset)
        case .downloading, .selected:
            break
        }
    }

    private func footerText(for state: ManagedModelState) -> String {
        if state.isDownloading {
            return "Download in progress"
        }

        return state.isInstalled ? "Stored locally" : "Not downloaded yet"
    }
}

private struct PermissionStatusCard: View {
    enum StatusTone {
        case granted
        case attention
        case critical

        var foregroundColor: Color {
            switch self {
            case .granted:
                return .green
            case .attention:
                return .orange
            case .critical:
                return .red
            }
        }

        var backgroundColor: Color {
            switch self {
            case .granted:
                return Color.green.opacity(0.12)
            case .attention:
                return Color.orange.opacity(0.12)
            case .critical:
                return Color.red.opacity(0.10)
            }
        }
    }

    let title: String
    let statusText: String
    let statusTone: StatusTone
    let featureSummary: String
    let detail: String
    let primaryActionTitle: String
    let primaryAction: () -> Void
    let secondaryActionTitle: String?
    let secondaryAction: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)

                    Text(featureSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                Text(statusText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusTone.foregroundColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(statusTone.backgroundColor, in: Capsule())
            }

            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(primaryActionTitle, action: primaryAction)
                    .controlSize(.small)

                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

private struct HotKeyRecorderControl: View {
    let hotKey: HotKeyDefinition
    let onCapture: (HotKeyDefinition) -> Void

    @State private var isRecording = false
    @State private var validationMessage: String?
    @State private var eventMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(isRecording ? "Press keys..." : "Record New Shortcut") {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            }
            .buttonStyle(.borderedProminent)

            Text(isRecording ? "Listening for the next key combination." : "Shortcut updates apply immediately after a valid combination is captured.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let validationMessage {
                Text(validationMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        validationMessage = nil
        isRecording = true

        guard eventMonitor == nil else {
            return
        }

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isRecording else {
                return event
            }

            let modifiers = HotKeyModifiers(eventFlags: event.modifierFlags)
            if event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                stopRecording()
                return nil
            }

            guard let capturedHotKey = HotKeyDefinition(event: event) else {
                return nil
            }

            if let validationError = capturedHotKey.validationError {
                validationMessage = validationError
                NSSound.beep()
                return nil
            }

            validationMessage = nil
            stopRecording()
            onCapture(capturedHotKey)
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false

        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}
