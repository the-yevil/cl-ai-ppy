import AppKit
import Carbon.HIToolbox
import clAIppyCore
import Combine
import SwiftUI

struct DiffPair: Equatable {
    let older: ClipboardItem
    let newer: ClipboardItem

    func swapped() -> DiffPair {
        DiffPair(older: newer, newer: older)
    }
}

@MainActor
final class PopoverState: ObservableObject {
    @Published var searchQuery: String = ""
    @Published var selectedAppFilter: String?
    @Published var selectedIndex: Int = 0
    @Published var keyboardScrollTrigger: UUID = UUID()
    @Published var focusTrigger: UUID = UUID()

    // Inline sub-modes & views
    @Published var diffAnchorItem: ClipboardItem?
    @Published var activeDiff: DiffPair?
    @Published var activeAITransform: AITransformRequest?
    @Published var isShowingIgnoredApps: Bool = false
    @Published var isShowingVaultServer: Bool = false
    @Published var isShowingSettings: Bool = false
    @Published var vaultServerTab: VaultServerTab = .vault
    @Published var vaultDraft: VaultDraft?

    // Stitch Mode
    @Published var isStitchMode: Bool = false
    @Published var stitchedItemIDs: [UUID] = []
    @Published var stitchSeparator: StitchSeparator = .newline

    var isShowingOverlayView: Bool {
        activeDiff != nil
            || activeAITransform != nil
            || isShowingIgnoredApps
            || isShowingVaultServer
            || isShowingSettings
    }

    func resetTransientState() {
        searchQuery = ""
        selectedIndex = 0
        diffAnchorItem = nil
        activeDiff = nil
        activeAITransform = nil
        isShowingIgnoredApps = false
        isShowingVaultServer = false
        isShowingSettings = false
        vaultDraft = nil
        isStitchMode = false
        stitchedItemIDs = []
        focusTrigger = UUID()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let clipboardManager = ClipboardManager()
    private let secretVaultManager = SecretVaultManager()
    private let biometricAuthManager = BiometricAuthManager()
    private lazy var agentServerManager = AgentServerManager(
        clipboardManager: clipboardManager,
        secretVault: secretVaultManager
    )
    private let launchAtLoginManager = LaunchAtLoginManager()
    private let directPasteManager = DirectPasteManager()
    private let popoverState = PopoverState()

    private var statusItem: NSStatusItem?
    private var panel: ClipboardPanel?
    private var hotKeyManager: GlobalHotKeyManager?
    private var previousApp: NSRunningApplication?
    private var cancellables: Set<AnyCancellable> = []

    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?

    private let panelSize = NSSize(width: 416, height: 550)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        clipboardManager.onSecretDetected = { [weak self] text, _, sourceApp in
            self?.secretVaultManager.autoSaveDetectedSecret(from: text, sourceAppName: sourceApp)
        }
        _ = agentServerManager
        setupStatusItem()
        setupPanel()
        setupGlobalHotKeys()
        observeQueueBadge()
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeEventMonitors()
        hotKeyManager?.unregisterAll()
        agentServerManager.stop()
        clipboardManager.stopMonitoring()
    }

