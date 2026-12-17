import clAIppyCore
import SwiftUI

struct AITransformRequest: Equatable {
    let item: ClipboardItem
    let preset: AITransformPreset
}

struct AITransformView: View {
    let item: ClipboardItem
    @State var selectedPreset: AITransformPreset
    let onBack: () -> Void
    let onCopyText: (String) -> Void

    @State private var outputText: String = ""
    @State private var errorMessage: String?
    @State private var isRunning: Bool = false

    private var sourceText: String {
        if let secretInfo = item.secretInfo {
            return secretInfo.redactedText
        }
        return item.content.textValue ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            presetStrip
            Divider()
            contentArea
            Divider()
            actionBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: selectedPreset) {
            await runTransform()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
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
            .help("Back to history (Esc)")

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.purple)
                Text("On-Device AI")
                    .font(.system(size: 11.5, weight: .semibold))
            }

            Spacer()

            Text("Private · Offline")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Preset Strip

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(AITransformPreset.allCases) { preset in
                    let isActive = preset == selectedPreset
                    Button {
                        selectedPreset = preset
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: preset.systemImage)
                                .font(.system(size: 10))
                            Text(preset.rawValue)
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(isActive ? Color.white : Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            isActive ? Color.accentColor : Color.primary.opacity(0.06),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    // MARK: - Content Area

    private var contentArea: some View {
        Group {
            if isRunning {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Running on-device model…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 24))
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(outputText)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Action Bar

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button("Copy Result") {
                onCopyText(outputText)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(isRunning || outputText.isEmpty)

            Spacer()

            Button("Retry") {
                Task { await runTransform() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .disabled(isRunning)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func runTransform() async {
        isRunning = true
        errorMessage = nil
        outputText = ""
        do {
            let result = try await OnDeviceAITransformer.transform(sourceText, preset: selectedPreset)
            if !Task.isCancelled {
                outputText = result
            }
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
        if !Task.isCancelled {
            isRunning = false
        }
    }
}
