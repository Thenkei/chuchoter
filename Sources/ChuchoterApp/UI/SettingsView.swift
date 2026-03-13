import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var coordinator: TranscriptionCoordinator

    var body: some View {
        Form {
            Section("Transcription") {
                Picker("Language", selection: $settings.languageSelection) {
                    ForEach(LanguageSelection.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Chunk duration")
                        Spacer()
                        Text("\(Int(settings.chunkDurationSeconds)) s")
                            .foregroundStyle(.secondary)
                    }

                    Slider(value: $settings.chunkDurationSeconds, in: 5...30, step: 1)

                    Text("Longer chunks improve context but increase latency.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Silence threshold")
                        Spacer()
                        Text(String(format: "%.3f", settings.silenceThreshold))
                            .foregroundStyle(.secondary)
                    }

                    Slider(value: $settings.silenceThreshold, in: 0.001...0.05, step: 0.001)
                }
            }

            Section("Model") {
                Picker("Selected model", selection: $settings.selectedModelIdentifier) {
                    ForEach(ModelPreset.allCases) { preset in
                        Text("\(preset.title) (\(preset.approximateSizeDescription))").tag(preset.rawValue)
                    }
                }

                HStack {
                    Button("Reload Model") {
                        coordinator.reloadModel()
                    }

                    Button("Open Models Folder") {
                        coordinator.openModelsDirectory()
                    }
                }
            }

            Section("Behavior") {
                Toggle("Auto-paste at cursor when hotkey recording stops", isOn: $settings.injectAtCursor)
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
            }
        }
        .padding(16)
        .onChange(of: settings.selectedModelIdentifier) { _, _ in
            coordinator.reloadModel()
        }
    }
}
