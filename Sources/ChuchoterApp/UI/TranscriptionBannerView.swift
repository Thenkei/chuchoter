import SwiftUI

struct TranscriptionBannerView: View {
    let state: TranscriptionBannerState
    let actionHandler: (TranscriptionBannerAction) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: state.tone == .error ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(state.tone == .error ? Color.red : Color.orange)

            VStack(alignment: .leading, spacing: 4) {
                Text(state.title)
                    .font(.subheadline.weight(.semibold))

                Text(state.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if let action = state.action {
                Button(action.title) {
                    actionHandler(action.kind)
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 12))
    }

    private var backgroundColor: Color {
        switch state.tone {
        case .warning:
            return Color.orange.opacity(0.12)
        case .error:
            return Color.red.opacity(0.08)
        }
    }
}
