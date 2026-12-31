import AppKit
import CaptureKit
import Foundation
import LauncherCore

/// Coordinates local semantic visual/text memory, voice & typed brain-dumps,
/// local LLM todo extraction, and Apple Reminders export.
@MainActor
public final class MemoryManager: ObservableObject {
    private static let useOllamaKey = "com.claippy.memory.useOllama"
    private static let ollamaEndpointKey = "com.claippy.memory.ollamaEndpoint"
    private static let ollamaModelKey = "com.claippy.memory.ollamaModel"

    @Published public private(set) var recentDocuments: [MemoryDocument] = []
    @Published public private(set) var todos: [TodoItem] = []
    @Published public private(set) var isExtractingThoughts: Bool = false
    @Published public var llmConfig: LocalLLMConfig

    public let store: MemoryStore
    public let voiceService: VoiceCaptureService
    private let remindersBridge: RemindersBridge
    private let userDefaults: UserDefaults

    public init(
        store: MemoryStore? = nil,
        voiceService: VoiceCaptureService? = nil,
        remindersBridge: RemindersBridge = RemindersBridge(),
        userDefaults: UserDefaults = .standard
    ) {
        if let store {
            self.store = store
        } else if let diskStore = try? MemoryStore() {
            self.store = diskStore
        } else {
            self.store = try! MemoryStore(databasePath: ":memory:")
        }
        self.voiceService = voiceService ?? VoiceCaptureService()
        self.remindersBridge = remindersBridge
        self.userDefaults = userDefaults

        self.llmConfig = LocalLLMConfig(
            useAppleFoundationModels: true,
            useOllamaFallback: userDefaults.bool(forKey: Self.useOllamaKey),
            ollamaEndpoint: userDefaults.string(forKey: Self.ollamaEndpointKey) ?? "http://127.0.0.1:11434",
            ollamaModel: userDefaults.string(forKey: Self.ollamaModelKey) ?? "llama3.2"
        )

        refresh()
    }

    public func saveLLMConfig(_ updated: LocalLLMConfig) {
        llmConfig = updated
        userDefaults.set(updated.useOllamaFallback, forKey: Self.useOllamaKey)
        userDefaults.set(updated.ollamaEndpoint, forKey: Self.ollamaEndpointKey)
        userDefaults.set(updated.ollamaModel, forKey: Self.ollamaModelKey)
    }

    public func refresh() {
        recentDocuments = store.listDocuments(limit: 120)
        todos = store.listTodos(limit: 200)
    }

    // MARK: - Indexing

    public func indexCapturedAsset(_ asset: CapturedAsset) {
        let doc = MemoryDocument(
            id: "asset:\(asset.id.uuidString)",
            kind: asset.kind == .gif ? .gif : .screenshot,
            title: asset.label,
            body: asset.ocrText,
            tags: asset.tags,
            filePath: asset.filePath,
            sourceApp: asset.sourceAppName,
            createdAt: asset.createdAt
        )
        try? store.upsert(document: doc)
        refresh()
    }

    public func removeCapturedAsset(id: UUID) {
        try? store.deleteDocument(id: "asset:\(id.uuidString)")
        refresh()
    }

