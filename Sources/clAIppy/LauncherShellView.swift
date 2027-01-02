import CaptureKit
import clAIppyCore
import LauncherCore
import MemoryKit
import SwiftUI
import UtilitiesKit

struct LauncherShellView: View {
    @ObservedObject var navigation: NavigationController
    @ObservedObject var registry: CommandRegistry
    @ObservedObject var clipboardManager: ClipboardManager
    @ObservedObject var captureManager: CaptureManager
    @ObservedObject var memoryManager: MemoryManager
    @ObservedObject var ambientCoordinator: AmbientAssistantCoordinator
    @ObservedObject var windowManagerService: WindowManagerService
    @ObservedObject var secretVaultManager: SecretVaultManager
    @ObservedObject var agentServerManager: AgentServerManager
    @ObservedObject var biometricAuthManager: BiometricAuthManager
    @ObservedObject var launchAtLoginManager: LaunchAtLoginManager
    @ObservedObject var directPasteManager: DirectPasteManager
    @ObservedObject var state: PopoverState

    let onExecuteCommandAction: (CommandAction, CommandItem) -> Void
    let onOpenLauncherWithQuery: (String) -> Void
    let onCaptureArea: () -> Void
    let onToggleGIF: () -> Void
    let onApplyWindowPreset: (WindowLayoutPreset, pid_t?) -> Void
    let defaultWindowTargetApp: () -> NSRunningApplication?
    let onSelectItem: (ClipboardItem) -> Void
    let onSelectRedacted: (ClipboardItem) -> Void
    let onKeepSecret: (ClipboardItem) -> Void
    let onDeleteItem: (ClipboardItem) -> Void
    let onPopNextQueue: () -> Void
    let onStartQuickDiff: () -> Void
    let onCopyTransformedText: (String) -> Void
    let onCopyWithoutDismissing: (String) -> Void
    let onRefocusPanel: () -> Void
    let onCompleteStitch: () -> Void
    let onClearHistory: () -> Void
    let onOpenScriptsFolder: () -> Void
    let onQuit: () -> Void

    var body: some View {
        Group {
            switch navigation.current {
            case .root:
                CommandPaletteView(
                    registry: registry,
                    state: state,
                    onExecuteAction: onExecuteCommandAction,
                    onOpenClipboard: {
                        navigation.push(.clipboardHistory)
                        state.focusTrigger = UUID()
                    },
                    onOpenSettings: {
                        navigation.push(.settings)
                    }
                )

            case .menuBarHub:
                MenuBarHubView(
                    clipboardManager: clipboardManager,
                    captureManager: captureManager,
                    memoryManager: memoryManager,
                    ambientCoordinator: ambientCoordinator,
                    agentServerManager: agentServerManager,
                    onOpenLauncher: onOpenLauncherWithQuery,
                    onOpenRoute: { route in
                        navigation.push(route)
                        state.focusTrigger = UUID()
                    },
                    onCaptureArea: onCaptureArea,
                    onToggleGIF: onToggleGIF,
                    onSelectClip: onSelectItem,
                    onQuit: onQuit
                )

            case .clipboardHistory:
                ClipboardPopoverView(
                    clipboardManager: clipboardManager,
                    secretVaultManager: secretVaultManager,
                    agentServerManager: agentServerManager,
                    biometricAuthManager: biometricAuthManager,
                    launchAtLoginManager: launchAtLoginManager,
                    directPasteManager: directPasteManager,
                    state: state,
                    showLauncherBackButton: navigation.canPop,
                    onBackToLauncher: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    },
                    onOpenRoute: { route in
                        navigation.push(route)
                    },
                    onSelectItem: onSelectItem,
                    onSelectRedacted: onSelectRedacted,
                    onKeepSecret: onKeepSecret,
                    onDeleteItem: onDeleteItem,
                    onPopNextQueue: onPopNextQueue,
                    onStartQuickDiff: onStartQuickDiff,
                    onCopyTransformedText: onCopyTransformedText,
                    onCopyWithoutDismissing: onCopyWithoutDismissing,
                    onRefocusPanel: onRefocusPanel,
                    onCompleteStitch: onCompleteStitch,
                    onClearHistory: onClearHistory,
                    onQuit: onQuit
                )

            case .ambientAssistant:
                AmbientSettingsView(
                    coordinator: ambientCoordinator,
                    voiceListener: ambientCoordinator.voiceListener,
                    typingObserver: ambientCoordinator.typingObserver,
                    memoryManager: memoryManager,
                    onOpenTodos: {
                        navigation.push(.todosInbox)
                    },
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    }
                )

            case .windowManager:
                WindowManagerView(
                    windowManager: windowManagerService,
                    defaultTargetApp: defaultWindowTargetApp(),
                    onApplyPreset: onApplyWindowPreset,
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    }
                )

