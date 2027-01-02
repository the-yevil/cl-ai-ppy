import AppKit
import LauncherCore
import SwiftUI
import UtilitiesKit

struct WindowManagerView: View {
    @ObservedObject var windowManager: WindowManagerService
    let defaultTargetApp: NSRunningApplication?
    let onApplyPreset: (WindowLayoutPreset, pid_t?) -> Void
    let onBack: () -> Void

    @State private var targets: [WindowTargetInfo] = []
    @State private var selectedTargetPID: pid_t?

    private let gapChoices: [CGFloat] = [0, 6, 10, 14]

    private var activeTargetLabel: String {
        if let pid = selectedTargetPID,
           let match = targets.first(where: { $0.pid == pid }) {
            if let title = match.windowTitle, !title.isEmpty {
                let shortTitle = title.count > 26 ? String(title.prefix(26)) + "…" : title
                return "\(match.appName) — \(shortTitle)"
            }
            return match.appName
        }
        return defaultTargetApp?.localizedName ?? "Active Window"
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            controlsBar
            Divider()

            if !windowManager.hasAccessibilityPermission {
                accessibilityBanner
                Divider()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(WindowPresetCategory.allCases) { category in
                        categorySection(category)
                    }
                }
                .padding(12)
            }

            if let status = windowManager.lastStatusMessage, !status.isEmpty {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.green)
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            refreshTargets()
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
            .help("Back (Esc)")

            Spacer()

            HStack(spacing: 5) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.teal)
                Text("Window Manager")
                    .font(.system(size: 12.5, weight: .semibold))
            }

            Spacer()

            Menu {
                if targets.isEmpty {
                    Text("No open app windows")
                } else {
                    ForEach(targets) { target in
                        Button {
                            selectedTargetPID = target.pid
                        } label: {
                            if let title = target.windowTitle, !title.isEmpty {
                                Text("\(target.appName) — \(title)")
                            } else {
                                Text(target.appName)
                            }
                        }
                    }
                }
                Divider()
                Button("Refresh Open Windows") {
                    refreshTargets()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 10.5))
                    Text(activeTargetLabel)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Controls

    private var controlsBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Toggle(
                    "Global ⌃⌥ Shortcuts",
                    isOn: Binding(
                        get: { windowManager.globalShortcutsEnabled },
                        set: { windowManager.setGlobalShortcutsEnabled($0) }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11, weight: .medium))
            }

            Spacer()

            HStack(spacing: 6) {
                Text("Gap")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Picker(
                    "Gap",
                    selection: Binding(
                        get: { windowManager.windowGap },
                        set: { windowManager.setWindowGap($0) }
                    )
                ) {
                    ForEach(gapChoices, id: \.self) { gap in
                        Text("\(Int(gap))px").tag(gap)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 170)
            }

            Button {
                onApplyPreset(.restore, selectedTargetPID)
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(!windowManager.canRestore)
            .help("Restore window's previous frame (⌃⌥⌫)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
            Text("Accessibility access is required to move and resize other apps' windows.")
                .font(.system(size: 11))
                .foregroundStyle(.primary)
            Spacer()
            Button("Grant Access…") {
                windowManager.requestAccessibilityPermission()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
    }

    // MARK: - Preset Categories

    private func categorySection(_ category: WindowPresetCategory) -> some View {
        let presets = WindowLayoutPreset.allCases.filter { $0.category == category }
        let columnCount = min(presets.count, category == .thirds ? 5 : 4)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: max(2, columnCount))

        return VStack(alignment: .leading, spacing: 6) {
            Text(category.rawValue.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(presets) { preset in
                    WindowPresetTile(preset: preset) {
                        onApplyPreset(preset, selectedTargetPID)
                    }
                }
            }
        }
    }

    private func refreshTargets() {
        windowManager.refreshAccessibilityPermission()
        targets = windowManager.runningWindowTargets()
        if let defaultPID = defaultTargetApp?.processIdentifier,
           targets.contains(where: { $0.pid == defaultPID }) {
            selectedTargetPID = defaultPID
        } else if selectedTargetPID == nil {
            selectedTargetPID = targets.first?.pid
        }
    }
}

private struct WindowPresetTile: View {
    let preset: WindowLayoutPreset
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                wireframePreview
                    .frame(height: 36)

                VStack(spacing: 2) {
                    Text(preset.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !preset.shortcutDisplay.isEmpty {
                        Text(preset.shortcutDisplay)
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                isHovered ? Color.teal.opacity(0.14) : Color.primary.opacity(0.045),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isHovered ? Color.teal.opacity(0.45) : Color.primary.opacity(0.08),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(preset.subtitle) (\(preset.shortcutDisplay))")
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var wireframePreview: some View {
        GeometryReader { geo in
            let rect = preset.previewNormalizedRect
            ZStack(alignment: .topLeading) {
                // Monitor bezel
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.primary.opacity(0.18), lineWidth: 0.75)
                    )

                // Active snap zone
                if preset == .nextDisplay || preset == .previousDisplay {
                    HStack(spacing: 4) {
                        Image(systemName: preset == .nextDisplay ? "arrow.right.square.fill" : "arrow.left.square.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(isHovered ? Color.teal : Color.accentColor)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if preset == .restore {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(isHovered ? Color.teal : Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let inset: CGFloat = 2
                    let innerW = max(6, geo.size.width - inset * 2)
                    let innerH = max(6, geo.size.height - inset * 2)
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill((isHovered ? Color.teal : Color.accentColor).opacity(0.75))
                        .frame(
                            width: max(6, innerW * rect.width),
                            height: max(6, innerH * rect.height)
                        )
                        .offset(
                            x: inset + innerW * rect.minX,
                            y: inset + innerH * rect.minY
                        )
                }
            }
        }
        .frame(width: 56)
    }
}