    public func indexClipboardText(
        _ text: String,
        id: UUID,
        sourceApp: String?,
        tags: [String] = [],
        createdAt: Date = Date()
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return }
        let title = String(trimmed.split(whereSeparator: \.isNewline).first ?? Substring(trimmed.prefix(80)))
        var mergedTags = tags
        if let app = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            mergedTags.append(app.lowercased().replacingOccurrences(of: " ", with: "-"))
        }
        var seen: Set<String> = []
        let uniqueTags = mergedTags.filter { !$0.isEmpty && seen.insert($0).inserted }

        let doc = MemoryDocument(
            id: "clip:\(id.uuidString)",
            kind: .clipboard,
            title: String(title.prefix(80)),
            body: String(trimmed.prefix(4000)),
            tags: uniqueTags,
            filePath: nil,
            sourceApp: sourceApp,
            createdAt: createdAt
        )
        try? store.upsert(document: doc)
        recentDocuments = store.listDocuments(limit: 120)
    }

    public func indexClipboardFiles(
        _ paths: [String],
        id: UUID,
        sourceApp: String?,
        tags: [String] = ["files"],
        createdAt: Date = Date()
    ) {
        guard !paths.isEmpty else { return }
        let firstName = URL(fileURLWithPath: paths[0]).lastPathComponent
        let title = paths.count == 1 ? firstName : "\(firstName) + \(paths.count - 1) more"
        let doc = MemoryDocument(
            id: "clip:\(id.uuidString)",
            kind: .clipboard,
            title: title,
            body: paths.joined(separator: "\n"),
            tags: tags,
            filePath: paths.first,
            sourceApp: sourceApp,
            createdAt: createdAt
        )
        try? store.upsert(document: doc)
        recentDocuments = store.listDocuments(limit: 120)
    }

    public func search(query: String, kind: MemoryDocumentKind? = nil, limit: Int = 25) -> [MemorySearchHit] {
        store.searchDocuments(query: query, kind: kind, limit: limit)
    }

    // MARK: - Thought Capture & Local LLM Todo Extraction

    @discardableResult
    public func captureThought(
        _ rawText: String,
        sourceKind: MemoryDocumentKind = .thought
    ) async -> ExtractedThoughts {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ExtractedThoughts(summary: "", todos: [], tags: [], backendUsed: "Empty")
        }

        isExtractingThoughts = true
        defer { isExtractingThoughts = false }

        let extracted = await LocalLLMThoughtExtractor.extract(from: trimmed, config: llmConfig)

        let doc = MemoryDocument(
            id: "thought:\(UUID().uuidString)",
            kind: sourceKind,
            title: extracted.summary.isEmpty ? String(trimmed.prefix(80)) : extracted.summary,
            body: trimmed,
            tags: extracted.tags,
            filePath: nil,
            sourceApp: "cl(AI)ppy"
        )
        try? store.upsert(document: doc)

        // Insert deduplicated Suggested Todos
        for draft in extracted.todos {
            if !isDuplicateTodoTitle(draft.title) {
                let todo = TodoItem(
                    title: draft.title,
                    notes: extracted.summary,
                    status: .suggested,
                    dueHint: draft.dueHint,
                    sourceKind: sourceKind,
                    sourceExcerpt: String(trimmed.prefix(240)),
                    tags: draft.tags.isEmpty ? extracted.tags : draft.tags
                )
                try? store.upsert(todo: todo)
            }
        }

        refresh()
        return extracted
    }

    // MARK: - Todo Inbox Management

    public var suggestedTodos: [TodoItem] {
        todos.filter { $0.status == .suggested }
    }

    public var activeTodos: [TodoItem] {
        todos.filter { $0.status == .active }
    }

    public var completedTodos: [TodoItem] {
        todos.filter { $0.status == .completed }
    }

    public var openTodoCount: Int {
        suggestedTodos.count + activeTodos.count
    }

    @discardableResult
    public func addManualTodo(title: String, dueHint: String? = nil, tags: [String] = []) -> TodoItem? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let todo = TodoItem(
            title: clean,
            status: .active,
            dueHint: dueHint?.trimmingCharacters(in: .whitespacesAndNewlines),
            sourceKind: .thought,
            tags: tags
        )
        try? store.upsert(todo: todo)
        refresh()
        return todo
    }

    public func acceptSuggestedTodo(_ todo: TodoItem) {
        var updated = todo
        updated.status = .active
        updated.updatedAt = Date()
        try? store.upsert(todo: updated)
        refresh()
    }

    public func toggleComplete(_ todo: TodoItem) {
        var updated = todo
        updated.status = (todo.status == .completed) ? .active : .completed
        updated.updatedAt = Date()
        try? store.upsert(todo: updated)
        refresh()
    }

    public func dismissTodo(_ todo: TodoItem) {
        var updated = todo
        updated.status = .dismissed
        updated.updatedAt = Date()
        try? store.upsert(todo: updated)
        refresh()
    }

    public func deleteTodo(_ todo: TodoItem) {
        try? store.deleteTodo(id: todo.id)
        refresh()
    }

    public func exportToAppleReminders(_ todo: TodoItem) async throws {
        let identifier = try await remindersBridge.createReminder(for: todo)
        var updated = todo
        updated.status = .active
        updated.reminderIdentifier = identifier
        updated.updatedAt = Date()
        try? store.upsert(todo: updated)
        refresh()
    }

    private func isDuplicateTodoTitle(_ candidate: String) -> Bool {
        let candidateTokens = normalizedTokenSet(candidate)
        guard !candidateTokens.isEmpty else { return true }

        for existing in todos where existing.status == .suggested || existing.status == .active {
            if existing.title.caseInsensitiveCompare(candidate) == .orderedSame {
                return true
            }
            let existingTokens = normalizedTokenSet(existing.title)
            let overlap = candidateTokens.intersection(existingTokens).count
            let union = candidateTokens.union(existingTokens).count
            let minSize = min(candidateTokens.count, existingTokens.count)
            if union > 0 && Double(overlap) / Double(union) >= 0.72 {
                return true
            }
            if minSize >= 2 && overlap == minSize {
                return true
            }
        }
        return false
    }

    private func normalizedTokenSet(_ text: String) -> Set<String> {
        Set(
            text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
        )
    }
}

