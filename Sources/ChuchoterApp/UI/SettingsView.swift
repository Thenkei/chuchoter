import SwiftUI

private enum SettingsRanges {
    static let minimumChunkDuration = 1.0
    static let maximumChunkDuration = 30.0
}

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
                }
            }
        }
        .padding(24)
        .background(Color(NSColor.windowBackgroundColor))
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
}
