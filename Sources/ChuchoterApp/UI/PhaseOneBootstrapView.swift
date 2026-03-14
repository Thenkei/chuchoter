import SwiftUI

struct PhaseOneBootstrapView: View {
    @ObservedObject var controller: PhaseOneSmokeTestController

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Chuchoter Phase 1")
                .font(.largeTitle.weight(.semibold))

            Text("This launch path validates the Phase 1 contract: initialize whisper, load bundled jfk.wav, run static inference, and print the result to the Xcode console.")
                .foregroundStyle(.secondary)

            GroupBox("Status") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(controller.status.title)
                        .font(.headline)

                    if !controller.modelPath.isEmpty {
                        LabeledContent("Model", value: controller.modelPath)
                    }

                    if !controller.samplePath.isEmpty {
                        LabeledContent("Sample", value: controller.samplePath)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("Transcript") {
                ScrollView {
                    Text(controller.transcript.isEmpty ? "Transcript output will appear here and in the Xcode console." : controller.transcript)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack {
                Button("Run Again") {
                    controller.rerun()
                }

                Spacer()
            }
        }
        .padding(24)
    }
}