/// Exposes Visual Semantic Search, Brain-Dump, and Todo Inbox in the unified Command Palette.
public final class MemoryCommandProvider: CommandProvider, @unchecked Sendable {
    public static let providerID = "memory.semantic"

    public let id: String = MemoryCommandProvider.providerID
    public let displayName: String = "Memory, Voice & Todos"
    public let icon: CommandIcon = .sfSymbol("brain.head.profile")
    public let priority: Int = 80

    private let memoryManager: MemoryManager
    private let onOpenBrainDump: @MainActor @Sendable () -> Void
    private let onOpenTodos: @MainActor @Sendable () -> Void
    private let onOpenVisualMemory: @MainActor @Sendable (UUID?) -> Void

    public init(
        memoryManager: MemoryManager,
        onOpenBrainDump: @escaping @MainActor @Sendable () -> Void,
        onOpenTodos: @escaping @MainActor @Sendable () -> Void,
        onOpenVisualMemory: @escaping @MainActor @Sendable (UUID?) -> Void
    ) {
        self.memoryManager = memoryManager
        self.onOpenBrainDump = onOpenBrainDump
        self.onOpenTodos = onOpenTodos
        self.onOpenVisualMemory = onOpenVisualMemory
    }

    public func results(for query: String) async -> [CommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Execute SQLite FTS5 + SIMD vector search off MainActor so typing never drops a frame.
        let storeRef = await MainActor.run { memoryManager.store }
        let semanticHits: [MemorySearchHit]
        if trimmed.count >= 2 {
            semanticHits = await Task.detached(priority: .userInitiated) {
                storeRef.searchDocuments(query: trimmed, limit: 6)
            }.value
        } else {
            semanticHits = []
        }

        return await MainActor.run {
            buildResults(for: trimmed, semanticHits: semanticHits)
        }
    }

