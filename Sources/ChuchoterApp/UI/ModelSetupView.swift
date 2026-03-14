import SwiftUI

struct ModelSetupView: View {
    @ObservedObject var coordinator: TranscriptionCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose a Whisper model")
                .font(.title2.weight(.semibold))

            Text("Models are stored under ~/Library/Application Support/Chuchoter/models and never leave this Mac.")
                .foregroundStyle(.secondary)

            ForEach(coordinator.modelStates) { state in
                ModelPresetCard(state: state) {
                    handleAction(for: state)
                }
            }

            if let progress = coordinator.downloadProgress {
                DownloadProgressCard(progress: progress)
            }

            if let banner = coordinator.activeBannerState {
                TranscriptionBannerView(state: banner) { action in
                    coordinator.performBannerAction(action)
                }
            }

            HStack {
                Button("Open Models Folder") {
                    coordinator.openModelsDirectory()
                }

                Spacer()

                Button("Dismiss") {
                    coordinator.showingModelSetup = false
                }
                .disabled(coordinator.needsModelSetup)
            }
        }
        .padding(24)
    }

    private func handleAction(for state: ManagedModelState) {
        switch state.action {
        case .download:
            coordinator.downloadAndActivateModel(state.preset)
        case .useModel:
            coordinator.activateModel(state.preset)
        case .downloading, .selected:
            break
        }
    }
}

private struct ModelPresetCard: View {
    let state: ManagedModelState
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.preset.title)
                    .font(.headline)

                Text("\(state.preset.subtitle) • \(state.preset.approximateSizeDescription)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(state.action.title, action: action)
                .disabled(state.action == .downloading || state.action == .selected)
        }
        .padding(14)
        .background(
            state.isSelected ? Color.accentColor.opacity(0.12) : Color(NSColor.controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 14)
        )
    }
}

private struct DownloadProgressCard: View {
    let progress: ModelDownloadProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Downloading \(progress.preset?.title ?? progress.modelIdentifier)")
                .font(.subheadline.weight(.semibold))
            ProgressView(value: progress.fractionCompleted)
            Text(String(format: "%.1f MB / %.1f MB", progress.downloadedMegabytes, progress.totalMegabytes))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
