import Foundation
import LauncherCore

/// Bridges cl(AI)ppy's ClipboardManager, Secret Shield, Diff, Vault, and Settings
/// into the unified Command Palette.
public final class ClipboardCommandProvider: CommandProvider, @unchecked Sendable {
    public static let providerID = "claippy.clipboard"

    public let id: String = ClipboardCommandProvider.providerID
    public let displayName: String = "Clipboard & cl(AI)ppy"
    public let icon: CommandIcon = .sfSymbol("doc.on.clipboard")
    public let priority: Int = 85

    private let clipboardManager: ClipboardManager
    private let onSelectItem: @MainActor @Sendable (ClipboardItem, Bool) -> Void
    private let onOpenQuickDiff: @MainActor @Sendable () -> Void

    public init(
        clipboardManager: ClipboardManager,
        onSelectItem: @escaping @MainActor @Sendable (ClipboardItem, Bool) -> Void = { _, _ in },
        onOpenQuickDiff: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.clipboardManager = clipboardManager
        self.onSelectItem = onSelectItem
        self.onOpenQuickDiff = onOpenQuickDiff
    }

    public func results(for query: String) async -> [CommandItem] {
        await MainActor.run {
            buildResultsOnMainActor(for: query)
        }
    }

    @MainActor
    private func buildResultsOnMainActor(for query: String) -> [CommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [CommandItem] = []

        // 1. Core cl(AI)ppy Commands
        let builtIns = makeBuiltInCommands(query: trimmed)
        items.append(contentsOf: builtIns)

        // 2. Inline Clipboard History matches (when typing a search query)
        if !trimmed.isEmpty {
            let matches = clipboardManager.filteredHistory(matching: trimmed).prefix(5)
            for (idx, clip) in matches.enumerated() {
                let displayTitle = clip.safePreviewTitle
                let matchInfo = FuzzyMatcher.bestScore(
                    query: trimmed,
                    title: displayTitle,
                    subtitle: clip.sourceAppName,
                    keywords: [clip.pipeAnalysis?.badgeLabel ?? "", clip.secretInfo?.kindLabel ?? ""].filter { !$0.isEmpty }
                )
                let score = max(320, (matchInfo?.score ?? 380)) - Double(idx) * 8
                items.append(
                    makeInlineClipItem(
                        clip: clip,
                        displayTitle: displayTitle,
                        score: score,
                        matchedOffsets: matchInfo?.titleOffsets ?? []
                    )
                )
            }
        }

        return items
    }

