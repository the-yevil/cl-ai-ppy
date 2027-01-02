import AppKit
import CaptureKit
import clAIppyCore
import LauncherCore
import MemoryKit
import SwiftUI

/// Menu bar hub popover shown when clicking the paperclip icon in the top-right menu bar.
/// Gives immediate discoverability for every cl(AI)ppy capability alongside quick recent access.
struct MenuBarHubView: View {
    enum RecentTab: String, CaseIterable, Identifiable {
        case clips = "Recent Clips"
        case todos = "Todos"
        case captures = "Captures"
        var id: String { rawValue }
    }

    @ObservedObject var clipboardManager: ClipboardManager
    @ObservedObject var captureManager: CaptureManager
    @ObservedObject var memoryManager: MemoryManager
    @ObservedObject var ambientCoordinator: AmbientAssistantCoordinator
    @ObservedObject var agentServerManager: AgentServerManager

    let onOpenLauncher: (String) -> Void
    let onOpenRoute: (PaletteRoute) -> Void
    let onCaptureArea: () -> Void
    let onToggleGIF: () -> Void
    let onSelectClip: (ClipboardItem) -> Void
    let onQuit: () -> Void

    @State private var recentTab: RecentTab = .clips

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        VStack(spacing: 0) {
            topLauncherHeader
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    capabilitiesGrid
                    quickUtilitiesStrip
                    Divider()
                    recentActivitySection
                }
                .padding(12)
            }

            Divider()
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Top Launcher Header

    private var topLauncherHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "paperclip.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text("cl(AI)ppy")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Local-first Mac utility suite · Zero cloud")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if captureManager.isRecordingGIF {
                    Button(action: onToggleGIF) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 6, height: 6)
                            Text("Stop \(Int(captureManager.recordingElapsedSeconds))s")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.red, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if ambientCoordinator.config.isEnabled {
                    Button {
                        onOpenRoute(.ambientAssistant)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(ambientCoordinator.isPaused ? Color.secondary : (ambientCoordinator.voiceListener.isMicTapActive ? Color.orange : Color.green))
                                .frame(width: 6, height: 6)
                            Text(ambientCoordinator.isPaused ? "Paused" : (ambientCoordinator.voiceListener.isMicTapActive ? "Mic Active" : "Quiet On"))
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Always-On Quiet Assistant controls")
                } else if agentServerManager.isRunning {
                    Button {
                        onOpenRoute(.vault(initialTab: "server"))
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("MCP On")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Clickable launcher bar
            Button {
                onOpenLauncher("")
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Search apps, math, clips, memory, scripts…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("⌥Space")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - 2x3 Feature Cards

    private var capabilitiesGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("WORKSPACE TOOLS")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: columns, spacing: 8) {
                FeatureTileButton(
                    icon: "doc.on.clipboard.fill",
                    tint: .blue,
                    title: "Clipboard",
                    subtitle: clipboardTileSubtitle,
                    shortcut: "⌘⇧V",
                    action: { onOpenRoute(.clipboardHistory) }
                )

                FeatureTileButton(
                    icon: captureManager.isRecordingGIF ? "stop.circle.fill" : "record.circle",
                    tint: .pink,
                    title: captureManager.isRecordingGIF ? "Stop GIF" : "Record GIF",
                    subtitle: captureManager.isRecordingGIF ? "Save recording" : "Area capture + OCR",
                    shortcut: "⌘⇧G",
                    isHighlighted: captureManager.isRecordingGIF,
                    action: onToggleGIF
                )

                FeatureTileButton(
                    icon: "camera.viewfinder",
                    tint: .indigo,
                    title: "Screenshot",
                    subtitle: "Drag area, auto-OCR",
                    shortcut: "Shot",
                    action: onCaptureArea
                )

                FeatureTileButton(
                    icon: "photo.stack.fill",
                    tint: .purple,
                    title: "Visual Memory",
                    subtitle: captureManager.assets.isEmpty
                        ? "Semantic image search"
                        : "\(captureManager.assets.count) indexed \(captureManager.assets.count == 1 ? "capture" : "captures")",
                    shortcut: "OCR",
                    action: { onOpenRoute(.visualMemory(selectedAssetID: nil)) }
                )

                FeatureTileButton(
                    icon: "waveform.circle.fill",
                    tint: .orange,
                    title: "Brain-Dump",
                    subtitle: "Voice / text → LLM todos",
                    shortcut: "⌘⇧T",
                    action: { onOpenRoute(.brainDump) }
                )

                FeatureTileButton(
                    icon: "checklist",
                    tint: .green,
                    title: "Todos Inbox",
                    subtitle: todoTileSubtitle,
                    shortcut: memoryManager.openTodoCount > 0 ? "\(memoryManager.openTodoCount)" : "Tasks",
                    action: { onOpenRoute(.todosInbox) }
                )

                FeatureTileButton(
                    icon: "macwindow.on.rectangle",
                    tint: .teal,
                    title: "Window Manager",
                    subtitle: "Halves, quarters, thirds",
                    shortcut: "⌃⌥←→",
                    action: { onOpenRoute(.windowManager) }
                )

                FeatureTileButton(
                    icon: "network",
                    tint: .cyan,
                    title: "Agent MCP",
                    subtitle: agentServerManager.isRunning
                        ? "\(clipboardManager.history.count) clips · \(agentServerManager.totalMCPToolCount) tools"
                        : "Expose clipboard to AI",
                    shortcut: agentServerManager.isRunning ? "ON" : "MCP",
                    action: { onOpenRoute(.vault(initialTab: "server")) }
                )
            }
        }
    }

    private var clipboardTileSubtitle: String {
        let count = clipboardManager.history.count
        if !clipboardManager.queue.isEmpty {
            return "\(count) clips · \(clipboardManager.queue.count) queued"
        }
        return count == 0 ? "History, Diff & Shield" : "\(count) \(count == 1 ? "clip" : "clips") saved"
    }

    private var todoTileSubtitle: String {
        let suggested = memoryManager.suggestedTodos.count
        let active = memoryManager.activeTodos.count
        if suggested > 0 {
            return "\(suggested) suggested · \(active) active"
        }
        if active > 0 {
            return "\(active) active · Reminders"
        }
        return "Auto-extracted & Reminders"
    }

    // MARK: - Quick Utilities Strip

    private var quickUtilitiesStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("MORE UTILITIES")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    utilityChip(icon: "sparkles", label: "Quiet Assistant") {
                        onOpenRoute(.ambientAssistant)
                    }
                    utilityChip(icon: "square.grid.2x2", label: "Apps") {
                        onOpenLauncher("")
                    }
                    utilityChip(icon: "function", label: "Calc & Units") {
                        onOpenLauncher("15% of 240")
                    }
                    utilityChip(icon: "macwindow.on.rectangle", label: "Window Manager") {
                        onOpenRoute(.windowManager)
                    }
                    utilityChip(icon: "terminal", label: "Scripts") {
                        onOpenLauncher("script")
                    }
                    utilityChip(icon: "key.fill", label: "Secret Vault") {
                        onOpenRoute(.vault(initialTab: "vault"))
                    }
                    utilityChip(icon: "network", label: "MCP Server") {
                        onOpenRoute(.vault(initialTab: "server"))
                    }
                }
            }
        }
    }

    private func utilityChip(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.055), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Recent Activity

    private var recentActivitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("", selection: $recentTab) {
                    ForEach(RecentTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                Spacer(minLength: 6)

                Button(recentTab == .clips ? "All →" : (recentTab == .todos ? "Inbox →" : "Gallery →")) {
                    switch recentTab {
                    case .clips: onOpenRoute(.clipboardHistory)
                    case .todos: onOpenRoute(.todosInbox)
                    case .captures: onOpenRoute(.visualMemory(selectedAssetID: nil))
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }

            switch recentTab {
            case .clips:
                recentClipsList
            case .todos:
                recentTodosList
            case .captures:
                recentCapturesList
            }
        }
    }

    @ViewBuilder
    private var recentClipsList: some View {
        let clips = Array(clipboardManager.history.prefix(4))
        if clips.isEmpty {
            compactEmptyRow("Copy text, images, or files — they'll appear here immediately.")
        } else {
            VStack(spacing: 3) {
                ForEach(clips) { clip in
                    Button {
                        onSelectClip(clip)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: clip.isSecret ? "lock.shield.fill" : "doc.plaintext")
                                .font(.system(size: 11))
                                .foregroundStyle(clip.isSecret ? Color.orange : Color.secondary)
                                .frame(width: 16)
                            Text(clip.safePreviewTitle)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let app = clip.sourceAppName {
                                Text(app)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var recentTodosList: some View {
        let open = Array((memoryManager.suggestedTodos + memoryManager.activeTodos).prefix(4))
        if open.isEmpty {
            compactEmptyRow("No open tasks. Press ⌘⇧T to voice-dump thoughts and extract todos.")
        } else {
            VStack(spacing: 3) {
                ForEach(open) { todo in
                    HStack(spacing: 8) {
                        Button {
                            if todo.status == .suggested {
                                memoryManager.acceptSuggestedTodo(todo)
                            } else {
                                memoryManager.toggleComplete(todo)
                            }
                        } label: {
                            Image(systemName: todo.status == .suggested ? "circle.dashed" : "circle")
                                .font(.system(size: 12.5))
                                .foregroundStyle(todo.status == .suggested ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)

                        Text(todo.title)
                            .font(.system(size: 11.5))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if let due = todo.dueHint {
                            Text(due)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.orange)
                        } else if todo.status == .suggested {
                            Text("Suggested")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }

    @ViewBuilder
    private var recentCapturesList: some View {
        let captures = Array(captureManager.assets.prefix(3))
        if captures.isEmpty {
            compactEmptyRow("No screenshots or GIFs yet. Use Screenshot or Record GIF (⌘⇧G) above.")
        } else {
            VStack(spacing: 3) {
                ForEach(captures) { asset in
                    Button {
                        onOpenRoute(.visualMemory(selectedAssetID: asset.id))
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: asset.kind == .gif ? "record.circle" : "photo")
                                .font(.system(size: 11.5))
                                .foregroundStyle(asset.kind == .gif ? Color.pink : Color.purple)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(asset.label)
                                    .font(.system(size: 11.5))
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    Text(asset.relativeCreatedAt)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                    if !asset.tags.isEmpty {
                                        Text("· " + asset.tags.prefix(2).map { "#\($0)" }.joined(separator: " "))
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 4)
                            Text(asset.kind == .gif ? "GIF" : "PNG")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func compactEmptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 10) {
            Text("⌥Space Launcher · ⌘K Actions")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                onOpenRoute(.settings)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11))
                    Text("Settings")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")

            Text("·")
                .foregroundStyle(.tertiary)

            Button("Quit", action: onQuit)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .help("Quit cl(AI)ppy (⌘Q)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct FeatureTileButton: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let shortcut: String
    var isHighlighted: Bool = false
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isHighlighted ? Color.white : tint)

                    Spacer()

                    Text(shortcut)
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(isHighlighted ? Color.white.opacity(0.9) : Color.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            isHighlighted ? Color.white.opacity(0.22) : Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 4)
                        )
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isHighlighted ? Color.white : Color.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(isHighlighted ? Color.white.opacity(0.85) : Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isHighlighted
                    ? Color.red
                    : (isHovered ? tint.opacity(0.12) : Color.primary.opacity(0.045)),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(
                        isHighlighted
                            ? Color.red.opacity(0.8)
                            : (isHovered ? tint.opacity(0.35) : Color.primary.opacity(0.07)),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