    @MainActor
    private func buildResults(for trimmed: String, semanticHits: [MemorySearchHit]) -> [CommandItem] {
        var items: [CommandItem] = []

        let brainDumpHandler = onOpenBrainDump
        let todosHandler = onOpenTodos
        let openCount = memoryManager.openTodoCount
        let suggestedCount = memoryManager.suggestedTodos.count

        // 1. Core Brain-Dump & Todo commands
        let brainDumpKeywords = ["voice", "mic", "brain", "dump", "thought", "note", "dictate", "speak", "llm", "todo"]
        if trimmed.isEmpty {
            items.append(
                CommandItem(
                    id: "memory.brainDump",
                    providerID: id,
                    sectionTitle: "Thoughts & Todos",
                    title: "Voice & Thought Brain-Dump",
                    subtitle: "Speak or type messy thoughts → local LLM extracts todos & reminders",
                    keywords: brainDumpKeywords,
                    icon: .sfSymbol("waveform.circle.fill"),
                    badge: "⌘⇧T",
                    score: 118,
                    primaryAction: CommandAction(
                        id: "memory.brainDump.open",
                        title: "Open Brain-Dump",
                        icon: "waveform",
                        shortcutDisplay: "↵"
                    ) {
                        brainDumpHandler()
                        return .keepOpen(toast: nil)
                    }
                )
            )
        } else if let m = FuzzyMatcher.bestScore(
            query: trimmed,
            title: "Voice & Thought Brain-Dump",
            subtitle: "Speak or type messy thoughts to extract todos",
            keywords: brainDumpKeywords
        ) {
            items.append(
                CommandItem(
                    id: "memory.brainDump",
                    providerID: id,
                    sectionTitle: "Thoughts & Todos",
                    title: "Voice & Thought Brain-Dump",
                    subtitle: "Speak or type messy thoughts → local LLM extracts todos",
                    keywords: brainDumpKeywords,
                    icon: .sfSymbol("waveform.circle.fill"),
                    badge: "⌘⇧T",
                    score: m.score,
                    matchedTitleOffsets: m.titleOffsets,
                    primaryAction: CommandAction(
                        id: "memory.brainDump.open",
                        title: "Open Brain-Dump",
                        icon: "waveform",
                        shortcutDisplay: "↵"
                    ) {
                        brainDumpHandler()
                        return .keepOpen(toast: nil)
                    }
                )
            )
        }

        let todoSubtitle: String = {
            if suggestedCount > 0 {
                return "\(suggestedCount) suggested · \(memoryManager.activeTodos.count) active"
            }
            if openCount > 0 {
                return "\(openCount) active \(openCount == 1 ? "task" : "tasks")"
            }
            return "Review AI-suggested reminders & sync to Apple Reminders"
        }()

        let todoKeywords = ["todo", "todos", "tasks", "reminders", "inbox", "checklist", "suggested"]
        if trimmed.isEmpty {
            items.append(
                CommandItem(
                    id: "memory.todos",
                    providerID: id,
                    sectionTitle: "Thoughts & Todos",
                    title: "Todos & Reminders Inbox",
                    subtitle: todoSubtitle,
                    keywords: todoKeywords,
                    icon: .sfSymbol("checklist"),
                    badge: openCount > 0 ? "\(openCount)" : nil,
                    score: 112,
                    primaryAction: CommandAction(
                        id: "memory.todos.open",
                        title: "Open Todos Inbox",
                        icon: "checklist",
                        shortcutDisplay: "↵"
                    ) {
                        todosHandler()
                        return .keepOpen(toast: nil)
                    }
                )
            )
        } else if let m = FuzzyMatcher.bestScore(
            query: trimmed,
            title: "Todos & Reminders Inbox",
            subtitle: todoSubtitle,
            keywords: todoKeywords
        ) {
            items.append(
                CommandItem(
                    id: "memory.todos",
                    providerID: id,
                    sectionTitle: "Thoughts & Todos",
                    title: "Todos & Reminders Inbox",
                    subtitle: todoSubtitle,
                    keywords: todoKeywords,
                    icon: .sfSymbol("checklist"),
                    badge: openCount > 0 ? "\(openCount)" : nil,
                    score: m.score,
                    matchedTitleOffsets: m.titleOffsets,
                    primaryAction: CommandAction(
                        id: "memory.todos.open",
                        title: "Open Todos Inbox",
                        icon: "checklist",
                        shortcutDisplay: "↵"
                    ) {
                        todosHandler()
                        return .keepOpen(toast: nil)
                    }
                )
            )
        }

        // 2. Inline Semantic Search across Visual Memory & Thoughts (computed off MainActor)
        if !semanticHits.isEmpty {
            for (idx, hit) in semanticHits.prefix(5).enumerated() {
                if hit.document.kind == .clipboard { continue }
                items.append(makeMemoryHitItem(hit: hit, rank: idx))
            }
        }

        return items
    }

