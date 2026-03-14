import SwiftUI

struct MenuBarRootView: View {
    @ObservedObject var coordinator: TranscriptionCoordinator
    @State private var showingSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                RecordButton(
                    isRecording: coordinator.isRecording,
                    isDisabled: coordinator.recordingState == .transcribing
                ) {
                    coordinator.toggleRecording()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(titleLine)
                        .font(.headline)

                    Text(statusLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    coordinator.copyTranscript()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }

                Button {
                    coordinator.clearTranscript()
                } label: {
                    Label("Clear", systemImage: "trash")
                }

                Button {
                    showingSettings.toggle()
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .popover(isPresented: $showingSettings, arrowEdge: .top) {
                    SettingsView(settings: coordinator.appSettings, coordinator: coordinator)
                        .frame(width: 780, height: 560)
                }
            }

            if let error = coordinator.lastErrorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }

            if !coordinator.permissions.microphoneAuthorized {
                PermissionBanner(
                    title: "Microphone permission is required",
                    actionTitle: "Grant Access"
                ) {
                    Task {
                        _ = await coordinator.permissions.requestMicrophoneAccess()
                    }
                }
            }

            if coordinator.appSettings.injectAtCursor && !coordinator.permissions.accessibilityAuthorized {
                PermissionBanner(
                    title: "Accessibility permission is required for auto-paste",
                    actionTitle: "Open Prompt"
                ) {
                    coordinator.requestAccessibilityPrompt()
                }
            }

            if let progress = coordinator.downloadProgress {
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

            ScrollView {
                Text(coordinator.transcript.isEmpty ? "Transcript will appear here." : coordinator.transcript)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))

            Spacer(minLength: 0)

            HStack {
                Text("Hotkey: Cmd + Shift + Space")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Spacer()

                if coordinator.isInferencing {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .padding(16)
        .sheet(isPresented: $coordinator.showingModelSetup) {
            ModelSetupView(coordinator: coordinator)
                .frame(width: 520, height: 360)
        }
    }

    private var statusLine: String {
        if coordinator.isInferencing {
            return "Transcribing audio chunks"
        }

        if let progress = coordinator.downloadProgress {
            return "Downloading \(progress.preset?.title ?? progress.modelIdentifier)"
        }

        guard let selectedModel = coordinator.selectedModelState else {
            return "Choose a model to begin"
        }

        return "Model: \(selectedModel.preset.title)"
    }

    private var titleLine: String {
        switch coordinator.recordingState {
        case .idle:
            return "Ready"
        case .recording:
            return "Recording…"
        case .transcribing:
            return "Transcribing…"
        }
    }
}

private struct PermissionBanner: View {
    let title: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(.footnote.weight(.medium))
            Spacer()
            Button(actionTitle, action: action)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct RecordButton: View {
    let isRecording: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var animatePulse = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isRecording ? Color.red.opacity(0.22) : Color.gray.opacity(0.18))
                    .frame(width: 54, height: 54)
                    .scaleEffect(isRecording && animatePulse ? 1.15 : 0.95)
                    .animation(
                        isRecording ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default,
                        value: animatePulse
                    )

                Circle()
                    .fill(isRecording ? Color.red : isDisabled ? Color.secondary : Color.accentColor)
                    .frame(width: 20, height: 20)
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.6 : 1)
        .onAppear {
            animatePulse = true
        }
    }
}
