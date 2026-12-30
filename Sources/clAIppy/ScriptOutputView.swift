import SwiftUI
import UtilitiesKit

struct ScriptOutputView: View {
    let title: String
    @State var output: String
    @State var exitCode: Int32
    let scriptPath: String

    let onBack: () -> Void
    let onCopyOutput: (String) -> Void

    @State private var isRerunning: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Back (Esc)")

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(exitCode == 0 ? "OK" : "Exit \(exitCode)")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(exitCode == 0 ? Color.green : Color.red)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            (exitCode == 0 ? Color.green : Color.red).opacity(0.14),
                            in: Capsule()
                        )
                }

                Spacer()

                Button {
                    rerun()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .disabled(isRerunning)
                .help("Re-run script")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider()

            ScrollView {
                Text(output)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                Text((scriptPath as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button("Copy Output") {
                    onCopyOutput(output)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func rerun() {
        isRerunning = true
        let url = URL(fileURLWithPath: scriptPath)
        Task {
            let result = await ScriptCommandProvider.runScript(at: url)
            await MainActor.run {
                output = result.combinedOutput.isEmpty ? "(no output)" : result.combinedOutput
                exitCode = result.exitCode
                isRerunning = false
            }
        }
    }
}
