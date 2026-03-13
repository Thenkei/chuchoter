import SwiftUI

struct ModelSetupView: View {
    @ObservedObject var coordinator: TranscriptionCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Download a Whisper model")
                .font(.title2.weight(.semibold))

            Text("Models are stored under ~/Library/Application Support/Chuchoter/models and never leave this Mac.")
                .foregroundStyle(.secondary)

            ForEach(ModelPreset.allCases) { preset in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(preset.title)
                            .font(.headline)
                        Text("\(preset.subtitle) • \(preset.approximateSizeDescription)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Download") {
                        coordinator.downloadModel(preset)
                    }
                }
                .padding(14)
                .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            }

            if let error = coordinator.lastErrorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Open Models Folder") {
                    coordinator.openModelsDirectory()
                }

                Spacer()

                Button("Dismiss") {
                    coordinator.showingModelSetup = false
                }
                .disabled(!coordinator.isModelReady)
            }
        }
        .padding(24)
    }
}
