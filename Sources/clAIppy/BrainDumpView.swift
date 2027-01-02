import MemoryKit
import SwiftUI

struct BrainDumpView: View {
    @ObservedObject var memoryManager: MemoryManager
    @ObservedObject var voiceService: VoiceCaptureService

    let onOpenTodos: () -> Void
    let onBack: () -> Void

    @State private var draftText: String = ""
    @State private var lastExtraction: ExtractedThoughts?
    @State private var statusBanner: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            VStack(alignment: .leading, spacing: 10) {
                voiceControlStrip

                TextEditor(text: $draftText)
                    .font(.system(size: 13))
                    .padding(6)
                    .frame(minHeight: 110, maxHeight: 165)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                voiceService.isRecording ? Color.red.opacity(0.6) : Color.primary.opacity(0.12),
                                lineWidth: 1
                            )
                    )
                    .overlay(alignment: .topLeading) {
                        if draftText.isEmpty && !voiceService.isRecording {
                            Text("Speak or type messy thoughts, e.g. \"Remind me to email Alex the Q1 deck by Friday and also fix the dark mode toggle tomorrow\"…")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 10)
                                .allowsHitTesting(false)
                        }
                    }

                HStack(spacing: 8) {
                    if let status = voiceService.statusMessage ?? statusBanner {
                        Text(status)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        processDraft()
                    } label: {
                        HStack(spacing: 5) {
                            if memoryManager.isExtractingThoughts {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text("Organize & Extract Todos")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(
                        draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || memoryManager.isExtractingThoughts
                    )
                    .keyboardShortcut(.return, modifiers: .command)
                }

                if let extraction = lastExtraction {
                    Divider()
                    extractionResultCard(extraction)
                }

                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: voiceService.liveTranscript) { live in
            if voiceService.isRecording && !live.isEmpty {
                draftText = live
            }
        }
        .onDisappear {
            if voiceService.isRecording {
                _ = voiceService.stopRecording()
            }
        }
    }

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
            .help("Back (Esc)")

            Spacer()

            HStack(spacing: 5) {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                Text("Voice & Thought Brain-Dump")
                    .font(.system(size: 12.5, weight: .semibold))
            }

            Spacer()

            Button(action: onOpenTodos) {
                HStack(spacing: 4) {
                    Image(systemName: "checklist")
                        .font(.system(size: 10.5))
                    Text("Todos (\(memoryManager.openTodoCount))")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var voiceControlStrip: some View {
        HStack(spacing: 10) {
            Button {
                toggleVoice()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: voiceService.isRecording ? "stop.circle.fill" : "mic.fill")
                        .font(.system(size: 13))
                    Text(voiceService.isRecording ? "Stop Listening" : "Start Voice Dictation")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(voiceService.isRecording ? .red : .accentColor)
            .controlSize(.small)

            if voiceService.isRecording {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(Color.red.opacity(0.75))
                            .frame(width: max(8, geo.size.width * CGFloat(voiceService.audioLevel)))
                            .animation(.easeOut(duration: 0.08), value: voiceService.audioLevel)
                    }
                }
                .frame(height: 8)
            } else {
                Text("100% local · On-device Speech + Local LLM / Rules")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
    }

    private func extractionResultCard(_ extraction: ExtractedThoughts) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Organized via \(extraction.backendUsed)", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)

                Spacer()

                if !extraction.tags.isEmpty {
                    Text(extraction.tags.map { "#\($0)" }.joined(separator: " "))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            if extraction.todos.isEmpty {
                Text("Saved to Semantic Memory. No explicit action items detected.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ADDED TO SUGGESTED TODOS (\(extraction.todos.count))")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(Array(extraction.todos.enumerated()), id: \.offset) { _, todo in
                        HStack(spacing: 6) {
                            Image(systemName: "circle.dashed")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.accentColor)
                            Text(todo.title)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(2)
                            Spacer()
                            if let due = todo.dueHint {
                                Text(due)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.12), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    private func toggleVoice() {
        if voiceService.isRecording {
            let final = voiceService.stopRecording()
            if !final.isEmpty {
                draftText = final
            }
        } else {
            Task {
                _ = await voiceService.startRecording()
            }
        }
    }

    private func processDraft() {
        if voiceService.isRecording {
            let spoken = voiceService.stopRecording()
            if !spoken.isEmpty { draftText = spoken }
        }
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let kind: MemoryDocumentKind = voiceService.liveTranscript.isEmpty ? .thought : .voiceNote
        Task {
            let result = await memoryManager.captureThought(text, sourceKind: kind)
            lastExtraction = result
            draftText = ""
            statusBanner = "Saved thought & extracted \(result.todos.count) \(result.todos.count == 1 ? "task" : "tasks")"
        }
    }
}
