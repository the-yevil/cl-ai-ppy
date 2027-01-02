import AppKit
import ApplicationServices
import MemoryKit
import SwiftUI

struct AmbientSettingsView: View {
    @ObservedObject var coordinator: AmbientAssistantCoordinator
    @ObservedObject var voiceListener: AmbientVoiceListener
    @ObservedObject var typingObserver: AmbientTypingObserver
    @ObservedObject var memoryManager: MemoryManager

    let onOpenTodos: () -> Void
    let onBack: () -> Void

    @State private var statusBanner: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    masterStatusCard
                    sensorsCard
                    interruptionPostureCard
                    digestsAndPrivacyCard
                }
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

            Spacer()

            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Always-On Quiet Assistant")
                    .font(.system(size: 12.5, weight: .semibold))
            }

            Spacer()

            Button("Todos (\(memoryManager.openTodoCount))", action: onOpenTodos)
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Master Status & Quick Pause

    private var masterStatusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 7) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    Text(statusHeadline)
                        .font(.system(size: 12.5, weight: .semibold))
                }

                Spacer()

                Toggle(
                    "",
                    isOn: Binding(
                        get: { coordinator.config.isEnabled },
                        set: { enabled in
                            var cfg = coordinator.config
                            cfg.isEnabled = enabled
                            coordinator.updateConfig(cfg)
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Text("Synthesizes commitments & deadlines from your workspace, allowlisted compose boxes, and calls — 100% locally, interrupting only when idle.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                if coordinator.isPaused {
                    Button("Resume Now") {
                        coordinator.resumeFromPause()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                } else {
                    Button("Pause 15m") {
                        coordinator.pause(for: 15 * 60)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("Pause 1h") {
                        coordinator.pause(for: 60 * 60)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button(voiceListener.isMuted ? "Unmute Mic (⌘⇧M)" : "Mute Mic (⌘⇧M)") {
                    voiceListener.toggleMute()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Spacer()

                Button(coordinator.isSynthesizing ? "Synthesizing…" : "Synthesize Now") {
                    Task {
                        let res = await coordinator.flushAndSynthesizeNow()
                        statusBanner = res.items.isEmpty
                            ? "Queue flushed (\(coordinator.pendingCandidateCount) pending)"
                            : "Extracted \(res.items.count) action \(res.items.count == 1 ? "item" : "items")!"
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(coordinator.isSynthesizing)
            }

            if let statusBanner {
                Text(statusBanner)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.green)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
    }

    private var statusDotColor: Color {
        if !coordinator.config.isEnabled || coordinator.isPaused { return .secondary }
        if voiceListener.isMicTapActive { return .orange }
        return .green
    }

    private var statusHeadline: String {
        if !coordinator.config.isEnabled { return "Assistant Off" }
        if let until = coordinator.pausedUntil, until > Date() {
            let fmt = DateFormatter()
            fmt.timeStyle = .short
            return "Paused until \(fmt.string(from: until))"
        }
        if let meeting = voiceListener.activeMeetingApp {
            return voiceListener.isMicTapActive ? "Capturing \(meeting) Call" : "\(meeting) Call Detected"
        }
        if voiceListener.isMicTapActive {
            return "Armed + Desk Mic Listening"
        }
        return "Armed Quietly (Zero Idle Mic)"
    }

    // MARK: - Modular Sensors

    private var sensorsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Ambient Sensors (100% On-Device)")

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Workspace Signals (Clipboard & Capture OCR)")
                            .font(.system(size: 12, weight: .medium))
                        Text("Finds deadlines & tasks inside copied text and newly captured screenshots/GIFs")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { coordinator.config.workspaceSignalsEnabled },
                            set: { val in
                                var cfg = coordinator.config
                                cfg.workspaceSignalsEnabled = val
                                coordinator.updateConfig(cfg)
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text("Smart Typing Context (Allowlisted Apps)")
                                .font(.system(size: 12, weight: .medium))
                            if let app = typingObserver.activeObservedAppName {
                                Text("· \(app)")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.green)
                            }
                        }
                        Text("Reads compose fields on pause/send in Slack, Mail, Messages, Notes, Notion, Linear & browsers — never password fields or terminals")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { coordinator.config.typingEnabled },
                            set: { val in
                                var cfg = coordinator.config
                                cfg.typingEnabled = val
                                coordinator.updateConfig(cfg)
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                if coordinator.config.typingEnabled && !AXIsProcessTrusted() {
                    HStack {
                        Text("Accessibility access is required to read compose fields.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Grant Accessibility…") {
                            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                            _ = AXIsProcessTrustedWithOptions(opts)
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 10.5, weight: .semibold))
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Voice & Meeting Listener")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Picker(
                            "",
                            selection: Binding(
                                get: { coordinator.config.voiceMode },
                                set: { mode in
                                    var cfg = coordinator.config
                                    cfg.voiceMode = mode
                                    coordinator.updateConfig(cfg)
                                }
                            )
                        ) {
                            ForEach(AmbientVoiceMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 215)
                    }

                    Text(coordinator.config.voiceMode.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    if coordinator.config.voiceMode != .off {
                        HStack {
                            Text("Auto-capture when Zoom / Meet / Teams / Huddle call starts")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { coordinator.config.autoEngageOnMeeting },
                                    set: { val in
                                        var cfg = coordinator.config
                                        cfg.autoEngageOnMeeting = val
                                        coordinator.updateConfig(cfg)
                                    }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        }
                    }

                    if let voiceStatus = voiceListener.statusMessage {
                        Text(voiceStatus)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - Interruption Posture

    private var interruptionPostureCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Interruption Budget (Focus-Aware)")

            VStack(alignment: .leading, spacing: 8) {
                Picker(
                    "Posture",
                    selection: Binding(
                        get: { coordinator.config.interruptionPosture },
                        set: { posture in
                            var cfg = coordinator.config
                            cfg.interruptionPosture = posture
                            coordinator.updateConfig(cfg)
                        }
                    )
                ) {
                    ForEach(AmbientInterruptionPosture.allCases) { posture in
                        Text(posture.displayName).tag(posture)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(coordinator.config.interruptionPosture.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Daily 5:00 PM Wrap-Up Digest")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("Summarizes open commitments & items waiting on others")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Generate Digest") {
                        let d = coordinator.generateDailyDigest()
                        statusBanner = "\(d.title): \(d.summary)"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { coordinator.config.dailyDigestEnabled },
                            set: { val in
                                var cfg = coordinator.config
                                cfg.dailyDigestEnabled = val
                                coordinator.updateConfig(cfg)
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - Digests & Live Privacy Audit

    private var digestsAndPrivacyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Privacy Audit & Recent Digests")

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                    Text("0 raw keystrokes stored · \(coordinator.totalEphemeralItemsInRAM) ephemeral RAM items · \(coordinator.droppedNoiseCount) noise dropped · \(coordinator.blockedSecretCount) secrets blocked")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Wipe RAM") {
                        coordinator.clearAllEphemeralRAM()
                        statusBanner = "Ephemeral RAM buffers zeroed."
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if !coordinator.recentDigests.isEmpty {
                    Divider()
                    ForEach(coordinator.recentDigests.prefix(4)) { digest in
                        Button(action: onOpenTodos) {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(digest.title)
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(digest.summary)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(6)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}
