import AppKit
import CaptureKit
import Carbon.HIToolbox
import clAIppyCore
import Combine
import LauncherCore
import MemoryKit
import SwiftUI
import UtilitiesKit

struct DiffPair: Equatable {
    let older: ClipboardItem
    let newer: ClipboardItem

    func swapped() -> DiffPair {
        DiffPair(older: newer, newer: older)
    }
}

@MainActor
final class PopoverState: ObservableObject {
    private static let centerClipboardKey = "com.claippy.launcher.centerClipboardPopover"

    // Unified Command Palette state
    @Published var paletteQuery: String = ""
    @Published var paletteSelectedIndex: Int = 0
    @Published var isActionPanelOpen: Bool = false
    @Published var actionPanelQuery: String = ""
    @Published var actionPanelSelectedIndex: Int = 0
    @Published var toastMessage: String?
    @Published var toastIsError: Bool = false
    @Published var centerClipboardPopover: Bool

    // Clipboard History state
    @Published var searchQuery: String = ""
    @Published var selectedAppFilter: String?
    @Published var selectedIndex: Int = 0
    @Published var keyboardScrollTrigger: UUID = UUID()
    @Published var focusTrigger: UUID = UUID()

    // Inline sub-view payloads
    @Published var diffAnchorItem: ClipboardItem?
    @Published var activeDiff: DiffPair?
    @Published var activeAITransform: AITransformRequest?
    @Published var vaultDraft: VaultDraft?

    // Stitch Mode
    @Published var isStitchMode: Bool = false
    @Published var stitchedItemIDs: [UUID] = []
    @Published var stitchSeparator: StitchSeparator = .newline

    private var toastDismissTask: Task<Void, Never>?

    init(userDefaults: UserDefaults = .standard) {
        self.centerClipboardPopover = userDefaults.bool(forKey: Self.centerClipboardKey)
    }

    func setCenterClipboardPopover(_ enabled: Bool) {
        centerClipboardPopover = enabled
        UserDefaults.standard.set(enabled, forKey: Self.centerClipboardKey)
    }

    func toggleActionPanel() {
        if isActionPanelOpen {
            closeActionPanel()
        } else {
            actionPanelQuery = ""
            actionPanelSelectedIndex = 0
            isActionPanelOpen = true
        }
    }

