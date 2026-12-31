import clAIppyCore
import SwiftUI

enum VaultServerTab: String, CaseIterable, Identifiable {
    case vault = "Secret Vault"
    case server = "Agent Server"

    var id: String { rawValue }
}

struct VaultDraft: Equatable {
    var name: String
    var value: String
    var note: String = ""
}

struct VaultAndServerView: View {
    @ObservedObject var clipboardManager: ClipboardManager
    @ObservedObject var secretVault: SecretVaultManager
    @ObservedObject var agentServer: AgentServerManager
    @ObservedObject var biometricAuth: BiometricAuthManager

    @State var selectedTab: VaultServerTab
    @State var draftName: String
    @State var draftValue: String
    @State var draftNote: String
    @State var isAddFormVisible: Bool

    let onBack: () -> Void
    let onCopyText: (String) -> Void
    let onRefocusPanel: () -> Void

    @State private var formError: String?
    @State private var feedbackMessage: String?
    @State private var revealedSecretName: String?
    @State private var revealedSecretValue: String?
    @State private var revealHideTask: Task<Void, Never>?

    init(
        clipboardManager: ClipboardManager,
        secretVault: SecretVaultManager,
        agentServer: AgentServerManager,
        biometricAuth: BiometricAuthManager,
        initialTab: VaultServerTab = .vault,
        draft: VaultDraft? = nil,
        onBack: @escaping () -> Void,
        onCopyText: @escaping (String) -> Void,
        onRefocusPanel: @escaping () -> Void = {}
    ) {
        self.clipboardManager = clipboardManager
        self.secretVault = secretVault
        self.agentServer = agentServer
        self.biometricAuth = biometricAuth
        self._selectedTab = State(initialValue: initialTab)
        self._draftName = State(initialValue: draft?.name ?? "")
        self._draftValue = State(initialValue: draft?.value ?? "")
        self._draftNote = State(initialValue: draft?.note ?? "")
        self._isAddFormVisible = State(initialValue: draft != nil)
        self.onBack = onBack
        self.onCopyText = onCopyText
        self.onRefocusPanel = onRefocusPanel
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if selectedTab == .vault {
                vaultContent
            } else {
                serverContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear {
            hideRevealedSecret()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                hideRevealedSecret()
                onBack()
            } label: {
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

            Picker("Section", selection: $selectedTab) {
                ForEach(VaultServerTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 210)

            Spacer()

            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Secret Vault Tab

    private var vaultContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("macOS Keychain Vault")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Encrypted in Keychain. Touch ID or macOS password required to reveal.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(isAddFormVisible ? "Hide" : "+ Add") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            isAddFormVisible.toggle()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }

                // Auto-vault copied LLM/API keys toggle
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Auto-Vault Copied API / LLM Keys")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("Automatically saves detected keys for MCP & `clAIppy secret get`")
                            .font(.system(size: 10))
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
                .padding(8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))

                if isAddFormVisible {
                    addSecretForm
                }

                if let authError = biometricAuth.lastError {
                    Text(authError)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                }

                if let vaultError = secretVault.lastError {
                    Text(vaultError)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red)
                }

                if secretVault.secrets.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.tertiary)
                        Text("No secrets stored yet")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("Copy any LLM/API key to auto-vault it, or click + Add above.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    VStack(spacing: 6) {
                        ForEach(secretVault.secrets) { summary in
                            vaultRow(summary)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private var addSecretForm: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField("Secret Name (e.g., OPENAI_API_KEY)", text: $draftName)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))