    @MainActor
    private func makeBuiltInCommands(query: String) -> [CommandItem] {
        struct BuiltInSpec {
            let id: String
            let title: String
            let subtitle: String
            let keywords: [String]
            let icon: String
            let badge: String?
            let defaultScore: Double
            let action: CommandAction
        }

        let manager = clipboardManager
        let diffHandler = onOpenQuickDiff
        let count = manager.history.count
        let queueActive = manager.isQueueModeEnabled
        let queueCount = manager.queue.count

        let specs: [BuiltInSpec] = [
            BuiltInSpec(
                id: "cmd.clipboard.history",
                title: "Clipboard History",
                subtitle: count == 0 ? "Open clipboard manager" : "\(count) saved \(count == 1 ? "clip" : "clips")",
                keywords: ["clipboard", "paste", "history", "clips", "copy", "claippy"],
                icon: "doc.on.clipboard.fill",
                badge: "⌘⇧V",
                defaultScore: 140,
                action: CommandAction(
                    id: "cmd.clipboard.history.open",
                    title: "Open Clipboard History",
                    icon: "doc.on.clipboard.fill",
                    shortcutDisplay: "↵"
                ) {
                    .navigate(.clipboardHistory)
                }
            ),
            BuiltInSpec(
                id: "cmd.clipboard.diff",
                title: "Instant Clipboard Diff",
                subtitle: "Compare your latest two text clips side by side",
                keywords: ["diff", "compare", "clipboard", "changes", "patch"],
                icon: "arrow.left.arrow.right.square",
                badge: "⌘D",
                defaultScore: 110,
                action: CommandAction(
                    id: "cmd.clipboard.diff.open",
                    title: "Open Instant Diff",
                    icon: "arrow.left.arrow.right.square",
                    shortcutDisplay: "↵"
                ) {
                    diffHandler()
                    return .keepOpen(toast: nil)
                }
            ),
            BuiltInSpec(
                id: "cmd.clipboard.queue",
                title: queueActive ? "Disable Copy-Queue Mode" : "Enable Copy-Queue Mode",
                subtitle: queueCount > 0 ? "\(queueCount) queued · ⌘⇧B to paste next" : "FIFO batch copy & paste queue",
                keywords: ["queue", "fifo", "batch", "copy", "paste"],
                icon: queueActive ? "tray.and.arrow.down.fill" : "tray.and.arrow.down",
                badge: queueCount > 0 ? "\(queueCount) queued" : "⌘B",
                defaultScore: 95,
                action: CommandAction(
                    id: "cmd.clipboard.queue.toggle",
                    title: queueActive ? "Disable Queue Mode" : "Enable Queue Mode",
                    icon: "tray.and.arrow.down",
                    shortcutDisplay: "↵"
                ) {
                    manager.toggleQueueMode()
                    let status = manager.isQueueModeEnabled ? "Copy-Queue enabled" : "Copy-Queue disabled"
                    return .keepOpen(toast: status)
                }
            ),
            BuiltInSpec(
                id: "cmd.vault.open",
                title: "Secret Vault",
                subtitle: "Keychain-backed API keys & Touch ID reveal",
                keywords: ["secret", "vault", "keychain", "api", "key", "token", "touch id", "password"],
                icon: "key.fill",
                badge: "Vault",
                defaultScore: 90,
                action: CommandAction(
                    id: "cmd.vault.open.action",
                    title: "Open Secret Vault",
                    icon: "key.fill",
                    shortcutDisplay: "↵"
                ) {
                    .navigate(.vault(initialTab: "vault"))
                }
            ),
            BuiltInSpec(
                id: "cmd.agent.server",
                title: "Local Agent & MCP Server",
                subtitle: "Configure loopback REST + MCP endpoint",
                keywords: ["mcp", "agent", "server", "rest", "api", "local", "claude", "cursor"],
                icon: "network",
                badge: "MCP",
                defaultScore: 80,
                action: CommandAction(
                    id: "cmd.agent.server.open",
                    title: "Open Agent Server",
                    icon: "network",
                    shortcutDisplay: "↵"
                ) {
                    .navigate(.vault(initialTab: "server"))
                }
            ),
            BuiltInSpec(
                id: "cmd.ignored.apps",
                title: "Ignored Apps",
                subtitle: "Apps excluded from clipboard monitoring",
                keywords: ["ignore", "privacy", "exclude", "1password", "keychain", "apps"],
                icon: "nosign",
                badge: nil,
                defaultScore: 55,
                action: CommandAction(
                    id: "cmd.ignored.apps.open",
                    title: "Manage Ignored Apps",
                    icon: "nosign",
                    shortcutDisplay: "↵"
                ) {
                    .navigate(.ignoredApps)
                }
            ),
            BuiltInSpec(
                id: "cmd.settings",
                title: "cl(AI)ppy Settings",
                subtitle: "Launcher modules, retention, startup, Direct Paste",
                keywords: ["settings", "preferences", "config", "retention", "login", "hotkey"],
                icon: "gearshape.fill",
                badge: "⌘,",
                defaultScore: 50,
                action: CommandAction(
                    id: "cmd.settings.open",
                    title: "Open Settings",
                    icon: "gearshape.fill",
                    shortcutDisplay: "↵"
                ) {
                    .navigate(.settings)
                }
            ),
        ]

        if query.isEmpty {
            return specs.map { spec in
                CommandItem(
                    id: spec.id,
                    providerID: id,
                    sectionTitle: "Commands",
                    title: spec.title,
                    subtitle: spec.subtitle,
                    keywords: spec.keywords,
                    icon: .sfSymbol(spec.icon),
                    badge: spec.badge,
                    score: spec.defaultScore,
                    primaryAction: spec.action
                )
            }
        }

        var matched: [CommandItem] = []
        for spec in specs {
            guard let m = FuzzyMatcher.bestScore(
                query: query,
                title: spec.title,
                subtitle: spec.subtitle,
                keywords: spec.keywords
            ) else { continue }

            matched.append(
                CommandItem(
                    id: spec.id,
                    providerID: id,
                    sectionTitle: "Commands",
                    title: spec.title,
                    subtitle: spec.subtitle,
                    keywords: spec.keywords,
                    icon: .sfSymbol(spec.icon),
                    badge: spec.badge,
                    score: m.score,
                    matchedTitleOffsets: m.titleOffsets,
                    primaryAction: spec.action
                )
            )
        }
        return matched
    }