    func closeActionPanel() {
        isActionPanelOpen = false
        actionPanelQuery = ""
        actionPanelSelectedIndex = 0
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        toastMessage = message
        toastIsError = isError
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func resetTransientState() {
        paletteQuery = ""
        paletteSelectedIndex = 0
        closeActionPanel()
        toastMessage = nil
        searchQuery = ""
        selectedIndex = 0
        diffAnchorItem = nil
        activeDiff = nil
        activeAITransform = nil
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
    private let navigation = NavigationController(initialRoute: .root)
    private let commandRegistry = CommandRegistry()
    private let scriptCommandProvider = ScriptCommandProvider()
    private let captureManager = CaptureManager()
    private let memoryManager = MemoryManager()
    private let windowManagerService = WindowManagerService()
    private let notificationDeliverer = SystemNotificationDeliverer()
    private let ambientNudgePanel = AmbientNudgePanelController()
    private lazy var ambientCoordinator = AmbientAssistantCoordinator(
        memoryManager: memoryManager,
        secretFilter: SecretDetectorFilterAdapter(),
        windowContextProvider: ActiveWindowContextAdapter(),
        notificationDeliverer: notificationDeliverer
    )

    private var statusItem: NSStatusItem?
    private var panel: ClipboardPanel?
    private var visualEffectView: NSVisualEffectView?
    private var hotKeyManager: GlobalHotKeyManager?
    private var previousApp: NSRunningApplication?
    private var cancellables: Set<AnyCancellable> = []

    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var activePresentationMode: LauncherPresentationMode = .centeredPalette

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        clipboardManager.onSecretDetected = { [weak self] text, _, sourceApp in
            self?.secretVaultManager.autoSaveDetectedSecret(from: text, sourceAppName: sourceApp)
        }
        clipboardManager.onItemRecorded = { [weak self] item in
            self?.indexClipboardItemIntoMemory(item)
            if !item.isSecret, case .text(let text) = item.content {
                self?.ambientCoordinator.ingestClipboardText(
                    text,
                    sourceApp: item.sourceAppName,
                    bundleID: item.sourceAppBundleID
                )
            }
        }
        backfillClipboardIntoMemory()
        captureManager.onAssetCaptured = { [weak self] asset in
            self?.memoryManager.indexCapturedAsset(asset)
            self?.ambientCoordinator.ingestCapturedAsset(asset)
        }
        captureManager.onAssetUpdated = { [weak self] asset in
            self?.memoryManager.indexCapturedAsset(asset)
        }
        captureManager.onGIFRecordingFinished = { [weak self] asset in
            self?.copyCapturedAssetToClipboard(asset)
            self?.openPanel(initialRoute: .visualMemory(selectedAssetID: asset.id))
        }
        ambientCoordinator.onPresentNudge = { [weak self] nudge in
            guard let self else { return }
            self.ambientNudgePanel.show(
                nudge: nudge,
                onAccept: { [weak self] in
                    self?.ambientCoordinator.acceptActiveNudge()
                },
                onOpenInbox: { [weak self] in
                    self?.ambientCoordinator.dismissActiveNudge()
                    self?.openPanel(initialRoute: .todosInbox)
                },
                onDismiss: { [weak self] in
                    self?.ambientCoordinator.dismissActiveNudge()
                }
            )
        }
        ambientCoordinator.onDismissNudge = { [weak self] in
            self?.ambientNudgePanel.hide()
        }
        windowManagerService.onGlobalShortcutsChanged = { [weak self] enabled in
            self?.syncWindowGlobalHotKeys(enabled: enabled)
        }
        agentServerManager.registerExternalMCPProvider(memoryManager)
        setupCommandProviders()
        setupStatusItem()
        setupPanel()
        setupGlobalHotKeys()
        observeStatusBarIndicators()
        observeNavigationChanges()

        if !Self.wasLaunchedAsLoginItem() {
            DispatchQueue.main.async { [weak self] in
                self?.openPanel(initialRoute: .root)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPanel(initialRoute: .root)
        return false
    }

    private static func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication,
              let prop = event.paramDescriptor(forKeyword: keyAEPropData) else {
            return false
        }
        return prop.enumCodeValue == keyAELaunchedAsLogInItem
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit cl(AI)ppy",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeEventMonitors()
        hotKeyManager?.unregisterAll()
        ambientNudgePanel.hide()
        ambientCoordinator.stopAll()
        agentServerManager.stop()
        clipboardManager.stopMonitoring()
    }

    // MARK: - Setup

    private func setupCommandProviders() {
        let clipboardProvider = ClipboardCommandProvider(
            clipboardManager: clipboardManager,
            onSelectItem: { [weak self] item, redacted in
                self?.selectAndDismiss(item, redacted: redacted)
            },
            onOpenQuickDiff: { [weak self] in
                self?.openQuickDiff()
            }
        )

        let windowProvider = WindowManagerProvider(
            service: windowManagerService,
            targetAppProvider: { [weak self] in
                self?.previousApp
            },
            onOpenWindowManager: { [weak self] in
                self?.navigation.push(.windowManager)
            }
        )

        let captureProvider = CaptureCommandProvider(
            captureManager: captureManager,
            onCaptureArea: { [weak self] in
                self?.startAreaScreenshotCapture()
            },
            onCaptureFullScreen: { [weak self] in
                self?.startFullScreenCapture()
            },
            onToggleGIFRecording: { [weak self] in
                self?.toggleGIFRecording()
            },
            onOpenVisualMemory: { [weak self] in
                self?.navigation.push(.visualMemory(selectedAssetID: nil))
            }
        )

        let memoryProvider = MemoryCommandProvider(
            memoryManager: memoryManager,
            onOpenBrainDump: { [weak self] in
                self?.navigation.push(.brainDump)
            },
            onOpenTodos: { [weak self] in
                self?.navigation.push(.todosInbox)
            },
            onOpenVisualMemory: { [weak self] assetID in
                self?.navigation.push(.visualMemory(selectedAssetID: assetID))
            },
            onOpenAmbientAssistant: { [weak self] in
                self?.navigation.push(.ambientAssistant)
            }
        )

        commandRegistry.register(CalculatorProvider())
        commandRegistry.register(clipboardProvider)
        commandRegistry.register(captureProvider)
        commandRegistry.register(memoryProvider)
        commandRegistry.register(AppLauncherProvider())
        commandRegistry.register(scriptCommandProvider)
        commandRegistry.register(windowProvider)
        commandRegistry.warmUpAll()
    }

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
            button.toolTip = "cl(AI)ppy · Launcher (⌥Space) · Clipboard (⌘⇧V) · Queue (⌘⇧B)"
            button.action = #selector(statusItemClicked(_:))
            button.target = self
        }
        statusItem = item
    }

