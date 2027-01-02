import CaptureKit
import clAIppyCore
import LauncherCore
import MemoryKit
import SwiftUI
import UtilitiesKit

struct SettingsView: View {
    @ObservedObject var clipboardManager: ClipboardManager
    @ObservedObject var launchAtLoginManager: LaunchAtLoginManager
    @ObservedObject var directPasteManager: DirectPasteManager
    @ObservedObject var agentServerManager: AgentServerManager
    @ObservedObject var commandRegistry: CommandRegistry
    @ObservedObject var memoryManager: MemoryManager
    @ObservedObject var windowManagerService: WindowManagerService
    @ObservedObject var state: PopoverState

    let onOpenIgnoredApps: () -> Void
    let onOpenVaultServer: () -> Void
    let onOpenAmbientAssistant: () -> Void
    let onOpenScriptsFolder: () -> Void
    let onBack: () -> Void

    @State private var purgeFeedback: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    launcherModulesSection
                    storageSection
                    behaviorSection
                    shortcutsAndLinksSection
                }
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Launcher Modules

    private var launcherModulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Launcher & Modules (⌥Space)")

            VStack(alignment: .leading, spacing: 8) {
                providerToggleRow(
                    title: "Applications",
                    subtitle: "Fuzzy-launch installed macOS apps",
                    icon: "square.grid.2x2",
                    providerID: AppLauncherProvider.providerID
                )
                Divider()
                providerToggleRow(
                    title: "Calculator & Converter",
                    subtitle: "Inline math, percentages, units & hex/binary",
                    icon: "function",
                    providerID: CalculatorProvider.providerID
                )
                Divider()
                providerToggleRow(
                    title: "Window Management",
                    subtitle: "Halves, quarters, thirds, multi-display & ⌃⌥ shortcuts",
                    icon: "macwindow.on.rectangle",
                    providerID: WindowManagerProvider.providerID
                )
                HStack {
                    Text("Global ⌃⌥ Window Shortcuts (← → ↑ ↓ ↵ C ⌫)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { windowManagerService.globalShortcutsEnabled },
                            set: { windowManagerService.setGlobalShortcutsEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }
                .padding(.leading, 24)
                Divider()
                HStack {
                    providerToggleRow(
                        title: "Script Commands",
                        subtitle: "Run custom .sh/.py/.swift scripts",
                        icon: "terminal",
                        providerID: ScriptCommandProvider.providerID
                    )
                    Button("Folder…", action: onOpenScriptsFolder)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                Divider()
                providerToggleRow(
                    title: "Screenshots & GIFs",
                    subtitle: "Area/screen capture, Gifox-style GIFs & Vision OCR",
                    icon: "camera.viewfinder",
                    providerID: CaptureCommandProvider.providerID
                )
                Divider()
                providerToggleRow(
                    title: "Memory, Voice & Todos",
                    subtitle: "Local semantic search, voice brain-dump & reminders",
                    icon: "brain.head.profile",
                    providerID: MemoryCommandProvider.providerID
                )
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Ollama Local LLM Fallback")
                            .font(.system(size: 12))
                        Text("Use localhost Ollama when Apple FoundationModels isn't available")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { memoryManager.llmConfig.useOllamaFallback },
                            set: { enabled in
                                var cfg = memoryManager.llmConfig
                                cfg.useOllamaFallback = enabled
                                memoryManager.saveLLMConfig(cfg)
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                if memoryManager.llmConfig.useOllamaFallback {
                    HStack(spacing: 6) {
                        TextField(
                            "http://127.0.0.1:11434",
                            text: Binding(
                                get: { memoryManager.llmConfig.ollamaEndpoint },
                                set: { val in
                                    var cfg = memoryManager.llmConfig
                                    cfg.ollamaEndpoint = val
                                    memoryManager.saveLLMConfig(cfg)
                                }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))

                        TextField(
                            "llama3.2",
                            text: Binding(
                                get: { memoryManager.llmConfig.ollamaModel },
                                set: { val in
                                    var cfg = memoryManager.llmConfig
                                    cfg.ollamaModel = val
                                    memoryManager.saveLLMConfig(cfg)
                                }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 96)
                    }
                }

                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Center Clipboard Window")
                            .font(.system(size: 12))
                        Text("Open ⌘⇧V centered on screen instead of under the menu bar")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { state.centerClipboardPopover },
                            set: { state.setCenterClipboardPopover($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                Text("Shortcuts: ⌥Space Launcher · ⌘⇧V Clipboard · ⌘⇧B Queue · ⌘⇧T Brain-Dump · ⌘⇧G GIF · ⌘K Actions")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func providerToggleRow(
        title: String,
        subtitle: String,
        icon: String,
        providerID: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(
                "",
                isOn: Binding(
                    get: { commandRegistry.isProviderEnabled(providerID) },
                    set: { commandRegistry.setProvider(providerID, enabled: $0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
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

            Text("Settings")
                .font(.system(size: 12, weight: .semibold))

            Spacer()

            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Storage & Retention

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Storage & Retention")

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Save History Across Restarts")
                            .font(.system(size: 12, weight: .medium))
                        Text("Stores non-secret history locally on disk")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { clipboardManager.persistHistory },
                            set: { clipboardManager.setPersistHistory($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                Divider()

                HStack {
                    Label("Keep Images For", systemImage: "photo")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker(
                        "Keep Images For",
                        selection: Binding(
                            get: { clipboardManager.imageRetention },
                            set: { clipboardManager.setImageRetention($0) }
                        )
                    ) {
                        ForEach(RetentionPeriod.allCases) { period in
                            Text(period.label).tag(period)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 112)
                }

                HStack {
                    Label("Keep Text & Files For", systemImage: "doc.plaintext")
                        .font(.system(size: 11.5))
                    Spacer()
                    Picker(
                        "Keep Text & Files For",
                        selection: Binding(
                            get: { clipboardManager.itemRetention },
                            set: { clipboardManager.setItemRetention($0) }
                        )
                    ) {
                        ForEach(RetentionPeriod.allCases) { period in
                            Text(period.label).tag(period)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 112)
                }

                Divider()

                HStack {
                    Text(
                        clipboardManager.persistHistory
                            ? "Disk usage: \(clipboardManager.historyDiskUsageString)"
                            : "In-memory only (not saved to disk)"
                    )
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                    Spacer()

                    Button("Purge Expired") {
                        let before = clipboardManager.history.count
                        clipboardManager.purgeExpiredItems()
                        let removed = before - clipboardManager.history.count
                        purgeFeedback = removed == 0
                            ? "Nothing expired"
                            : "Removed \(removed) expired \(removed == 1 ? "item" : "items")"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if let purgeFeedback {
                    Text(purgeFeedback)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Text("Detected secrets are never written to disk. Use Keychain Vault to save secrets permanently.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - Behavior & Startup

    private var behaviorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Behavior & Startup")

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Launch at Login")
                        .font(.system(size: 12))
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { launchAtLoginManager.isEnabled },
                            set: { launchAtLoginManager.setEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .disabled(!launchAtLoginManager.isSupportedInCurrentEnvironment)
                }

                if !launchAtLoginManager.isSupportedInCurrentEnvironment {
                    Text("Requires running packaged clAIppy.app.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else if launchAtLoginManager.requiresApproval {
                    Text("Approve cl(AI)ppy in System Settings → General → Login Items.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                }

                Divider()

                HStack {
                    Text("Direct Paste")
                        .font(.system(size: 12))
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { directPasteManager.isEnabled },
                            set: { directPasteManager.setEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                if directPasteManager.isEnabled && !directPasteManager.hasAccessibilityPermission {
                    HStack {
                        Text("Accessibility access required.")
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

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("60s Secret Shield Auto-Expire")
                            .font(.system(size: 12))
                        Text("Automatically purge detected API keys & tokens after 60s")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { clipboardManager.autoExpireSecrets },
                            set: { clipboardManager.setAutoExpireSecrets($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Auto-Vault Copied API / LLM Keys")
                            .font(.system(size: 12))
                        Text("Save detected keys to Keychain for MCP & local CLI (Touch ID to view)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { clipboardManager.autoVaultSecrets },
                            set: { clipboardManager.setAutoVaultSecrets($0) }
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

    // MARK: - Quick Links

    private var shortcutsAndLinksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Privacy & Agent Access")

            VStack(spacing: 4) {
                Button(action: onOpenAmbientAssistant) {
                    HStack {
                        Label("Always-On Quiet Assistant", systemImage: "sparkles")
                            .font(.system(size: 12))
                        Spacer()
                        Text("Sensors & Digest")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button(action: onOpenIgnoredApps) {
                    HStack {
                        Label("Ignored Apps", systemImage: "nosign")
                            .font(.system(size: 12))
                        Spacer()
                        Text("\(clipboardManager.ignoredApps.count)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button(action: onOpenVaultServer) {
                    HStack {
                        Label("Secret Vault & Agent Server", systemImage: "key.fill")
                            .font(.system(size: 12))
                        Spacer()
                        Text(agentServerManager.isRunning ? "Running" : "Off")
                            .font(.system(size: 11))
                            .foregroundStyle(agentServerManager.isRunning ? Color.green : Color.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}