    @MainActor
    private func makeInlineClipItem(
        clip: ClipboardItem,
        displayTitle: String,
        score: Double,
        matchedOffsets: [Int]
    ) -> CommandItem {
        let manager = clipboardManager
        let selectHandler = onSelectItem

        let icon: CommandIcon
        if let color = clip.detectedColor {
            icon = .colorSwatch(
                red: color.red,
                green: color.green,
                blue: color.blue,
                alpha: color.alpha
            )
        } else if clip.isSecret {
            icon = .sfSymbol("lock.shield.fill")
        } else {
            switch clip.content {
            case .text:
                icon = .sfSymbol("doc.plaintext")
            case .image:
                icon = .sfSymbol("photo")
            case .files(let urls):
                if let first = urls.first {
                    icon = .filePath(first.path)
                } else {
                    icon = .sfSymbol("folder")
                }
            }
        }

        let primaryAction = CommandAction(
            id: "clip.select.\(clip.id.uuidString)",
            title: "Copy / Paste Clip",
            icon: "doc.on.clipboard",
            shortcutDisplay: "↵"
        ) {
            selectHandler(clip, false)
            return .dismiss
        }

        var secondary: [CommandAction] = []

        if clip.isSecret {
            secondary.append(
                CommandAction(
                    id: "clip.redacted.\(clip.id.uuidString)",
                    title: "Paste Redacted",
                    subtitle: "Safe masked version for chat or AI",
                    icon: "eye.slash",
                    shortcutDisplay: "⌥↵"
                ) {
                    selectHandler(clip, true)
                    return .dismiss
                }
            )
            secondary.append(
                CommandAction(
                    id: "clip.keepSecret.\(clip.id.uuidString)",
                    title: "Keep Secret (Cancel 60s Timer)",
                    icon: "pin"
                ) {
                    manager.keepSecret(clip)
                    return .keepOpen(toast: "Secret kept")
                }
            )
        }

        for transform in clip.transformOptions.prefix(4) {
            let output = transform.output
            secondary.append(
                CommandAction(
                    id: "clip.pipe.\(clip.id.uuidString).\(transform.id)",
                    title: transform.title,
                    icon: transform.systemImage
                ) {
                    .copyAndPaste(output)
                }
            )
        }

        secondary.append(
            CommandAction(
                id: "clip.delete.\(clip.id.uuidString)",
                title: "Delete Clip",
                icon: "trash",
                shortcutDisplay: "⌘⌫",
                isDestructive: true
            ) {
                manager.remove(clip)
                return .keepOpen(toast: "Clip deleted")
            }
        )

        let preview: CommandPreview
        if clip.isSecret {
            preview = .keyValue(
                title: clip.secretInfo?.kindLabel ?? "Secret",
                subtitle: "Masked by Secret Shield",
                pairs: [
                    PreviewKeyValue(label: "Preview", value: displayTitle),
                    PreviewKeyValue(label: "Source", value: clip.sourceAppName ?? "Unknown"),
                ]
            )
        } else if let color = clip.detectedColor {
            preview = .color(
                hex: color.hexString,
                rgb: color.rgbString,
                hsl: color.hslString,
                red: color.red,
                green: color.green,
                blue: color.blue,
                alpha: color.alpha
            )
        } else if let text = clip.content.textValue {
            preview = .text(
                title: clip.sourceAppName ?? "Clipboard Text",
                body: String(text.prefix(1200)),
                monospace: clip.pipeAnalysis?.badgeLabel == "JSON" || text.contains("\n")
            )
        } else {
            preview = .keyValue(
                title: displayTitle,
                subtitle: clip.content.detailSummary,
                pairs: [
                    PreviewKeyValue(label: "Source", value: clip.sourceAppName ?? "Unknown"),
                ]
            )
        }

        let badge = clip.isSecret
            ? (clip.secretInfo?.kindLabel ?? "Secret")
            : (clip.pipeAnalysis?.badgeLabel ?? clip.sourceAppName)

        return CommandItem(
            id: "clip.\(clip.id.uuidString)",
            providerID: id,
            sectionTitle: "Clipboard",
            title: displayTitle,
            subtitle: clip.sourceAppName ?? clip.content.detailSummary,
            icon: icon,
            badge: badge,
            score: score,
            matchedTitleOffsets: matchedOffsets,
            preview: preview,
            primaryAction: primaryAction,
            secondaryActions: secondary
        )
    }
}