    private func observeStatusBarIndicators() {
        Publishers.CombineLatest(
            Publishers.CombineLatest4(
                clipboardManager.$isQueueModeEnabled,
                clipboardManager.$queue,
                captureManager.$isRecordingGIF,
                captureManager.$recordingElapsedSeconds
            ),
            Publishers.CombineLatest(
                memoryManager.$todos,
                ambientCoordinator.voiceListener.$isMicTapActive
            )
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] primary, secondary in
            let (isQueueMode, queue, isRecordingGIF, elapsed) = primary
            let (todos, isMicActive) = secondary
            let suggestedCount = todos.filter { $0.status == .suggested }.count
            self?.updateStatusItemBadge(
                isQueueMode: isQueueMode,
                count: queue.count,
                isRecordingGIF: isRecordingGIF,
                gifElapsed: elapsed,
                suggestedTodoCount: suggestedCount,
                isAmbientMicActive: isMicActive
            )
        }
        .store(in: &cancellables)
    }

    private func observeNavigationChanges() {
        navigation.$stack
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let desiredMode = self.desiredPresentationMode(for: self.navigation.current)
                if desiredMode != self.activePresentationMode {
                    self.activePresentationMode = desiredMode
                    self.positionPanel(panel, mode: desiredMode)
                }
            }
            .store(in: &cancellables)
    }

    private func updateStatusItemBadge(
        isQueueMode: Bool,
        count: Int,
        isRecordingGIF: Bool,
        gifElapsed: TimeInterval,
        suggestedTodoCount: Int = 0,
        isAmbientMicActive: Bool = false
    ) {
        guard let button = statusItem?.button else { return }
        if isRecordingGIF {
            let secs = Int(gifElapsed)
            button.title = " ● \(secs)s"
            button.toolTip = "Recording GIF (\(secs)s) — click or press ⌘⇧G to stop & save"
        } else if count > 0 {
            button.title = " \(count)"
            button.toolTip = "cl(AI)ppy — \(count) queued (⌘⇧B to paste next)"
        } else if isQueueMode {
            button.title = " Q"
            button.toolTip = "cl(AI)ppy — Queue Mode active (copy items to enqueue)"
        } else if isAmbientMicActive {
            button.title = suggestedTodoCount > 0 ? " 🎙\(suggestedTodoCount)" : " 🎙"
            button.toolTip = "cl(AI)ppy — Ambient Mic Active (⌘⇧M to mute)"
        } else if suggestedTodoCount > 0 {
            button.title = " ·\(suggestedTodoCount)"
            button.toolTip = "cl(AI)ppy — \(suggestedTodoCount) suggested action \(suggestedTodoCount == 1 ? "item" : "items") ready to review"
        } else {
            button.title = ""
            button.toolTip = "cl(AI)ppy · Launcher (⌥Space) · Clipboard (⌘⇧V) · Brain-Dump (⌘⇧T) · GIF (⌘⇧G)"
        }
    }

    private func setupPanel() {
        let initialSize = LauncherPresentationMode.centeredPalette.size
        let panel = ClipboardPanel(contentRect: NSRect(origin: .zero, size: initialSize))
        panel.delegate = self

        let rootView = LauncherShellView(
            navigation: navigation,
            registry: commandRegistry,
            clipboardManager: clipboardManager,
            captureManager: captureManager,
            memoryManager: memoryManager,
            ambientCoordinator: ambientCoordinator,
            windowManagerService: windowManagerService,
            secretVaultManager: secretVaultManager,
            agentServerManager: agentServerManager,
            biometricAuthManager: biometricAuthManager,
            launchAtLoginManager: launchAtLoginManager,
            directPasteManager: directPasteManager,
            state: popoverState,
            onExecuteCommandAction: { [weak self] action, item in
                self?.executeCommandAction(action, for: item)
            },
            onOpenLauncherWithQuery: { [weak self] initialQuery in
                self?.openLauncherFromHub(initialQuery: initialQuery)
            },
            onCaptureArea: { [weak self] in
                self?.startAreaScreenshotCapture()
            },
            onToggleGIF: { [weak self] in
                self?.toggleGIFRecording()
            },
            onApplyWindowPreset: { [weak self] preset, pid in
                self?.applyWindowPreset(preset, targetPID: pid)
            },
            defaultWindowTargetApp: { [weak self] in
                self?.previousApp
            },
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
            onOpenScriptsFolder: { [weak self] in
                self?.openScriptsFolder()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: initialSize)
        hostingView.autoresizingMask = [.width, .height]

        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: initialSize))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        // Keep inactive while hidden so WindowServer doesn't run backdrop-blur shaders idle.
        visualEffect.state = .inactive
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 13
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.5
        visualEffect.layer?.borderColor = NSColor.separatorColor.cgColor
        visualEffect.addSubview(hostingView)

        panel.contentView = visualEffect
        self.visualEffectView = visualEffect
        self.panel = panel
    }

    private func setupGlobalHotKeys() {
        let manager = GlobalHotKeyManager()

        // Cmd+Shift+V: Toggle Clipboard History directly
        manager.register(
            id: 1,
            keyCode: UInt32(kVK_ANSI_V),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.togglePanel(initialRoute: .clipboardHistory)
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

        // Option+Space: Toggle Unified Command Palette
        manager.register(
            id: 3,
            keyCode: UInt32(kVK_Space),
            modifiers: UInt32(optionKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.togglePanel(initialRoute: .root)
            }
        }

        // Cmd+Shift+T: Voice & Thought Brain-Dump
        manager.register(
            id: 4,
            keyCode: UInt32(kVK_ANSI_T),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.togglePanel(initialRoute: .brainDump)
            }
        }

        // Cmd+Shift+G: Start / Stop Gifox-style GIF Recording
        manager.register(
            id: 5,
            keyCode: UInt32(kVK_ANSI_G),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.toggleGIFRecording()
            }
        }

        // Cmd+Shift+M: Instant Global Mute / Unmute for Ambient Voice Listener
        manager.register(
            id: 6,
            keyCode: UInt32(kVK_ANSI_M),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.ambientCoordinator.voiceListener.toggleMute()
                let muted = self.ambientCoordinator.voiceListener.isMuted
                self.popoverState.showToast(muted ? "Ambient mic muted" : "Ambient mic unmuted")
            }
        }

        hotKeyManager = manager
        syncWindowGlobalHotKeys(enabled: windowManagerService.globalShortcutsEnabled)
    }

    private func syncWindowGlobalHotKeys(enabled: Bool) {
        guard let hotKeyManager else { return }
        for preset in WindowLayoutPreset.allCases {
            guard let spec = preset.hotKeySpec else { continue }
            if enabled {
                hotKeyManager.register(
                    id: spec.id,
                    keyCode: spec.keyCode,
                    modifiers: spec.modifiers
                ) { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.applyWindowPresetFromGlobalHotKey(preset)
                    }
                }
            } else {
                hotKeyManager.unregister(id: spec.id)
            }
        }
    }

    private func applyWindowPresetFromGlobalHotKey(_ preset: WindowLayoutPreset) {
        let front = NSWorkspace.shared.frontmostApplication
        let target = (front?.bundleIdentifier == Bundle.main.bundleIdentifier) ? previousApp : front
        _ = windowManagerService.apply(preset: preset, to: target)
    }

    private func applyWindowPreset(_ preset: WindowLayoutPreset, targetPID: pid_t?) {
        let result: CommandExecutionResult
        if let targetPID {
            result = windowManagerService.apply(preset: preset, toPID: targetPID)
        } else {
            result = windowManagerService.apply(preset: preset, to: previousApp)
        }
        handleCommandResult(result)
    }

    private func backfillClipboardIntoMemory() {
        for item in clipboardManager.history.prefix(60) {
            indexClipboardItemIntoMemory(item)
        }
    }

    private func indexClipboardItemIntoMemory(_ item: ClipboardItem) {
        guard !item.isSecret else { return }
        let meta = ClipboardContextAnalyzer.analyze(item)
        switch item.content {
        case .text(let string):
            memoryManager.indexClipboardText(
                string,
                id: item.id,
                sourceApp: item.sourceAppName,
                tags: meta.contentKinds,
                createdAt: item.copiedAt
            )
        case .files(let urls):
            memoryManager.indexClipboardFiles(
                urls.map(\.path),
                id: item.id,
                sourceApp: item.sourceAppName,
                tags: meta.contentKinds,
                createdAt: item.copiedAt
            )
        case .image:
            break
        }
    }

    // MARK: - Panel Visibility & Positioning

    @objc private func statusItemClicked(_ sender: Any?) {
        if captureManager.isRecordingGIF {
            toggleGIFRecording()
            return
        }
        togglePanel(initialRoute: .menuBarHub)
    }

    private func openLauncherFromHub(initialQuery: String) {
        popoverState.paletteQuery = initialQuery
        popoverState.paletteSelectedIndex = 0
        navigation.reset(to: .root)
        commandRegistry.search(query: initialQuery)
        if let panel {
            activePresentationMode = .centeredPalette
            positionPanel(panel, mode: .centeredPalette)
            refocusPanel()
        }
        popoverState.focusTrigger = UUID()
    }

    func togglePanel(initialRoute: PaletteRoute = .root) {
        guard let panel else { return }
        if panel.isVisible {
            // If already open on a different top-level mode, switch to the requested route instead of dismissing.
            if navigation.current != initialRoute
                && (initialRoute == .root || initialRoute == .clipboardHistory || initialRoute == .menuBarHub)
            {
                popoverState.resetTransientState()
                navigation.reset(to: initialRoute)
                let mode = desiredPresentationMode(for: initialRoute)
                activePresentationMode = mode
                positionPanel(panel, mode: mode)
                if initialRoute == .root {
                    commandRegistry.search(query: "")
                }
                refocusPanel()
            } else {
                closePanel()
            }
        } else {
            openPanel(initialRoute: initialRoute)
        }
    }

    private func openPanel(initialRoute: PaletteRoute) {
        guard let panel else { return }

        if let active = NSWorkspace.shared.frontmostApplication,
           active.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = active
        }

        clipboardManager.checkClipboard()
        launchAtLoginManager.refresh()
        directPasteManager.refreshPermission()

        if let appFilter = popoverState.selectedAppFilter,
           !clipboardManager.sourceAppNames.contains(appFilter) {
            popoverState.selectedAppFilter = nil
        }

        popoverState.resetTransientState()
        navigation.reset(to: initialRoute)

        if initialRoute == .root {
            commandRegistry.search(query: "")
        }

        let mode = desiredPresentationMode(for: initialRoute)
        activePresentationMode = mode
        positionPanel(panel, mode: mode)
        visualEffectView?.state = .active

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        installEventMonitors()
    }

    private func closePanel() {
        removeEventMonitors()
        popoverState.closeActionPanel()
        visualEffectView?.state = .inactive
        panel?.orderOut(nil)
    }

    private func refocusPanel() {
        guard let panel, panel.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func desiredPresentationMode(for route: PaletteRoute) -> LauncherPresentationMode {
        switch route {
        case .root, .windowManager, .ambientAssistant, .visualMemory, .brainDump, .todosInbox:
            return .centeredPalette
        case .menuBarHub:
            return .menuBarPopover
        default:
            if navigation.stack.first == .root || popoverState.centerClipboardPopover {
                return .centeredPalette
            }
            return .menuBarPopover
        }
    }

    private func positionPanel(_ panel: NSPanel, mode: LauncherPresentationMode) {
        let size = mode.size
        let padding: CGFloat = 6

        if mode == .menuBarPopover,
           let button = statusItem?.button,
           let buttonWindow = button.window {
            let buttonRect = button.convert(button.bounds, to: nil)
            let screenRect = buttonWindow.convertToScreen(buttonRect)
            let screen = buttonWindow.screen ?? NSScreen.main

            var originX = screenRect.midX - size.width / 2
            var originY = screenRect.minY - size.height - padding

            if let visible = screen?.visibleFrame {
                originX = max(visible.minX + padding, min(originX, visible.maxX - size.width - padding))
                originY = max(visible.minY + padding, min(originY, visible.maxY - size.height - padding))
            }

            panel.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)
            return
        }

        let screen = screenWithMouse() ?? NSScreen.main
        if let screen {
            let visible = screen.visibleFrame
            let originX = visible.midX - size.width / 2
            // Spotlight / Raycast upper-third placement
            let originY = visible.maxY - size.height - max(80, visible.height * 0.16)
            let clampedY = max(visible.minY + padding, min(originY, visible.maxY - size.height - padding))
            panel.setFrame(NSRect(x: originX, y: clampedY, width: size.width, height: size.height), display: true)
        }
    }

    private func screenWithMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }

    // MARK: - Command Execution

    private func executeCommandAction(_ action: CommandAction, for item: CommandItem) {
        commandRegistry.recordExecution(of: item)
        popoverState.closeActionPanel()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await action.perform()
            self.handleCommandResult(result)
        }
    }

    private func handleCommandResult(_ result: CommandExecutionResult) {
        switch result {
        case .dismiss:
            closePanel()

        case .keepOpen(let toast):
            if let toast, !toast.isEmpty {
                popoverState.showToast(toast, isError: false)
            }
            commandRegistry.search(query: popoverState.paletteQuery)

        case .navigate(let route):
            navigation.push(route)
            popoverState.focusTrigger = UUID()

        case .copyAndPaste(let text):
            copyRawTextAndDismiss(text)

        case .copyOnly(let text, let toast):
            clipboardManager.copyRawText(text)
            popoverState.showToast(toast ?? "Copied to clipboard", isError: false)

        case .error(let message):
            popoverState.showToast(message, isError: true)
        }
    }

    private func openScriptsFolder() {
        let dir = scriptCommandProvider.scriptsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
        closePanel()
    }

    // MARK: - Capture & Visual Memory Flows

    private func startAreaScreenshotCapture() {
        let sourceApp = previousApp?.localizedName ?? NSWorkspace.shared.frontmostApplication?.localizedName
        closePanel()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let asset = try await self.captureManager.captureInteractiveArea(sourceAppName: sourceApp)
                self.copyCapturedAssetToClipboard(asset)
                self.openPanel(initialRoute: .visualMemory(selectedAssetID: asset.id))
            } catch CaptureError.cancelled {
                // User pressed Esc
            } catch CaptureError.screenRecordingPermissionDenied {
                self.presentScreenRecordingPermissionAlert()
            } catch {
                self.openPanel(initialRoute: .root)
                self.popoverState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func startFullScreenCapture() {
        let sourceApp = previousApp?.localizedName ?? NSWorkspace.shared.frontmostApplication?.localizedName
        closePanel()
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 140_000_000)
            do {
                let asset = try await self.captureManager.captureFullDisplay(sourceAppName: sourceApp)
                self.copyCapturedAssetToClipboard(asset)
                self.openPanel(initialRoute: .visualMemory(selectedAssetID: asset.id))
            } catch CaptureError.screenRecordingPermissionDenied {
                self.presentScreenRecordingPermissionAlert()
            } catch {
                self.openPanel(initialRoute: .root)
                self.popoverState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func toggleGIFRecording() {
        if captureManager.isRecordingGIF {
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let asset = try await self.captureManager.stopGIFRecording()
                    self.copyCapturedAssetToClipboard(asset)
                    self.openPanel(initialRoute: .visualMemory(selectedAssetID: asset.id))
                } catch {
                    self.openPanel(initialRoute: .root)
                    self.popoverState.showToast(error.localizedDescription, isError: true)
                }
            }
            return
        }

        let sourceApp = previousApp?.localizedName ?? NSWorkspace.shared.frontmostApplication?.localizedName
        closePanel()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.captureManager.startInteractiveGIFRecording(sourceAppName: sourceApp)
            } catch CaptureError.cancelled {
                // User cancelled region drag
            } catch CaptureError.screenRecordingPermissionDenied {
                self.presentScreenRecordingPermissionAlert()
            } catch {
                self.openPanel(initialRoute: .root)
                self.popoverState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func presentScreenRecordingPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = """
        Enable cl(AI)ppy under System Settings → Privacy & Security → Screen & System Audio Recording, then click Relaunch cl(AI)ppy.

        Tip: If cl(AI)ppy is already checked from an earlier build, select it and click “–” to remove the stale entry, then toggle it back on.
        """
        alert.addButton(withTitle: "Open Screen Recording Settings")
        alert.addButton(withTitle: "Relaunch cl(AI)ppy")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        } else if response == .alertSecondButtonReturn {
            relaunchSelf()
        }
    }

    private func relaunchSelf() {
        let bundleURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    private func copyCapturedAssetToClipboard(_ asset: CapturedAsset) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let url = URL(fileURLWithPath: asset.filePath)
        if asset.kind == .screenshot, let img = NSImage(contentsOf: url) {
            pb.writeObjects([img, url as NSURL])
        } else {
            pb.writeObjects([url as NSURL])
        }
    }

    // MARK: - Clipboard Actions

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
                openPanel(initialRoute: .clipboardHistory)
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
        if navigation.current == .clipboardHistory,
           items.indices.contains(popoverState.selectedIndex),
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
                navigation.push(.diff)
                return
            }
        }

        if let latest = clipboardManager.latestTwoTextItems() {
            popoverState.activeDiff = DiffPair(older: latest.older, newer: latest.newer)
            popoverState.diffAnchorItem = nil
            navigation.push(.diff)
        } else {
            popoverState.showToast("Need at least two text clips to diff", isError: true)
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

        // Cmd+Q works anywhere
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "q" {
            NSApp.terminate(nil)
            return nil
        }

        // Cmd+Shift+G works even while the launcher panel is key
        if modifiers == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "g" {
            toggleGIFRecording()
            return nil
        }

        switch navigation.current {
        case .root:
            return handleRootPaletteKeyEvent(event, modifiers: modifiers)

        case .clipboardHistory:
            return handleClipboardKeyEvent(event, modifiers: modifiers)

        case .menuBarHub:
            if event.keyCode == UInt16(kVK_Escape) {
                closePanel()
                return nil
            }
            if modifiers == .command, event.charactersIgnoringModifiers == "," {
                navigation.push(.settings)
                return nil
            }
            return event

        default:
            if event.keyCode == UInt16(kVK_Escape) {
                popOrCloseSubRoute()
                return nil
            }
            return event
        }
    }

    private func popOrCloseSubRoute() {
        switch navigation.current {
        case .diff:
            popoverState.activeDiff = nil
        case .aiTransform:
            popoverState.activeAITransform = nil
        case .vault:
            popoverState.vaultDraft = nil
        default:
            break
        }

        if navigation.pop() {
            popoverState.focusTrigger = UUID()
        } else {
            closePanel()
        }
    }

    // MARK: - Root Command Palette Keyboard Handling

    private func handleRootPaletteKeyEvent(
        _ event: NSEvent,
        modifiers: NSEvent.ModifierFlags
    ) -> NSEvent? {
        let items = commandRegistry.flatItems

        // Cmd+K toggles Action Panel for the currently selected item
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
            if items.indices.contains(popoverState.paletteSelectedIndex) {
                popoverState.toggleActionPanel()
                if !popoverState.isActionPanelOpen {
                    popoverState.focusTrigger = UUID()
                }
            }
            return nil
        }

        // If Action Panel is open, route Escape / Arrows / Enter to it
        if popoverState.isActionPanelOpen {
            if event.keyCode == UInt16(kVK_Escape) {
                popoverState.closeActionPanel()
                popoverState.focusTrigger = UUID()
                return nil
            }

            guard items.indices.contains(popoverState.paletteSelectedIndex) else {
                popoverState.closeActionPanel()
                return nil
            }
            let selectedItem = items[popoverState.paletteSelectedIndex]
            let actions = filteredActions(for: selectedItem)

            if event.keyCode == UInt16(kVK_DownArrow) {
                if !actions.isEmpty {
                    popoverState.actionPanelSelectedIndex = min(
                        popoverState.actionPanelSelectedIndex + 1,
                        actions.count - 1
                    )
                }
                return nil
            }

            if event.keyCode == UInt16(kVK_UpArrow) {
                if !actions.isEmpty {
                    popoverState.actionPanelSelectedIndex = max(
                        popoverState.actionPanelSelectedIndex - 1,
                        0
                    )
                }
                return nil
            }

            if event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
                if actions.indices.contains(popoverState.actionPanelSelectedIndex) {
                    executeCommandAction(actions[popoverState.actionPanelSelectedIndex], for: selectedItem)
                }
                return nil
            }

            return event
        }

        // Escape: clear search -> close panel
        if event.keyCode == UInt16(kVK_Escape) {
            if !popoverState.paletteQuery.isEmpty {
                popoverState.paletteQuery = ""
                popoverState.paletteSelectedIndex = 0
            } else {
                closePanel()
            }
            return nil
        }

        if event.keyCode == UInt16(kVK_DownArrow) {
            if !items.isEmpty {
                popoverState.paletteSelectedIndex = min(popoverState.paletteSelectedIndex + 1, items.count - 1)
                popoverState.keyboardScrollTrigger = UUID()
            }
            return nil
        }

        if event.keyCode == UInt16(kVK_UpArrow) {
            if !items.isEmpty {
                popoverState.paletteSelectedIndex = max(popoverState.paletteSelectedIndex - 1, 0)
                popoverState.keyboardScrollTrigger = UUID()
            }
            return nil
        }

        if event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
            if items.indices.contains(popoverState.paletteSelectedIndex) {
                let item = items[popoverState.paletteSelectedIndex]
                if modifiers == .option, let firstSecondary = item.secondaryActions.first {
                    executeCommandAction(firstSecondary, for: item)
                } else {
                    executeCommandAction(item.primaryAction, for: item)
                }
            }
            return nil
        }

        if modifiers == .command {
            if let chars = event.charactersIgnoringModifiers,
               let digit = Int(chars),
               (1...9).contains(digit) {
                let idx = digit - 1
                if items.indices.contains(idx) {
                    let item = items[idx]
                    executeCommandAction(item.primaryAction, for: item)
                }
                return nil
            }

            if event.charactersIgnoringModifiers == "," {
                navigation.push(.settings)
                return nil
            }
        }

        return event
    }

    private func filteredActions(for item: CommandItem) -> [CommandAction] {
        let trimmed = popoverState.actionPanelQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return item.allActions }
        return item.allActions.filter { action in
            FuzzyMatcher.bestScore(
                query: trimmed,
                title: action.title,
                subtitle: action.subtitle
            ) != nil
        }
    }

    // MARK: - Clipboard History Keyboard Handling

    private func handleClipboardKeyEvent(
        _ event: NSEvent,
        modifiers: NSEvent.ModifierFlags
    ) -> NSEvent? {
        // Escape: step back through stitch / diff anchor / search / app filter / route stack -> close panel.
        if event.keyCode == UInt16(kVK_Escape) {
            if popoverState.isStitchMode {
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
            } else if navigation.pop() {
                popoverState.focusTrigger = UUID()
            } else {
                closePanel()
            }
            return nil
        }

        let items = currentFilteredItems()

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

        // Cmd+Shift+Delete: clear clipboard history (reassigned from Cmd+K so Cmd+K stays Actions)
        if modifiers == [.command, .shift], event.keyCode == UInt16(kVK_Delete) {
            if !clipboardManager.history.isEmpty {
                clearHistory()
            }
            return nil
        }

        if modifiers == .command {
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

            if event.charactersIgnoringModifiers?.lowercased() == "d" {
                openQuickDiff()
                return nil
            }

            if event.charactersIgnoringModifiers?.lowercased() == "b" {
                clipboardManager.toggleQueueMode()
                return nil
            }

            if event.charactersIgnoringModifiers?.lowercased() == "s" {
                popoverState.isStitchMode.toggle()
                if !popoverState.isStitchMode {
                    popoverState.stitchedItemIDs = []
                }
                return nil
            }

            if event.keyCode == UInt16(kVK_Delete) {
                if items.indices.contains(popoverState.selectedIndex) {
                    deleteItem(items[popoverState.selectedIndex])
                }
                return nil
            }

            if event.charactersIgnoringModifiers == "," {
                navigation.push(.settings)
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
