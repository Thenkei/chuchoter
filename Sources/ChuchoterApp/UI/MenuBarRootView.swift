import SwiftUI

struct MenuBarRootView: View {
    @ObservedObject var coordinator: TranscriptionCoordinator
    @State private var showingSettings = false
    @State private var showingHistory = true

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

            if let banner = coordinator.activeBannerState {
                TranscriptionBannerView(state: banner) { action in
                    coordinator.performBannerAction(action)
                }
            }

            if !coordinator.microphoneAuthorized && !coordinator.microphonePermissionRequiresSettings {
                PermissionBanner(
                    title: "Microphone permission is required for recording and transcription",
                    actionTitle: "Grant Access"
                ) {
                    Task {
                        await coordinator.requestMicrophoneAccess()
                    }
                }
            }

            if coordinator.appSettings.injectAtCursor && !coordinator.accessibilityAuthorized {
                PermissionBanner(
                    title: "Accessibility access is only required for auto-paste at the cursor",
                    actionTitle: "Open Settings"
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
                VStack(alignment: .leading, spacing: 14) {
                    Text(coordinator.transcript.isEmpty ? "Transcript will appear here." : coordinator.transcript)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    DisclosureGroup("Recent transcripts", isExpanded: $showingHistory) {
                        if coordinator.recentHistory.isEmpty {
                            Text("No recent transcripts yet.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(coordinator.recentHistory) { record in
                                    HStack(alignment: .top, spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.secondary)
                                            Text(record.previewText)
                                                .font(.footnote)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }

                                        Button("Copy") {
                                            coordinator.copyHistoryRecord(record)
                                        }
                                        .controlSize(.small)
                                    }
                                    .padding(.vertical, 4)
                                }

                                HStack {
                                    Spacer()
                                    Button("Clear History", role: .destructive) {
                                        coordinator.clearHistory()
                                    }
                                    .controlSize(.small)
                                }
                            }
                            .padding(.top, 6)
                        }
                    }
                    .font(.subheadline.weight(.medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))

            Spacer(minLength: 0)

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hotkey: \(coordinator.recordHotKeyDisplayString)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Text("Input Monitoring is not required for the current global hotkey implementation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if coordinator.isInferencing {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Divider()

            HStack {
                Spacer()

                Button("Quit Chuchoter", role: .destructive) {
                    coordinator.requestQuit()
                }
            }
        }
        .padding(16)
        .sheet(isPresented: $coordinator.showingModelSetup) {
            ModelSetupView(coordinator: coordinator)
                .frame(width: 520, height: 360)
        }
        .onAppear {
            coordinator.onAppear()
        }
        .alert("Quit Chuchoter?", isPresented: $coordinator.showingQuitConfirmation) {
            Button("Cancel", role: .cancel) {
                coordinator.cancelQuit()
            }

            Button("Quit", role: .destructive) {
                coordinator.confirmQuit()
            }
        } message: {
            Text("A recording or transcription is still in progress. Quitting now will discard the current session.")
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

struct PermissionBanner: View {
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