            SecureField("Secret Value", text: $draftValue)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))

            TextField("Optional Note (e.g., Personal dev key)", text: $draftNote)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))

            if let formError {
                Text(formError)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    formError = nil
                    draftName = ""
                    draftValue = ""
                    draftNote = ""
                    isAddFormVisible = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

                Button("Save to Keychain") {
                    saveDraftSecret()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(draftName.trimmingCharacters(in: .whitespaces).isEmpty || draftValue.isEmpty)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func vaultRow(_ summary: VaultSecretSummary) -> some View {
        let isRevealed = revealedSecretName == summary.name && revealedSecretValue != nil

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isRevealed ? "lock.open.fill" : "key.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(isRevealed ? Color.green : Color.orange)
                    .frame(width: 26, height: 26)
                    .background(
                        (isRevealed ? Color.green.opacity(0.14) : Color.orange.opacity(0.12)),
                        in: RoundedRectangle(cornerRadius: 6)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.name)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(summary.maskedPreview)
                            .font(.system(size: 10.5, design: .monospaced))
                        if let note = summary.note {
                            Text("·")
                            Text(note)
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                Spacer()

                Button {
                    if isRevealed {
                        hideRevealedSecret()
                    } else {
                        revealSecretWithTouchID(named: summary.name)
                    }
                } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "touchid")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isRevealed ? Color.green : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(biometricAuth.isAuthenticating)
                .help(isRevealed ? "Hide secret" : "Reveal secret with Touch ID / Password")

                Button {
                    if let entry = try? secretVault.get(name: summary.name) {
                        onCopyText(entry.value)
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Copy secret value to clipboard")

                Button {
                    if revealedSecretName == summary.name {
                        hideRevealedSecret()
                    }
                    try? secretVault.delete(name: summary.name)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Delete secret from Keychain")
            }

            if isRevealed, let value = revealedSecretValue {
                VStack(alignment: .leading, spacing: 4) {
                    Text(value)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.primary)
                        .textSelection(.enabled)
                        .lineLimit(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Text("Verified via Touch ID / Password · auto-hides in 15s")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Hide") {
                            hideRevealedSecret()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(7)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.green.opacity(0.30), lineWidth: 0.75)
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
    }

    private func revealSecretWithTouchID(named name: String) {
        Task { @MainActor in
            let ok = await biometricAuth.authenticate(
                reason: "display secret '\(name)' in cl(AI)ppy"
            )
            onRefocusPanel()
            guard ok else { return }

            if let entry = try? secretVault.get(name: name) {
                revealHideTask?.cancel()
                revealedSecretName = name
                revealedSecretValue = entry.value
                revealHideTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    if !Task.isCancelled && revealedSecretName == name {
                        hideRevealedSecret()
                    }
                }
            }
        }
    }

    private func hideRevealedSecret() {
        revealHideTask?.cancel()
        revealHideTask = nil
        revealedSecretName = nil
        revealedSecretValue = nil
    }

    private func saveDraftSecret() {
        do {
            try secretVault.set(name: draftName, value: draftValue, note: draftNote)
            formError = nil
            draftName = ""
            draftValue = ""
            draftNote = ""
            isAddFormVisible = false
        } catch {
            formError = error.localizedDescription
        }
    }

    // MARK: - Agent Server Tab

    private var serverContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Status & Toggle Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(agentServer.isRunning ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 8, height: 8)
                            Text(agentServer.isRunning ? "Listening on \(agentServer.baseURLString)" : "Agent Server Off")
                                .font(.system(size: 12, weight: .semibold))
                        }

                        Spacer()

                        Toggle(
                            "",
                            isOn: Binding(
                                get: { agentServer.isEnabled },
                                set: { agentServer.setEnabled($0) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }

                    Text("Loopback-only (`127.0.0.1`) REST + MCP server so local AI agents and scripts can search history or read/write Keychain secrets.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    if agentServer.isRunning {
                        Text("\(clipboardManager.history.count) clipboard items · \(agentServer.totalMCPToolCount) MCP tools · \(agentServer.totalMCPResourceCount) resources · \(agentServer.requestCount) reqs")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Enable above to expose \(clipboardManager.history.count) clipboard clips, visual captures, todos, and Keychain secrets over local MCP.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    if let error = agentServer.lastError {
                        Text(error)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                // Bearer Token Card
                VStack(alignment: .leading, spacing: 6) {
                    Text("BEARER TOKEN")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Text("••••••••••••\(agentServer.bearerToken.suffix(6))")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.primary)

                        Spacer()

                        Button("Copy") {
                            copySnippet(agentServer.bearerToken, label: "Token copied")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Rotate") {
                            agentServer.rotateToken()
                            showFeedback("Rotated Bearer token")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                // Quick Config Copy Buttons
                VStack(alignment: .leading, spacing: 6) {
                    Text("CONNECT AGENTS & LOCAL SCRIPTS")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Button("Copy MCP (HTTP)") {
                            copySnippet(agentServer.mcpHTTPConfigSnippet(), label: "MCP HTTP config copied")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Copy MCP (stdio)") {
                            copySnippet(agentServer.mcpStdioConfigSnippet(), label: "MCP stdio config copied")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Copy curl") {
                            copySnippet(agentServer.curlExampleSnippet(), label: "curl command copied")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.green)
                    }
                }

                // Endpoints & CLI Reference
                VStack(alignment: .leading, spacing: 4) {
                    Text("MCP TOOLS, RESOURCES & REST API")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    endpointLine("MCP", "get_clipboard_context", "Relevant clips + metadata + queue")
                    endpointLine("MCP", "get_latest_clipboard", "Current clipboard item & kinds")
                    endpointLine("MCP", "search_clipboard", "Keyword / app filter over history")
                    endpointLine("MCP", "search_memory", "Semantic clips, captures & notes")
                    endpointLine("MCP", "list/add/complete_todo", "Manage extracted tasks")
                    endpointLine("RES", "claippy://clipboard/*", "latest, context & queue resources")
                    endpointLine("RES", "claippy://captures/recent", "Tagged screenshots/GIFs + OCR")
                    endpointLine("GET", "/v1/context", "Ranked clipboard context JSON")
                    endpointLine("CLI", "clAIppy --mcp", "Stdio bridge for AI agents")
                }
                .padding(10)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(12)
        }
    }

    private func endpointLine(_ method: String, _ path: String, _ desc: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(method)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.accentColor)
                .frame(width: 68, alignment: .leading)
            Text(path)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            Text(desc)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func copySnippet(_ text: String, label: String) {
        onCopyText(text)
        showFeedback(label)
    }

    private func showFeedback(_ text: String) {
        feedbackMessage = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if feedbackMessage == text {
                feedbackMessage = nil
            }
        }
    }
}
