import AppKit
import SwiftUI

struct SessionHUDView: View {
    let state: SessionHUDState
    let icon: NSImage

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(state.phase.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(state.elapsedText)
                    .font(.system(.subheadline, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Circle()
                .fill(state.phase == .recording ? Color.red : Color.accentColor)
                .frame(width: 10, height: 10)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
    }
}

struct ToastHUDView: View {
    let feedback: HUDFeedback

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: feedback.symbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 18, height: 18)

            Text(feedback.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var iconColor: Color {
        switch feedback.tone {
        case .success:
            return Color.green
        case .neutral:
            return Color.secondary
        case .warning:
            return Color.orange
        }
    }
}