            case .visualMemory(let selectedID):
                VisualMemoryView(
                    captureManager: captureManager,
                    memoryManager: memoryManager,
                    initialSelectedAssetID: selectedID,
                    onCaptureArea: onCaptureArea,
                    onToggleGIF: onToggleGIF,
                    onCopyText: onCopyTransformedText,
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    }
                )

            case .brainDump:
                BrainDumpView(
                    memoryManager: memoryManager,
                    voiceService: memoryManager.voiceService,
                    onOpenTodos: {
                        navigation.push(.todosInbox)
                    },
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    }
                )

            case .todosInbox:
                TodosInboxView(
                    memoryManager: memoryManager,
                    onOpenBrainDump: {
                        navigation.push(.brainDump)
                    },
                    onOpenAmbientSettings: {
                        navigation.push(.ambientAssistant)
                    },
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    }
                )

            case .scriptOutput(let title, let output, let exitCode, let scriptPath):
                ScriptOutputView(
                    title: title,
                    output: output,
                    exitCode: exitCode,
                    scriptPath: scriptPath,
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    },
                    onCopyOutput: { text in
                        onCopyTransformedText(text)
                    }
                )

            case .diff:
                if let diffPair = state.activeDiff {
                    ClipboardDiffView(
                        older: diffPair.older,
                        newer: diffPair.newer,
                        onSwap: { state.activeDiff = diffPair.swapped() },
                        onBack: {
                            state.activeDiff = nil
                            navigation.pop()
                            state.focusTrigger = UUID()
                        },
                        onCopyText: onCopyTransformedText
                    )
                } else {
                    Color.clear.onAppear { navigation.pop() }
                }

            case .aiTransform:
                if let aiRequest = state.activeAITransform {
                    AITransformView(
                        item: aiRequest.item,
                        selectedPreset: aiRequest.preset,
                        onBack: {
                            state.activeAITransform = nil
                            navigation.pop()
                            state.focusTrigger = UUID()
                        },
                        onCopyText: onCopyTransformedText
                    )
                } else {
                    Color.clear.onAppear { navigation.pop() }
                }

            case .ignoredApps:
                IgnoredAppsView(
                    clipboardManager: clipboardManager,
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    }
                )

            case .vault(let tabName):
                VaultAndServerView(
                    clipboardManager: clipboardManager,
                    secretVault: secretVaultManager,
                    agentServer: agentServerManager,
                    biometricAuth: biometricAuthManager,
                    initialTab: tabName == "server" ? .server : .vault,
                    draft: state.vaultDraft,
                    onBack: {
                        state.vaultDraft = nil
                        navigation.pop()
                        state.focusTrigger = UUID()
                    },
                    onCopyText: onCopyWithoutDismissing,
                    onRefocusPanel: onRefocusPanel
                )

            case .settings:
                SettingsView(
                    clipboardManager: clipboardManager,
                    launchAtLoginManager: launchAtLoginManager,
                    directPasteManager: directPasteManager,
                    agentServerManager: agentServerManager,
                    commandRegistry: registry,
                    memoryManager: memoryManager,
                    windowManagerService: windowManagerService,
                    state: state,
                    onOpenIgnoredApps: {
                        navigation.push(.ignoredApps)
                    },
                    onOpenVaultServer: {
                        state.vaultDraft = nil
                        navigation.push(.vault(initialTab: "server"))
                    },
                    onOpenAmbientAssistant: {
                        navigation.push(.ambientAssistant)
                    },
                    onOpenScriptsFolder: onOpenScriptsFolder,
                    onBack: {
                        navigation.pop()
                        state.focusTrigger = UUID()
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
