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
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
    }
}