    @MainActor
    private func makeMemoryHitItem(hit: MemorySearchHit, rank: Int) -> CommandItem {
        let doc = hit.document
        let visualHandler = onOpenVisualMemory

        let icon: CommandIcon
        if let filePath = doc.filePath {
            icon = .filePath(filePath)
        } else {
            icon = .sfSymbol(doc.kind.iconName)
        }

        let primaryAction: CommandAction
        var secondary: [CommandAction] = []

        if let filePath = doc.filePath {
            let fileURL = URL(fileURLWithPath: filePath)
            let assetUUID = doc.id.hasPrefix("asset:") ? UUID(uuidString: String(doc.id.dropFirst(6))) : nil
            primaryAction = CommandAction(
                id: "memory.open.\(doc.id)",
                title: "Inspect in Visual Memory",
                icon: "photo",
                shortcutDisplay: "↵"
            ) {
                visualHandler(assetUUID)
                return .keepOpen(toast: nil)
            }
            secondary.append(
                CommandAction(
                    id: "memory.reveal.\(doc.id)",
                    title: "Reveal File in Finder",
                    icon: "folder"
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    return .dismiss
                }
            )
            secondary.append(
                CommandAction(
                    id: "memory.openPreview.\(doc.id)",
                    title: "Open in Preview",
                    icon: "arrow.up.forward.square"
                ) {
                    NSWorkspace.shared.open(fileURL)
                    return .dismiss
                }
            )
            if !doc.body.isEmpty {
                let ocrBody = doc.body
                secondary.append(
                    CommandAction(
                        id: "memory.copyOCR.\(doc.id)",
                        title: "Copy Extracted OCR Text",
                        icon: "doc.on.doc"
                    ) {
                        .copyAndPaste(ocrBody)
                    }
                )
            }
        } else {
            let bodyText = doc.body
            primaryAction = CommandAction(
                id: "memory.copy.\(doc.id)",
                title: "Copy Thought",
                icon: "doc.on.doc",
                shortcutDisplay: "↵"
            ) {
                .copyAndPaste(bodyText)
            }
        }

        let tagLine = doc.tags.isEmpty ? nil : doc.tags.map { "#\($0)" }.joined(separator: " ")
        let subtitle = [tagLine, doc.sourceApp].compactMap { $0 }.joined(separator: " · ")

        let matchPercent = Int(min(99, max(20, hit.score * 100)))
        return CommandItem(
            id: "memory.hit.\(doc.id)",
            providerID: id,
            sectionTitle: "Visual & Semantic Memory",
            title: doc.title,
            subtitle: subtitle.isEmpty ? doc.kind.displayName : subtitle,
            keywords: doc.tags,
            icon: icon,
            badge: "\(doc.kind.displayName) · \(matchPercent)%",
            score: 480 + hit.score * 320 - Double(rank) * 12,
            preview: .text(
                title: "\(doc.kind.displayName)\(tagLine.map { " · \($0)" } ?? "")",
                body: doc.body.isEmpty ? doc.title : String(doc.body.prefix(1200)),
                monospace: false
            ),
            primaryAction: primaryAction,
            secondaryActions: secondary
        )
    }
}
