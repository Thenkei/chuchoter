import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case transcription
    case models
    case behavior

    var id: String { rawValue }

    var title: String {
        switch self {
        case .transcription:
            return "Transcription"
        case .models:
            return "Models"
        case .behavior:
            return "Behavior"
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
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var coordinator: TranscriptionCoordinator
    @State private var selection: SettingsSection? = .models

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 140, ideal: 150, max: 170)
            .listStyle(.sidebar)
        } detail: {
            detailView(for: selection ?? .models)
        }
        .frame(minWidth: 720, minHeight: 520)
    }

    @ViewBuilder
    private func detailView(for section: SettingsSection) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.title)
                        .font(.largeTitle.weight(.semibold))

                    Text(section.subtitle)
                        .foregroundStyle(.secondary)
                }

                switch section {
                case .transcription:
                    transcriptionPanel
                case .models:
                    modelPanel
                case .behavior:
                    behaviorPanel
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var transcriptionPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsCard("Language") {
                Picker("Language", selection: $settings.languageSelection) {
                    ForEach(LanguageSelection.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 280, alignment: .leading)
            }

            settingsCard("Chunk duration") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Audio context window")
                        Spacer()
                        Text("\(Int(settings.chunkDurationSeconds)) s")
                            .foregroundStyle(.secondary)
                    }

                    Slider(value: $settings.chunkDurationSeconds, in: 5...30, step: 1)

                    Text("Longer chunks improve context but add latency before text appears.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            settingsCard("Silence threshold") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Skip quiet chunks")
                        Spacer()
                        Text(String(format: "%.3f", settings.silenceThreshold))
                            .foregroundStyle(.secondary)
                    }

                    Slider(value: $settings.silenceThreshold, in: 0.001...0.05, step: 0.001)

                    Text("Lower values make the app more eager to transcribe. Higher values reject more background noise.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var modelPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let error = coordinator.lastErrorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }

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
                .padding(16)
                .background(
                    state.isSelected ? Color.accentColor.opacity(0.08) : Color(NSColor.controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 16)
                )
            }

            settingsCard("Model library") {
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
        VStack(alignment: .leading, spacing: 18) {
            settingsCard("Paste behavior") {
                Toggle("Auto-paste at cursor when hotkey recording stops", isOn: $settings.injectAtCursor)
            }

            settingsCard("Launch behavior") {
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
            }

            settingsCard("Hotkey") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Current shortcut")
                        .font(.subheadline.weight(.medium))
                    Text("Command + Shift + Space")
                        .foregroundStyle(.secondary)
                }
            }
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

    private func settingsCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)

            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
    }
}
