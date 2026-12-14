import AppKit
import clAIppyCore
import SwiftUI

struct ClipboardPopoverView: View {
    @ObservedObject var clipboardManager: ClipboardManager
    @ObservedObject var secretVaultManager: SecretVaultManager
    @ObservedObject var agentServerManager: AgentServerManager
    @ObservedObject var launchAtLoginManager: LaunchAtLoginManager
    @ObservedObject var directPasteManager: DirectPasteManager
    @ObservedObject var state: PopoverState

    let onSelectItem: (ClipboardItem) -> Void
    let onSelectRedacted: (ClipboardItem) -> Void
    let onKeepSecret: (ClipboardItem) -> Void
    let onDeleteItem: (ClipboardItem) -> Void
    let onPopNextQueue: () -> Void
    let onStartQuickDiff: () -> Void
    let onCopyTransformedText: (String) -> Void
    let onCopyWithoutDismissing: (String) -> Void
    let onCompleteStitch: () -> Void
    let onClearHistory: () -> Void
    let onQuit: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var hoveredItemID: UUID?
    @State private var isQueueExpanded: Bool = false

    private var filteredItems: [ClipboardItem] {
        clipboardManager.filteredHistory(
            matching: state.searchQuery,
            appFilter: state.selectedAppFilter
        )
    }

    private var canQuickDiff: Bool {
        clipboardManager.latestTwoTextItems() != nil
    }

    private var aiAvailability: OnDeviceAIAvailability {
        OnDeviceAITransformer.availability()
    }