    // MARK: - Setup

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(
                systemSymbolName: "paperclip",
                accessibilityDescription: "cl(AI)ppy"
            )
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.toolTip = "cl(AI)ppy (⌘⇧V) · Pop Queue (⌘⇧B)"
            button.action = #selector(statusItemClicked(_:))
            button.target = self
        }
        statusItem = item
    }

    private func observeQueueBadge() {
        Publishers.CombineLatest(
            clipboardManager.$isQueueModeEnabled,
            clipboardManager.$queue
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] isQueueMode, queue in
            self?.updateStatusItemBadge(isQueueMode: isQueueMode, count: queue.count)
        }
        .store(in: &cancellables)
    }

    private func updateStatusItemBadge(isQueueMode: Bool, count: Int) {
        guard let button = statusItem?.button else { return }
        if count > 0 {
            button.title = " \(count)"
            button.toolTip = "cl(AI)ppy — \(count) queued (⌘⇧B to paste next)"
        } else if isQueueMode {
            button.title = " Q"
            button.toolTip = "cl(AI)ppy — Queue Mode active (copy items to enqueue)"
        } else {
            button.title = ""
            button.toolTip = "cl(AI)ppy (⌘⇧V) · Pop Queue (⌘⇧B)"
        }
    }

    private func setupPanel() {
        let panel = ClipboardPanel(contentRect: NSRect(origin: .zero, size: panelSize))
        panel.delegate = self

        let rootView = ClipboardPopoverView(
            clipboardManager: clipboardManager,
            secretVaultManager: secretVaultManager,
            agentServerManager: agentServerManager,
            biometricAuthManager: biometricAuthManager,
            launchAtLoginManager: launchAtLoginManager,
            directPasteManager: directPasteManager,
            state: popoverState,
            onSelectItem: { [weak self] item in
                self?.selectAndDismiss(item, redacted: false)
            },
            onSelectRedacted: { [weak self] item in
                self?.selectAndDismiss(item, redacted: true)
            },
            onKeepSecret: { [weak self] item in
                self?.clipboardManager.keepSecret(item)
            },
            onDeleteItem: { [weak self] item in
                self?.deleteItem(item)
            },
            onPopNextQueue: { [weak self] in
                self?.popNextFromQueue(triggeredFromPanel: true)
            },
            onStartQuickDiff: { [weak self] in
                self?.openQuickDiff()
            },
            onCopyTransformedText: { [weak self] text in
                self?.copyRawTextAndDismiss(text)
            },
            onCopyWithoutDismissing: { [weak self] text in
                self?.clipboardManager.copyRawText(text)
            },
            onRefocusPanel: { [weak self] in
                self?.refocusPanel()
            },
            onCompleteStitch: { [weak self] in
                self?.completeStitch()
            },
            onClearHistory: { [weak self] in
                self?.clearHistory()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: panelSize)
        hostingView.autoresizingMask = [.width, .height]

        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: panelSize))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 12
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.5
        visualEffect.layer?.borderColor = NSColor.separatorColor.cgColor
        visualEffect.addSubview(hostingView)

        panel.contentView = visualEffect
        self.panel = panel
    }

    private func setupGlobalHotKeys() {
        let manager = GlobalHotKeyManager()

        // Cmd+Shift+V: Toggle cl(AI)ppy popover
        manager.register(
            id: 1,
            keyCode: UInt32(kVK_ANSI_V),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.togglePanel()
            }
        }

        // Cmd+Shift+B: Pop & paste next item from Copy-Queue (FIFO)
        manager.register(
            id: 2,
            keyCode: UInt32(kVK_ANSI_B),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.popNextFromQueue(triggeredFromPanel: false)
            }
        }

        hotKeyManager = manager
    }

    // MARK: - Panel Visibility

    @objc private func statusItemClicked(_ sender: Any?) {
        togglePanel()
    }

    func togglePanel() {
        guard let panel else { return }
        if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        guard let panel else { return }

        if let active = NSWorkspace.shared.frontmostApplication,
           active.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = active
        }

        clipboardManager.checkClipboard()
        launchAtLoginManager.refresh()
        directPasteManager.refreshPermission()

        // Clear stale app filter if no clips remain from that app.
        if let appFilter = popoverState.selectedAppFilter,
           !clipboardManager.sourceAppNames.contains(appFilter) {
            popoverState.selectedAppFilter = nil
        }
        popoverState.resetTransientState()

        positionPanel(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        installEventMonitors()
    }

    private func closePanel() {
        removeEventMonitors()
        panel?.orderOut(nil)
    }

    private func refocusPanel() {
        guard let panel, panel.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func positionPanel(_ panel: NSPanel) {
        let padding: CGFloat = 6

        if let button = statusItem?.button,
           let buttonWindow = button.window {
            let buttonRect = button.convert(button.bounds, to: nil)
            let screenRect = buttonWindow.convertToScreen(buttonRect)
            let screen = buttonWindow.screen ?? NSScreen.main

            var originX = screenRect.midX - panelSize.width / 2
            var originY = screenRect.minY - panelSize.height - padding

            if let visible = screen?.visibleFrame {
                originX = max(visible.minX + padding, min(originX, visible.maxX - panelSize.width - padding))
                originY = max(visible.minY + padding, min(originY, visible.maxY - panelSize.height - padding))
            }

            panel.setFrame(NSRect(x: originX, y: originY, width: panelSize.width, height: panelSize.height), display: true)
            return
        }

        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let originX = visible.midX - panelSize.width / 2
            let originY = visible.maxY - panelSize.height - 40
            panel.setFrame(NSRect(x: originX, y: originY, width: panelSize.width, height: panelSize.height), display: true)
        }
    }

    // MARK: - Actions

    private func selectAndDismiss(_ item: ClipboardItem, redacted: Bool) {
        let targetApp = previousApp
        if redacted {
            clipboardManager.copyRedactedToClipboard(item)
        } else {
            clipboardManager.copyToClipboard(item)
        }
        closePanel()
        deliverToTargetApp(targetApp)
    }

    private func copyRawTextAndDismiss(_ text: String) {
        let targetApp = previousApp
        clipboardManager.copyRawText(text)
        closePanel()
        deliverToTargetApp(targetApp)
    }

    private func completeStitch() {
        let orderedItems = popoverState.stitchedItemIDs.compactMap { id in
            clipboardManager.history.first { $0.id == id }
        }
        guard !orderedItems.isEmpty else { return }

        let stitched = ClipboardStitcher.stitch(orderedItems, separator: popoverState.stitchSeparator)
        guard !stitched.isEmpty else { return }

        popoverState.isStitchMode = false
        popoverState.stitchedItemIDs = []
        copyRawTextAndDismiss(stitched)
    }

    private func popNextFromQueue(triggeredFromPanel: Bool) {
        let targetApp: NSRunningApplication?
        if triggeredFromPanel {
            targetApp = previousApp
        } else {
            let frontmost = NSWorkspace.shared.frontmostApplication
            targetApp = frontmost?.bundleIdentifier == Bundle.main.bundleIdentifier ? previousApp : frontmost
        }

        guard clipboardManager.popNextFromQueue() != nil else {
            if !triggeredFromPanel {
                openPanel()
            }
            return
        }

        if panel?.isVisible == true {
            closePanel()
        }
        deliverToTargetApp(targetApp)
    }

    private func deliverToTargetApp(_ targetApp: NSRunningApplication?) {
        if directPasteManager.isReadyToPaste {
            directPasteManager.pasteIntoApplication(targetApp)
        } else if let targetApp, !targetApp.isTerminated {
            targetApp.activate(options: [])
        }
    }

    private func openQuickDiff() {
        let items = currentFilteredItems()
        if items.indices.contains(popoverState.selectedIndex),
           items[popoverState.selectedIndex].content.textValue != nil {
            let selected = items[popoverState.selectedIndex]
            let otherText = items.enumerated().first { idx, candidate in
                idx != popoverState.selectedIndex && candidate.content.textValue != nil
            }?.element
            if let otherText {
                let isSelectedNewer = selected.copiedAt >= otherText.copiedAt
                popoverState.activeDiff = isSelectedNewer
                    ? DiffPair(older: otherText, newer: selected)
                    : DiffPair(older: selected, newer: otherText)
                popoverState.diffAnchorItem = nil
                return
            }
        }

        if let latest = clipboardManager.latestTwoTextItems() {
            popoverState.activeDiff = DiffPair(older: latest.older, newer: latest.newer)
            popoverState.diffAnchorItem = nil
        }
    }

    private func deleteItem(_ item: ClipboardItem) {
        if popoverState.diffAnchorItem?.id == item.id {
            popoverState.diffAnchorItem = nil
        }
        popoverState.stitchedItemIDs.removeAll { $0 == item.id }
        clipboardManager.remove(item)
        clampSelectionIndex()
    }

    private func clearHistory() {
        clipboardManager.clearHistory()
        popoverState.selectedIndex = 0
        popoverState.selectedAppFilter = nil
        popoverState.diffAnchorItem = nil
        popoverState.activeDiff = nil
        popoverState.stitchedItemIDs = []
    }

    private func clampSelectionIndex() {
        let count = currentFilteredItems().count
        if count == 0 {
            popoverState.selectedIndex = 0
        } else {
            popoverState.selectedIndex = min(max(0, popoverState.selectedIndex), count - 1)
        }
    }

    private func currentFilteredItems() -> [ClipboardItem] {
        clipboardManager.filteredHistory(
            matching: popoverState.searchQuery,
            appFilter: popoverState.selectedAppFilter
        )
    }

    // MARK: - Event Monitors

    private func installEventMonitors() {
        removeEventMonitors()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyEvent(event)
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      !self.biometricAuthManager.isAuthenticating,
                      let panel = self.panel,
                      panel.isVisible else { return }
                let mouseLocation = NSEvent.mouseLocation
                if !panel.frame.contains(mouseLocation) {
                    self.closePanel()
                }
            }
        }
    }

    private func removeEventMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }

    private func handleLocalKeyEvent(_ event: NSEvent) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape: step back through overlays / stitch / diff anchor / search / app filter -> close panel.
        if event.keyCode == UInt16(kVK_Escape) {
            if popoverState.activeDiff != nil {
                popoverState.activeDiff = nil
                popoverState.focusTrigger = UUID()
            } else if popoverState.activeAITransform != nil {
                popoverState.activeAITransform = nil
                popoverState.focusTrigger = UUID()
            } else if popoverState.isShowingIgnoredApps {
                popoverState.isShowingIgnoredApps = false
                popoverState.focusTrigger = UUID()
            } else if popoverState.isShowingVaultServer {
                popoverState.isShowingVaultServer = false
                popoverState.vaultDraft = nil
                popoverState.focusTrigger = UUID()
            } else if popoverState.isShowingSettings {
                popoverState.isShowingSettings = false
                popoverState.focusTrigger = UUID()
            } else if popoverState.isStitchMode {
                popoverState.isStitchMode = false
                popoverState.stitchedItemIDs = []
            } else if popoverState.diffAnchorItem != nil {
                popoverState.diffAnchorItem = nil
            } else if !popoverState.searchQuery.isEmpty {
                popoverState.searchQuery = ""
                popoverState.selectedIndex = 0
            } else if popoverState.selectedAppFilter != nil {
                popoverState.selectedAppFilter = nil
                popoverState.selectedIndex = 0
            } else {
                closePanel()
            }
            return nil
        }

        // While viewing an overlay (Diff, On-Device AI, Ignored Apps), allow Cmd+Q and normal editing.
        if popoverState.isShowingOverlayView {
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "q" {
                NSApp.terminate(nil)
                return nil
            }
            return event
        }

        let items = currentFilteredItems()

        // Arrow navigation (triggers programmatic scroll only for keyboard movement)
        if event.keyCode == UInt16(kVK_DownArrow) {
            if !items.isEmpty {
                popoverState.selectedIndex = min(popoverState.selectedIndex + 1, items.count - 1)
                popoverState.keyboardScrollTrigger = UUID()
            }
            return nil
        }

        if event.keyCode == UInt16(kVK_UpArrow) {
            if !items.isEmpty {
                popoverState.selectedIndex = max(popoverState.selectedIndex - 1, 0)
                popoverState.keyboardScrollTrigger = UUID()
            }
            return nil
        }

        // Return / Option+Return
        if event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
            if popoverState.isStitchMode {
                if popoverState.stitchedItemIDs.count >= 2 {
                    completeStitch()
                } else if items.indices.contains(popoverState.selectedIndex) {
                    toggleStitched(items[popoverState.selectedIndex])
                }
                return nil
            }

            if items.indices.contains(popoverState.selectedIndex) {
                let item = items[popoverState.selectedIndex]
                if modifiers == .option {
                    if item.isSecret {
                        selectAndDismiss(item, redacted: true)
                    } else if let firstTransform = item.transformOptions.first {
                        copyRawTextAndDismiss(firstTransform.output)
                    } else {
                        selectAndDismiss(item, redacted: false)
                    }
                } else {
                    selectAndDismiss(item, redacted: false)
                }
            }
            return nil
        }

        // Command shortcuts
        if modifiers == .command {
            // Cmd+1 through Cmd+9: quick copy/paste item 1..9
            if let chars = event.charactersIgnoringModifiers,
               let digit = Int(chars),
               (1...9).contains(digit) {
                let index = digit - 1
                if items.indices.contains(index) {
                    if popoverState.isStitchMode {
                        toggleStitched(items[index])
                    } else {
                        selectAndDismiss(items[index], redacted: false)
                    }
                }
                return nil
            }

            // Cmd+D: instant diff
            if event.charactersIgnoringModifiers?.lowercased() == "d" {
                openQuickDiff()
                return nil
            }

            // Cmd+B: toggle Copy-Queue mode
            if event.charactersIgnoringModifiers?.lowercased() == "b" {
                clipboardManager.toggleQueueMode()
                return nil
            }

            // Cmd+S: toggle Stitch mode
            if event.charactersIgnoringModifiers?.lowercased() == "s" {
                popoverState.isStitchMode.toggle()
                if !popoverState.isStitchMode {
                    popoverState.stitchedItemIDs = []
                }
                return nil
            }

            // Cmd+Delete: remove highlighted item
            if event.keyCode == UInt16(kVK_Delete) {
                if items.indices.contains(popoverState.selectedIndex) {
                    deleteItem(items[popoverState.selectedIndex])
                }
                return nil
            }

            // Cmd+K: clear history
            if event.charactersIgnoringModifiers?.lowercased() == "k" {
                if !clipboardManager.history.isEmpty {
                    clearHistory()
                }
                return nil
            }

            // Cmd+,: open Settings
            if event.charactersIgnoringModifiers == "," {
                popoverState.isShowingSettings = true
                return nil
            }

            // Cmd+Q: quit app
            if event.charactersIgnoringModifiers?.lowercased() == "q" {
                NSApp.terminate(nil)
                return nil
            }
        }

        return event
    }

    private func toggleStitched(_ item: ClipboardItem) {
        if let idx = popoverState.stitchedItemIDs.firstIndex(of: item.id) {
            popoverState.stitchedItemIDs.remove(at: idx)
        } else {
            popoverState.stitchedItemIDs.append(item.id)
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard !biometricAuthManager.isAuthenticating else { return }
        closePanel()
    }
}