    var body: some View {
        Group {
            if let diffPair = state.activeDiff {
                ClipboardDiffView(
                    older: diffPair.older,
                    newer: diffPair.newer,
                    onSwap: { state.activeDiff = diffPair.swapped() },
                    onBack: {
                        state.activeDiff = nil
                        state.focusTrigger = UUID()
                    },
                    onCopyText: onCopyTransformedText
                )
            } else if let aiRequest = state.activeAITransform {
                AITransformView(
                    item: aiRequest.item,
                    selectedPreset: aiRequest.preset,
                    onBack: {
                        state.activeAITransform = nil
                        state.focusTrigger = UUID()
                    },
                    onCopyText: onCopyTransformedText
                )
            } else if state.isShowingIgnoredApps {
                IgnoredAppsView(
                    clipboardManager: clipboardManager,
                    onBack: {
                        state.isShowingIgnoredApps = false
                        state.focusTrigger = UUID()
                    }
                )
            } else if state.isShowingVaultServer {
                VaultAndServerView(
                    secretVault: secretVaultManager,
                    agentServer: agentServerManager,
                    initialTab: state.vaultServerTab,
                    draft: state.vaultDraft,
                    onBack: {
                        state.isShowingVaultServer = false
                        state.vaultDraft = nil
                        state.focusTrigger = UUID()
                    },
                    onCopyText: onCopyWithoutDismissing
                )
            } else if state.isShowingSettings {
                SettingsView(
                    clipboardManager: clipboardManager,
                    launchAtLoginManager: launchAtLoginManager,
                    directPasteManager: directPasteManager,
                    agentServerManager: agentServerManager,
                    onOpenIgnoredApps: {
                        state.isShowingSettings = false
                        state.isShowingIgnoredApps = true
                    },
                    onOpenVaultServer: {
                        state.isShowingSettings = false
                        state.vaultDraft = nil
                        state.vaultServerTab = .server
                        state.isShowingVaultServer = true
                    },
                    onBack: {
                        state.isShowingSettings = false
                        state.focusTrigger = UUID()
                    }
                )
            } else {
                mainHistoryView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var mainHistoryView: some View {
        VStack(spacing: 0) {
            searchHeader
            modeToolbar
            if clipboardManager.sourceAppNames.count >= 2 || state.selectedAppFilter != nil {
                appFilterStrip
            }
            if state.isStitchMode {
                Divider()
                stitchBanner
            }
            if clipboardManager.isQueueModeEnabled || !clipboardManager.queue.isEmpty {
                Divider()
                queueBanner
            }
            if let anchor = state.diffAnchorItem {
                Divider()
                diffAnchorBanner(anchor)
            }
            Divider()
            historyList
            Divider()
            preferencesStrip
            Divider()
            footerBar
        }
        .onChange(of: state.searchQuery) { _ in
            state.selectedIndex = 0
        }
        .onChange(of: state.selectedAppFilter) { _ in
            state.selectedIndex = 0
        }
        .onChange(of: state.focusTrigger) { _ in
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }

    // MARK: - Search Header

    private var searchHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.system(size: 13, weight: .medium))

            TextField("Search cl(AI)ppy…", text: $state.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isSearchFocused)

            if !state.searchQuery.isEmpty {
                Button {
                    state.searchQuery = ""
                    state.selectedIndex = 0
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .help("Clear search")
            } else {
                Text("⌘⇧V")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    // MARK: - Quick Mode Toolbar (Queue, Stitch, Diff, Shield, Ignore List)

    private var modeToolbar: some View {
        HStack(spacing: 5) {
            Button {
                clipboardManager.toggleQueueMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: clipboardManager.isQueueModeEnabled ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                        .font(.system(size: 10))
                    Text("Queue")
                        .font(.system(size: 11, weight: .medium))
                    if !clipboardManager.queue.isEmpty {
                        Text("\(clipboardManager.queue.count)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .background(
                                clipboardManager.isQueueModeEnabled ? Color.white.opacity(0.25) : Color.accentColor.opacity(0.18),
                                in: Capsule()
                            )
                    }
                }
                .foregroundStyle(clipboardManager.isQueueModeEnabled ? .white : .primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    clipboardManager.isQueueModeEnabled ? Color.accentColor : Color.primary.opacity(0.06),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help("Toggle FIFO Copy-Queue Mode (⌘B). Press ⌘⇧B anywhere to paste the next item.")

            Button {
                state.isStitchMode.toggle()
                if !state.isStitchMode {
                    state.stitchedItemIDs = []
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 10))
                    Text("Stitch")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(state.isStitchMode ? .white : .primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    state.isStitchMode ? Color.accentColor : Color.primary.opacity(0.06),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .disabled(clipboardManager.history.count < 2)
            .help("Combine multiple clips into one copy (⌘S)")

            Button(action: onStartQuickDiff) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 10))
                    Text("Diff")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(canQuickDiff ? .primary : .tertiary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canQuickDiff)
            .help("Compare the latest two text entries (⌘D)")

            Spacer()

            Button {
                clipboardManager.setAutoExpireSecrets(!clipboardManager.autoExpireSecrets)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: clipboardManager.autoExpireSecrets ? "lock.shield.fill" : "lock.shield")
                        .font(.system(size: 10))
                    Text("60s")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(clipboardManager.autoExpireSecrets ? Color.orange : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    clipboardManager.autoExpireSecrets ? Color.orange.opacity(0.12) : Color.primary.opacity(0.05),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help("Auto-expire detected API keys, tokens, and secrets after 60 seconds")

            Button {
                state.vaultDraft = nil
                state.vaultServerTab = .vault
                state.isShowingVaultServer = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 10))
                    if agentServerManager.isRunning {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 5, height: 5)
                    }
                }
                .foregroundStyle(agentServerManager.isRunning ? Color.primary : Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(
                agentServerManager.isRunning
                    ? "Secret Vault & Agent Server (running on \(agentServerManager.baseURLString))"
                    : "Secret Vault & Local Agent Server"
            )

            Button {
                state.isShowingIgnoredApps = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "nosign")
                        .font(.system(size: 10))
                    if !clipboardManager.ignoredApps.isEmpty {
                        Text("\(clipboardManager.ignoredApps.count)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    }
                }
                .foregroundStyle(clipboardManager.ignoredApps.isEmpty ? .secondary : .primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Manage ignored apps")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 7)
    }

    // MARK: - Source-App Filter Chips

    private var appFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                appFilterChip(title: "All Apps", isSelected: state.selectedAppFilter == nil) {
                    state.selectedAppFilter = nil
                }
                ForEach(clipboardManager.sourceAppNames, id: \.self) { appName in
                    appFilterChip(
                        title: appName,
                        isSelected: state.selectedAppFilter == appName
                    ) {
                        state.selectedAppFilter = (state.selectedAppFilter == appName) ? nil : appName
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 7)
        }
    }

    private func appFilterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .white : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    isSelected ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.05),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Stitch Mode Banner

    private var stitchBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.stack.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                Text(
                    state.stitchedItemIDs.isEmpty
                        ? "Click clips in order to merge"
                        : "\(state.stitchedItemIDs.count) selected to merge"
                )
                .font(.system(size: 11, weight: .medium))

                Spacer()

                Button("Merge & Copy") {
                    onCompleteStitch()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(state.stitchedItemIDs.count < 2)

                Button("Cancel") {
                    state.isStitchMode = false
                    state.stitchedItemIDs = []
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Text("Join with:")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                ForEach(StitchSeparator.allCases) { sep in
                    let active = state.stitchSeparator == sep
                    Button(sep.rawValue) {
                        state.stitchSeparator = sep
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? .white : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        active ? Color.accentColor : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 4)
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.09))
    }

    // MARK: - Copy-Queue Banner

    private var queueBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isQueueExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isQueueExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if let next = clipboardManager.queue.first {
                            Text("Next:")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(next.safePreviewTitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("Queue listening — copy items to stack in FIFO order")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                if !clipboardManager.queue.isEmpty {
                    Button("Paste Next") {
                        onPopNextQueue()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .help("Pop and paste the next item in the queue (⌘⇧B)")

                    Button {
                        clipboardManager.clearQueue()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear queue")
                }
            }

            if isQueueExpanded && !clipboardManager.queue.isEmpty {
                VStack(spacing: 3) {
                    ForEach(Array(clipboardManager.queue.enumerated()), id: \.offset) { idx, qItem in
                        HStack(spacing: 6) {
                            Text("\(idx + 1).")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 18, alignment: .trailing)

                            Text(qItem.safePreviewTitle)
                                .font(.system(size: 11))
                                .lineLimit(1)

                            Spacer()

                            Button {
                                clipboardManager.removeFromQueue(at: idx)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.07))
    }

    // MARK: - Diff Anchor Banner

    private func diffAnchorBanner(_ anchor: ClipboardItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            Text("Pick another text item to diff with \"\(anchor.safePreviewTitle)\"")
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer()

            Button("Cancel") {
                state.diffAnchorItem = nil
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.10))
    }

    // MARK: - History List

    private var historyList: some View {
        Group {
            if filteredItems.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                                let stitchOrder = state.stitchedItemIDs.firstIndex(of: item.id).map { $0 + 1 }
                                ClipboardRowView(
                                    item: item,
                                    shortcutNumber: index < 9 ? index + 1 : nil,
                                    isSelected: index == state.selectedIndex,
                                    isHovered: hoveredItemID == item.id,
                                    isDiffAnchor: state.diffAnchorItem?.id == item.id,
                                    isPickingDiffTarget: state.diffAnchorItem != nil,
                                    isStitchMode: state.isStitchMode,
                                    stitchOrder: stitchOrder,
                                    aiAvailability: aiAvailability,
                                    onSelectItem: { handleRowSelection(item) },
                                    onSelectRedacted: { onSelectRedacted(item) },
                                    onKeepSecret: { onKeepSecret(item) },
                                    onSaveToVault: {
                                        if let text = item.content.textValue {
                                            let suggested = SecretVaultManager.suggestDraft(from: text)
                                            state.vaultDraft = VaultDraft(name: suggested.name, value: suggested.value)
                                            state.vaultServerTab = .vault
                                            state.isShowingVaultServer = true
                                        }
                                    },
                                    onApplyTransform: { output in onCopyTransformedText(output) },
                                    onRunAITransform: { preset in
                                        state.activeAITransform = AITransformRequest(item: item, preset: preset)
                                    },
                                    onDiffPick: { handleDiffPick(item) },
                                    onEnqueue: { clipboardManager.enqueue(item) },
                                    onIgnoreSourceApp: {
                                        if let bundleID = item.sourceAppBundleID,
                                           let appName = item.sourceAppName {
                                            clipboardManager.ignoreApp(bundleID: bundleID, displayName: appName)
                                            if state.selectedAppFilter == appName {
                                                state.selectedAppFilter = nil
                                            }
                                        }
                                    },
                                    onDelete: { onDeleteItem(item) }
                                )
                                .id(item.id)
                                .onHover { hovering in
                                    hoveredItemID = hovering ? item.id : nil
                                    if hovering {
                                        state.selectedIndex = index
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: state.selectedIndex) { newIndex in
                        guard filteredItems.indices.contains(newIndex) else { return }
                        withAnimation(.easeOut(duration: 0.1)) {
                            proxy.scrollTo(filteredItems[newIndex].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleRowSelection(_ item: ClipboardItem) {
        if state.isStitchMode {
            if let idx = state.stitchedItemIDs.firstIndex(of: item.id) {
                state.stitchedItemIDs.remove(at: idx)
            } else {
                state.stitchedItemIDs.append(item.id)
            }
            return
        }

        if let anchor = state.diffAnchorItem {
            if anchor.id == item.id {
                state.diffAnchorItem = nil
                return
            }
            if item.content.textValue != nil {
                let isItemNewer = item.copiedAt >= anchor.copiedAt
                state.activeDiff = isItemNewer
                    ? DiffPair(older: anchor, newer: item)
                    : DiffPair(older: item, newer: anchor)
                state.diffAnchorItem = nil
                return
            }
        }

        onSelectItem(item)
    }

    private func handleDiffPick(_ item: ClipboardItem) {
        guard item.content.textValue != nil else { return }
        if let anchor = state.diffAnchorItem {
            if anchor.id == item.id {
                state.diffAnchorItem = nil
            } else {
                let isItemNewer = item.copiedAt >= anchor.copiedAt
                state.activeDiff = isItemNewer
                    ? DiffPair(older: anchor, newer: item)
                    : DiffPair(older: item, newer: anchor)
                state.diffAnchorItem = nil
            }
        } else {
            state.diffAnchorItem = item
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: state.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)

            Text(emptyStateTitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            if state.searchQuery.isEmpty && state.selectedAppFilter == nil {
                Text("Copy text, images, or files to see them here.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateTitle: String {
        if !state.searchQuery.isEmpty {
            return "No matches for \"\(state.searchQuery)\""
        }
        if let app = state.selectedAppFilter {
            return "No clips from \(app)"
        }
        return "No clipboard history yet"
    }

    // MARK: - Preferences Strip

    private var preferencesStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Toggle(
                    isOn: Binding(
                        get: { launchAtLoginManager.isEnabled },
                        set: { launchAtLoginManager.setEnabled($0) }
                    )
                ) {
                    Text("Launch at Login")
                        .font(.system(size: 11.5))
                }
                .toggleStyle(.checkbox)
                .disabled(!launchAtLoginManager.isSupportedInCurrentEnvironment)
                .help(
                    launchAtLoginManager.isSupportedInCurrentEnvironment
                        ? "Start cl(AI)ppy automatically when you log in"
                        : "Install the packaged clAIppy.app bundle (./package.sh) to enable Launch at Login"
                )

                Spacer()

                Toggle(
                    isOn: Binding(
                        get: { directPasteManager.isEnabled },
                        set: { directPasteManager.setEnabled($0) }
                    )
                ) {
                    Text("Direct Paste")
                        .font(.system(size: 11.5))
                }
                .toggleStyle(.checkbox)
                .help("Automatically paste into the previous app on selection (requires Accessibility permission)")
            }

            if !launchAtLoginManager.isSupportedInCurrentEnvironment {
                Text("Launch at Login requires running clAIppy.app.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else if launchAtLoginManager.requiresApproval {
                Text("Approve cl(AI)ppy in System Settings → General → Login Items.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            } else if let error = launchAtLoginManager.lastError {
                Text(error)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            if directPasteManager.isEnabled && !directPasteManager.hasAccessibilityPermission {
                HStack(spacing: 6) {
                    Text("Accessibility access needed for Direct Paste.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Grant…") {
                        directPasteManager.requestAccessibilityPermission()
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.link)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            Text(footerStatusText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                state.isShowingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Settings & Retention (⌘,)")

            Text("·")
                .foregroundStyle(.tertiary)

            Button("Clear") {
                onClearHistory()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(clipboardManager.history.isEmpty ? .tertiary : .secondary)
            .disabled(clipboardManager.history.isEmpty)
            .help("Clear history (⌘K)")

            Text("·")
                .foregroundStyle(.tertiary)

            Button("Quit") {
                onQuit()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .help("Quit cl(AI)ppy (⌘Q)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var footerStatusText: String {
        let total = clipboardManager.history.count
        let action = directPasteManager.isReadyToPaste ? "↵ paste" : "↵ copy"
        if total == 0 {
            return "Ready"
        }
        return "\(total) \(total == 1 ? "item" : "items") · \(action)"
    }
}

// MARK: - Row View

private struct ClipboardRowView: View {
    let item: ClipboardItem
    let shortcutNumber: Int?
    let isSelected: Bool
    let isHovered: Bool
    let isDiffAnchor: Bool
    let isPickingDiffTarget: Bool
    let isStitchMode: Bool
    let stitchOrder: Int?
    let aiAvailability: OnDeviceAIAvailability

    let onSelectItem: () -> Void
    let onSelectRedacted: () -> Void
    let onKeepSecret: () -> Void
    let onSaveToVault: () -> Void
    let onApplyTransform: (String) -> Void
    let onRunAITransform: (AITransformPreset) -> Void
    let onDiffPick: () -> Void
    let onEnqueue: () -> Void
    let onIgnoreSourceApp: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            leadingThumbnail

            VStack(alignment: .leading, spacing: 3) {
                Text(item.safePreviewTitle)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .lineLimit(2)
                    .truncationMode(.tail)

                HStack(spacing: 5) {
                    if let secretInfo = item.secretInfo {
                        SecretBadgeView(secretInfo: secretInfo, isSelected: isSelected)
                    } else if let pipeBadge = item.pipeAnalysis?.badgeLabel {
                        Text(pipeBadge)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(isSelected ? .white : Color.accentColor)
                    } else {
                        Text(item.content.detailSummary)
                    }

                    if let appName = item.sourceAppName {
                        Text("·")
                        Text(appName)
                    }
                    Text("·")
                    Text(item.copiedAt, style: .relative)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(isSelected ? Color.white.opacity(0.78) : Color.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            trailingControls
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(rowBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(
                    (isDiffAnchor || stitchOrder != nil) ? Color.accentColor : Color.clear,
                    lineWidth: 1.5
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectItem()
        }
        .contextMenu {
            rowContextMenuItems
        }
    }

    private var rowBackgroundColor: Color {
        if isSelected {
            return Color.accentColor
        }
        if isDiffAnchor || stitchOrder != nil {
            return Color.accentColor.opacity(0.14)
        }
        if item.isSecret {
            return Color.orange.opacity(0.06)
        }
        return Color.clear
    }

    @ViewBuilder
    private var trailingControls: some View {
        if isStitchMode {
            ZStack {
                Circle()
                    .strokeBorder(
                        stitchOrder != nil
                            ? Color.clear
                            : (isSelected ? Color.white.opacity(0.6) : Color.secondary.opacity(0.4)),
                        lineWidth: 1.5
                    )
                    .background(
                        Circle().fill(
                            stitchOrder != nil
                                ? (isSelected ? Color.white : Color.accentColor)
                                : Color.clear
                        )
                    )
                    .frame(width: 20, height: 20)

                if let stitchOrder {
                    Text("\(stitchOrder)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(isSelected ? Color.accentColor : .white)
                }
            }
        } else if isHovered {
            HStack(spacing: 4) {
                if let secretInfo = item.secretInfo {
                    rowActionButton(
                        systemImage: "eye.slash",
                        help: "Paste Redacted (⌥↵)",
                        action: onSelectRedacted
                    )
                    rowActionButton(
                        systemImage: "key.fill",
                        help: "Save to Keychain Vault",
                        action: onSaveToVault
                    )
                    if secretInfo.expiresAt != nil {
                        rowActionButton(
                            systemImage: "pin",
                            help: "Keep past 60s",
                            action: onKeepSecret
                        )
                    }
                }

                // Smart Pipes & On-Device AI menu
                Menu {
                    rowContextMenuItems
                } label: {
                    Image(systemName: item.transformOptions.isEmpty ? "ellipsis" : "wand.and.stars")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.95) : Color.secondary)
                        .frame(width: 21, height: 21)
                        .background(
                            (isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.08)),
                            in: Circle()
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(item.transformOptions.isEmpty ? "More actions & On-Device AI" : "Smart Transforms (⌥↵) & On-Device AI")

                rowActionButton(
                    systemImage: "xmark",
                    help: "Remove from history (⌘⌫)",
                    action: onDelete
                )
            }
        } else if isDiffAnchor {
            Text("A")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(isSelected ? .white : Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    (isSelected ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.15)),
                    in: RoundedRectangle(cornerRadius: 4)
                )
        } else if let shortcutNumber {
            Text("⌘\(shortcutNumber)")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    (isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 4)
                )
        }
    }

    @ViewBuilder
    private var rowContextMenuItems: some View {
        if !item.transformOptions.isEmpty {
            Section("Smart Transforms") {
                ForEach(item.transformOptions) { option in
                    Button {
                        onApplyTransform(option.output)
                    } label: {
                        Label(option.title, systemImage: option.systemImage)
                    }
                }
            }
        }

        if item.isSecret {
            Button {
                onSelectRedacted()
            } label: {
                Label("Paste Redacted (⌥↵)", systemImage: "eye.slash")
            }
            if item.secretInfo?.expiresAt != nil {
                Button {
                    onKeepSecret()
                } label: {
                    Label("Keep Past 60s", systemImage: "pin")
                }
            }
        }

        if item.content.textValue != nil {
            Section("On-Device AI (Offline)") {
                if aiAvailability.isAvailable {
                    ForEach(AITransformPreset.allCases) { preset in
                        Button {
                            onRunAITransform(preset)
                        } label: {
                            Label(preset.rawValue, systemImage: preset.systemImage)
                        }
                    }
                } else if case .unavailable(let reason) = aiAvailability {
                    Text(reason)
                }
            }
        }

        Divider()

        if item.content.textValue != nil {
            Button {
                onSaveToVault()
            } label: {
                Label("Save to Keychain Vault…", systemImage: "key.fill")
            }

            Button {
                onDiffPick()
            } label: {
                Label(
                    isPickingDiffTarget ? "Compare with Selected Item" : "Diff with Another…",
                    systemImage: "arrow.left.arrow.right"
                )
            }
        }

        Button {
            onEnqueue()
        } label: {
            Label("Add to Copy-Queue", systemImage: "text.badge.plus")
        }

        if let appName = item.sourceAppName, item.sourceAppBundleID != nil {
            Button {
                onIgnoreSourceApp()
            } label: {
                Label("Ignore \"\(appName)\"", systemImage: "nosign")
            }
        }

        Divider()

        Button(role: .destructive, action: onDelete) {
            Label("Remove from History", systemImage: "trash")
        }
    }

    private func rowActionButton(
        systemImage: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white.opacity(0.95) : Color.secondary)
                .frame(width: 21, height: 21)
                .background(
                    (isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.08)),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private var leadingThumbnail: some View {
        switch item.content {
        case .text:
            if let detectedColor = item.detectedColor {
                RoundedRectangle(cornerRadius: 7)
                    .fill(
                        Color(
                            red: detectedColor.red,
                            green: detectedColor.green,
                            blue: detectedColor.blue,
                            opacity: detectedColor.alpha
                        )
                    )
                    .frame(width: 32, height: 32)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(
                                isSelected ? Color.white.opacity(0.75) : Color.primary.opacity(0.22),
                                lineWidth: 1
                            )
                    )
            } else {
                Image(systemName: leadingTextIconName)
                    .font(.system(size: 14))
                    .foregroundStyle(
                        isSelected
                            ? Color.white.opacity(0.92)
                            : (item.isSecret ? Color.orange : Color.secondary)
                    )
                    .frame(width: 32, height: 32)
                    .background(
                        (isSelected
                            ? Color.white.opacity(0.15)
                            : (item.isSecret ? Color.orange.opacity(0.14) : Color.primary.opacity(0.05))),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
            }

        case .image(let payload):
            if let nsImage = ThumbnailCache.shared.thumbnail(for: payload) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 44, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                    )
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 14))
                    .frame(width: 44, height: 32)
            }

        case .files(let urls):
            if let first = urls.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 30, height: 30)
            } else {
                Image(systemName: "folder")
                    .font(.system(size: 14))
                    .frame(width: 30, height: 30)
            }
        }
    }

    private var leadingTextIconName: String {
        if item.isSecret { return "lock.shield.fill" }
        switch item.pipeAnalysis?.badgeLabel {
        case "URL": return "link"
        case "JSON", "JSON String": return "curlybraces"
        default:
            if item.transformOptions.contains(where: { $0.id.hasPrefix("date.") }) {
                return "clock"
            }
            return "doc.plaintext"
        }
    }
}

private struct SecretBadgeView: View {
    let secretInfo: SecretInfo
    let isSelected: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let suffix: String = {
                if let remaining = secretInfo.remainingSeconds(at: context.date) {
                    return " · \(remaining)s"
                }
                return " · Kept"
            }()

            Text("\(secretInfo.kindLabel)\(suffix)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isSelected ? .white : .orange)
        }
    }
}

@MainActor
private final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 50
    }

    func thumbnail(for payload: ImagePayload) -> NSImage? {
        let key = payload.sha256Hex as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(data: payload.pngData) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
