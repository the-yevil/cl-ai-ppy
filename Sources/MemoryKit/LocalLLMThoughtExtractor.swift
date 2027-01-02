import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

public struct ExtractedTodoDraft: Equatable, Sendable, Codable {
    public let title: String
    public let dueHint: String?
    public let tags: [String]

    public init(title: String, dueHint: String? = nil, tags: [String] = []) {
        self.title = title
        self.dueHint = dueHint
        self.tags = tags
    }
}

public struct ExtractedThoughts: Equatable, Sendable {
    public let summary: String
    public let todos: [ExtractedTodoDraft]
    public let tags: [String]
    public let backendUsed: String

    public init(
        summary: String,
        todos: [ExtractedTodoDraft],
        tags: [String],
        backendUsed: String
    ) {
        self.summary = summary
        self.todos = todos
        self.tags = tags
        self.backendUsed = backendUsed
    }
}

public struct LocalLLMConfig: Equatable, Sendable {
    public var useAppleFoundationModels: Bool
    public var useOllamaFallback: Bool
    public var ollamaEndpoint: String
    public var ollamaModel: String

    public init(
        useAppleFoundationModels: Bool = true,
        useOllamaFallback: Bool = false,
        ollamaEndpoint: String = "http://127.0.0.1:11434",
        ollamaModel: String = "llama3.2"
    ) {
        self.useAppleFoundationModels = useAppleFoundationModels
        self.useOllamaFallback = useOllamaFallback
        self.ollamaEndpoint = ollamaEndpoint
        self.ollamaModel = ollamaModel
    }
}

/// Extracts structured summaries, tags, and zero-overhead action items from messy spoken
/// or typed thoughts using Apple FoundationModels, optional local Ollama, or deterministic
/// offline rules.
public enum LocalLLMThoughtExtractor {
    private struct LLMJSONPayload: Decodable {
        let summary: String?
        let tags: [String]?
        let todos: [LLMTodoRow]?
    }

    private struct LLMTodoRow: Decodable {
        let title: String
        let due_hint: String?
        let dueHint: String?
        let tags: [String]?
    }

    private static let systemInstructions = """
    You are a local personal thought & task organizer. Given a raw spoken or typed brain-dump, return ONLY valid JSON with this exact shape:
    {"summary":"one concise sentence","tags":["tag1","tag2"],"todos":[{"title":"clear imperative task","due_hint":"optional date/time phrase or null","tags":["tag"]}]}
    Extract only real action items or reminders; return an empty todos array if none exist. Output raw JSON only, with no markdown fences or commentary.
    """

    public static func extract(
        from rawText: String,
        config: LocalLLMConfig = LocalLLMConfig()
    ) async -> ExtractedThoughts {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ExtractedThoughts(summary: "", todos: [], tags: [], backendUsed: "Empty")
        }

        // 1. Try Apple on-device FoundationModels (macOS 26+)
        if config.useAppleFoundationModels,
           let fmResult = await tryFoundationModels(trimmed) {
            return fmResult
        }

        // 2. Try local Ollama server if opted in
        if config.useOllamaFallback,
           let ollamaResult = await tryOllama(trimmed, endpoint: config.ollamaEndpoint, model: config.ollamaModel) {
            return ollamaResult
        }

        // 3. Guaranteed instant offline heuristic extraction
        return extractHeuristically(from: trimmed)
    }

    // MARK: - Apple FoundationModels

    private static func tryFoundationModels(_ text: String) async -> ExtractedThoughts? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return nil }
            do {
                let session = LanguageModelSession(instructions: systemInstructions)
                let response = try await session.respond(to: text)
                if let parsed = parseLLMJSON(response.content, fallbackText: text, backend: "Apple FoundationModels") {
                    return parsed
                }
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    // MARK: - Optional Local Ollama

    private static func tryOllama(
        _ text: String,
        endpoint: String,
        model: String
    ) async -> ExtractedThoughts? {
        guard let url = URL(string: endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/generate") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": model,
            "prompt": "\(systemInstructions)\n\nInput:\n\(text)",
            "stream": false,
            "format": "json",
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            if let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawOutput = root["response"] as? String {
                return parseLLMJSON(rawOutput, fallbackText: text, backend: "Ollama (\(model))")
            }
        } catch {
            return nil
        }
        return nil
    }

    public static func parseLLMJSON(
        _ rawResponse: String,
        fallbackText: String,
        backend: String
    ) -> ExtractedThoughts? {
        var cleaned = rawResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            cleaned = lines.dropFirst().dropLast().joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let data = cleaned.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(LLMJSONPayload.self, from: data) else {
            return nil
        }

        let summary = (decoded.summary?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? String(fallbackText.prefix(120))
        let tags = (decoded.tags ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let todos = (decoded.todos ?? []).compactMap { row -> ExtractedTodoDraft? in
            let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let due = (row.due_hint ?? row.dueHint)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ExtractedTodoDraft(
                title: title,
                dueHint: (due?.isEmpty == false && due?.lowercased() != "null") ? due : nil,
                tags: row.tags ?? []
            )
        }

        return ExtractedThoughts(summary: summary, todos: todos, tags: tags, backendUsed: backend)
    }

    // MARK: - Deterministic Offline Heuristic Extractor

    public static func extractHeuristically(from rawText: String) -> ExtractedThoughts {
        let clauses = splitIntoClauses(rawText)
        var drafts: [ExtractedTodoDraft] = []
        var allTags: Set<String> = []

        for clause in clauses {
            let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 4 else { continue }

            let tags = inferTags(from: trimmed)
            allTags.formUnion(tags)

            if let todo = extractTodoFromClause(trimmed, inheritedTags: tags) {
                drafts.append(todo)
            }
        }

        // Deduplicate by normalized lowercase title
        var seen: Set<String> = []
        let uniqueTodos = drafts.filter { draft in
            let key = draft.title.lowercased()
            return seen.insert(key).inserted
        }

        let summaryLine = rawText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? rawText
        let summary = summaryLine.count > 140 ? String(summaryLine.prefix(140)) + "…" : summaryLine

        return ExtractedThoughts(
            summary: summary,
            todos: uniqueTodos,
            tags: Array(allTags).sorted(),
            backendUsed: "On-Device Rules"
        )
    }

    private static let bulletStripRegex = try! NSRegularExpression(
        pattern: #"^[-*•]\s*(\[[ xX]\]\s*)?"#
    )
    private static let connectorSplitRegex = try! NSRegularExpression(
        pattern: #"\s+(?:and\s+)?also\s+"#,
        options: .caseInsensitive
    )
    private static let sentenceSplitRegex = try! NSRegularExpression(
        pattern: #"[.!?;\n]+"#
    )
    private static let dueHintRegexes: [NSRegularExpression] = [
        #"\b(by\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today|eod|end of day|next week))\b"#,
        #"\b(tomorrow(?:\s+(?:morning|afternoon|evening|at\s+\d{1,2}(?::\d{2})?\s*(?:am|pm)?))?)\b"#,
        #"\b(today(?:\s+(?:afternoon|evening|at\s+\d{1,2}(?::\d{2})?\s*(?:am|pm)?))?)\b"#,
        #"\b(next\s+(?:week|month|monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b"#,
        #"\b(at\s+\d{1,2}(?::\d{2})?\s*(?:am|pm))\b"#,
        #"\b(in\s+\d+\s+(?:minutes?|hours?|days?))\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    private static func splitIntoClauses(_ text: String) -> [String] {
        var results: [String] = []
        let lines = text.components(separatedBy: .newlines)
        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            let strippedBullet = bulletStripRegex.stringByReplacingMatches(
                in: trimmedLine,
                range: NSRange(trimmedLine.startIndex..., in: trimmedLine),
                withTemplate: ""
            )
            let afterConnectors = connectorSplitRegex.stringByReplacingMatches(
                in: strippedBullet,
                range: NSRange(strippedBullet.startIndex..., in: strippedBullet),
                withTemplate: "\n"
            )
            let rough = sentenceSplitRegex.stringByReplacingMatches(
                in: afterConnectors,
                range: NSRange(afterConnectors.startIndex..., in: afterConnectors),
                withTemplate: "\n"
            )
            for part in rough.components(separatedBy: "\n") {
                let clean = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    results.append(clean)
                }
            }
        }
        return results
    }

    private static func extractTodoFromClause(_ clause: String, inheritedTags: [String]) -> ExtractedTodoDraft? {
        let lower = clause.lowercased()

        // Explicit cue prefixes to strip into crisp imperative task titles
        let cuePrefixes = [
            "todo:", "to-do:", "to do:", "task:", "action item:",
            "remind me to ", "remember to ", "don't forget to ", "dont forget to ",
            "i need to ", "we need to ", "need to ",
            "i have to ", "have to ", "got to ", "gotta ",
            "i should ", "we should ", "should ",
            "make sure to ", "be sure to ", "note to self ", "note to self: ",
            "i will ", "i'll ", "please ",
        ]

        var cleaned: String?
        for prefix in cuePrefixes {
            if lower.hasPrefix(prefix) {
                cleaned = String(clause.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        // Also match clauses starting directly with strong imperative action verbs
        if cleaned == nil {
            let actionVerbs = [
                "send ", "email ", "call ", "ping ", "message ", "reply ",
                "fix ", "review ", "check ", "update ", "push ", "merge ", "deploy ",
                "schedule ", "book ", "buy ", "order ", "pay ", "cancel ",
                "follow up ", "draft ", "write ", "prepare ", "finish ", "submit ",
                "create ", "clean up ", "refactor ", "test ", "ship ",
            ]
            if actionVerbs.contains(where: { lower.hasPrefix($0) }) {
                cleaned = clause
            }
        }

        guard var taskText = cleaned, taskText.count >= 3 else { return nil }

        let dueHint = extractDueHint(from: taskText)
        // Capitalize first letter cleanly
        if let first = taskText.first {
            taskText = String(first).uppercased() + taskText.dropFirst()
        }

        return ExtractedTodoDraft(title: taskText, dueHint: dueHint, tags: inheritedTags)
    }

    private static func extractDueHint(from text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        for regex in dueHintRegexes {
            if let match = regex.firstMatch(in: text, range: range),
               let swiftRange = Range(match.range(at: 1), in: text) {
                return String(text[swiftRange])
            }
        }
        return nil
    }

    private static func inferTags(from text: String) -> [String] {
        let lower = text.lowercased()
        let rules: [(String, [String])] = [
            ("work", ["pr", "pull request", "deploy", "release", "client", "standup", "sprint", "jira", "linear", "slack"]),
            ("email", ["email", "reply", "inbox", "send to"]),
            ("meeting", ["meeting", "call", "zoom", "calendar", "schedule", "sync"]),
            ("code", ["bug", "fix", "refactor", "test", "git", "branch", "swift", "api"]),
            ("errand", ["buy", "groceries", "pick up", "order", "pay", "dentist", "doctor"]),
        ]
        return rules.compactMap { tag, needles in
            needles.contains(where: { lower.contains($0) }) ? tag : nil
        }
    }

    // MARK: - Stage 2 Batched Ambient Synthesis

    public struct AmbientSynthesizedItem: Equatable, Sendable {
        public let title: String
        public let owner: TodoOwner
        public let dueDate: Date?
        public let dueHint: String?
        public let confidence: Double
        public let isUrgent: Bool
        public let tags: [String]
        public let sourceKind: MemoryDocumentKind
        public let sourceExcerpt: String
        public let sourceApp: String?

        public init(
            title: String,
            owner: TodoOwner,
            dueDate: Date?,
            dueHint: String?,
            confidence: Double,
            isUrgent: Bool,
            tags: [String],
            sourceKind: MemoryDocumentKind,
            sourceExcerpt: String,
            sourceApp: String?
        ) {
            self.title = title
            self.owner = owner
            self.dueDate = dueDate
            self.dueHint = dueHint
            self.confidence = confidence
            self.isUrgent = isUrgent
            self.tags = tags
            self.sourceKind = sourceKind
            self.sourceExcerpt = sourceExcerpt
            self.sourceApp = sourceApp
        }
    }

    public struct AmbientSynthesisBatchResult: Equatable, Sendable {
        public let summary: String
        public let items: [AmbientSynthesizedItem]
        public let completedTodoIDs: [UUID]
        public let backendUsed: String

        public init(
            summary: String,
            items: [AmbientSynthesizedItem],
            completedTodoIDs: [UUID],
            backendUsed: String
        ) {
            self.summary = summary
            self.items = items
            self.completedTodoIDs = completedTodoIDs
            self.backendUsed = backendUsed
        }
    }

    private struct AmbientLLMJSONPayload: Decodable {
        let summary: String?
        let action_items: [AmbientLLMItemRow]?
        let completed_todo_ids: [String]?
    }

    private struct AmbientLLMItemRow: Decodable {
        let title: String
        let owner: String?
        let due_date_iso: String?
        let due_hint: String?
        let confidence: Double?
        let urgency: String?
        let tags: [String]?
        let source_app: String?
        let source_excerpt: String?
    }

    public static func synthesizeAmbientBatch(
        candidates: [(signal: AmbientSignal, eval: CommitmentEvaluation)],
        openTodos: [TodoItem],
        config: LocalLLMConfig = LocalLLMConfig(),
        referenceDate: Date = Date()
    ) async -> AmbientSynthesisBatchResult {
        guard !candidates.isEmpty else {
            return AmbientSynthesisBatchResult(summary: "", items: [], completedTodoIDs: [], backendUsed: "Empty")
        }

        let iso = ISO8601DateFormatter()
        let prompt = buildAmbientBatchPrompt(
            candidates: candidates,
            openTodos: openTodos,
            nowISO: iso.string(from: referenceDate)
        )

        if config.useAppleFoundationModels,
           let fm = await tryAmbientFoundationModels(prompt: prompt, candidates: candidates, referenceDate: referenceDate) {
            return fm
        }

        if config.useOllamaFallback,
           let ol = await tryAmbientOllama(
               prompt: prompt,
               candidates: candidates,
               endpoint: config.ollamaEndpoint,
               model: config.ollamaModel,
               referenceDate: referenceDate
           ) {
            return ol
        }

        return synthesizeAmbientHeuristically(
            candidates: candidates,
            openTodos: openTodos,
            referenceDate: referenceDate
        )
    }

    private static let ambientSystemInstructions = """
    You are a quiet, high-precision local macOS executive assistant. Given timestamped snippets from the user's chats, notes, voice, or clipboard plus their currently open todos, return ONLY valid raw JSON:
    {"summary":"one concise sentence","action_items":[{"title":"specific imperative action item (resolve pronouns using context)","owner":"me or waitingOn","due_date_iso":"ISO-8601 timestamp or null","due_hint":"short phrase like 'by Friday 5pm' or null","confidence":0.0,"urgency":"low|medium|high","tags":["tag"],"source_app":"app name or null","source_excerpt":"short quote"}],"completed_todo_ids":["uuid of any open todo the user clearly just finished"]}
    Only extract genuine commitments, obligations, or reminders. Output raw JSON only.
    """

    private static func buildAmbientBatchPrompt(
        candidates: [(signal: AmbientSignal, eval: CommitmentEvaluation)],
        openTodos: [TodoItem],
        nowISO: String
    ) -> String {
        var lines: [String] = ["Current time: \(nowISO)"]
        if !openTodos.isEmpty {
            lines.append("Open todos:")
            for todo in openTodos.prefix(15) {
                lines.append("- [\(todo.id.uuidString)] \(todo.title)")
            }
        }
        lines.append("Candidate activity snippets:")
        for (idx, entry) in candidates.enumerated() {
            let s = entry.signal
            let header = "[\(idx + 1)] source=\(s.source.rawValue) app=\(s.appName ?? "Mac") window=\(s.windowTitle ?? "-")"
            lines.append(header)
            if !s.trailingContext.isEmpty {
                lines.append("  prior_context: " + s.trailingContext.joined(separator: " | "))
            }
            lines.append("  text: \(s.text)")
        }
        return lines.joined(separator: "\n")
    }

    private static func tryAmbientFoundationModels(
        prompt: String,
        candidates: [(signal: AmbientSignal, eval: CommitmentEvaluation)],
        referenceDate: Date
    ) async -> AmbientSynthesisBatchResult? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return nil }
            do {
                let session = LanguageModelSession(instructions: ambientSystemInstructions)
                let response = try await session.respond(to: prompt)
                return parseAmbientLLMJSON(
                    response.content,
                    candidates: candidates,
                    backend: "Apple FoundationModels",
                    referenceDate: referenceDate
                )
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    private static func tryAmbientOllama(
        prompt: String,
        candidates: [(signal: AmbientSignal, eval: CommitmentEvaluation)],
        endpoint: String,
        model: String,
        referenceDate: Date
    ) async -> AmbientSynthesisBatchResult? {
        guard let url = URL(string: endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/generate") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "model": model,
            "prompt": "\(ambientSystemInstructions)\n\n\(prompt)",
            "stream": false,
            "format": "json",
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        request.httpBody = body
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawOutput = root["response"] as? String else {
                return nil
            }
            return parseAmbientLLMJSON(
                rawOutput,
                candidates: candidates,
                backend: "Ollama (\(model))",
                referenceDate: referenceDate
            )
        } catch {
            return nil
        }
    }

    public static func parseAmbientLLMJSON(
        _ rawResponse: String,
        candidates: [(signal: AmbientSignal, eval: CommitmentEvaluation)],
        backend: String,
        referenceDate: Date = Date()
    ) -> AmbientSynthesisBatchResult? {
        var cleaned = rawResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }
        guard let data = cleaned.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(AmbientLLMJSONPayload.self, from: data) else {
            return nil
        }

        let iso = ISO8601DateFormatter()
        let fallbackKind = candidates.first?.signal.source.memoryKind ?? .thought
        let fallbackApp = candidates.first?.signal.appName

        let items: [AmbientSynthesizedItem] = (decoded.action_items ?? []).compactMap { row in
            let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count >= 3 else { return nil }

            let owner: TodoOwner = (row.owner?.lowercased().contains("wait") == true) ? .waitingOn : .me
            let rawHint = row.due_hint?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanHint = (rawHint?.isEmpty == false && rawHint?.lowercased() != "null") ? rawHint : nil

            var parsedDate: Date? = row.due_date_iso.flatMap { iso.date(from: $0) }
            if parsedDate == nil, let cleanHint {
                parsedDate = CommitmentGate.parseDeadline(in: cleanHint, referenceDate: referenceDate)?.date
            }
            if parsedDate == nil {
                parsedDate = CommitmentGate.parseDeadline(in: title, referenceDate: referenceDate)?.date
            }

            let conf = min(1.0, max(0.3, row.confidence ?? 0.8))
            let urgent = (row.urgency?.lowercased() == "high") || conf >= 0.88
            let tags = (row.tags ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }

            return AmbientSynthesizedItem(
                title: title,
                owner: owner,
                dueDate: parsedDate,
                dueHint: cleanHint,
                confidence: conf,
                isUrgent: urgent,
                tags: tags,
                sourceKind: fallbackKind,
                sourceExcerpt: String((row.source_excerpt ?? title).prefix(240)),
                sourceApp: row.source_app ?? fallbackApp
            )
        }

        let completedIDs = (decoded.completed_todo_ids ?? []).compactMap(UUID.init(uuidString:))
        let summary = decoded.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return AmbientSynthesisBatchResult(
            summary: summary,
            items: items,
            completedTodoIDs: completedIDs,
            backendUsed: backend
        )
    }

    public static func synthesizeAmbientHeuristically(
        candidates: [(signal: AmbientSignal, eval: CommitmentEvaluation)],
        openTodos: [TodoItem],
        referenceDate: Date = Date()
    ) -> AmbientSynthesisBatchResult {
        var synthesized: [AmbientSynthesizedItem] = []
        var completedIDs: Set<UUID> = []
        var seenTitles: Set<String> = []

        for (signal, eval) in candidates {
            // 1. Check if this snippet reports finishing an open todo
            if eval.looksLikeCompletion {
                let signalTokens = Set(
                    signal.text.lowercased()
                        .components(separatedBy: CharacterSet.alphanumerics.inverted)
                        .filter { $0.count >= 3 }
                )
                for open in openTodos {
                    let todoTokens = Set(
                        open.title.lowercased()
                            .components(separatedBy: CharacterSet.alphanumerics.inverted)
                            .filter { $0.count >= 3 }
                    )
                    let overlap = signalTokens.intersection(todoTokens).count
                    if !todoTokens.isEmpty && (overlap >= 2 || (todoTokens.count == 1 && overlap == 1)) {
                        completedIDs.insert(open.id)
                    }
                }
                continue
            }

            // 2. Extract structured drafts from candidate text (+ enrich vague pronouns with trailing context / window title)
            let heur = extractHeuristically(from: signal.text)
            var drafts = heur.todos
            if drafts.isEmpty && eval.inferredOwner == .waitingOn {
                // Waiting-on sentences like "Waiting on Sarah to send the API spec by EOD"
                let cleanTitle = signal.text.count > 90 ? String(signal.text.prefix(90)) + "…" : signal.text
                drafts = [ExtractedTodoDraft(title: cleanTitle, dueHint: eval.detectedDueHint, tags: heur.tags)]
            }

            for draft in drafts {
                var enrichedTitle = draft.title
                // Resolve bare pronoun references ("patch it", "send that", "fix this") using trailing context or window title
                let lowerTitle = enrichedTitle.lowercased()
                let hasVaguePronoun = [" it", " that", " this", " them"].contains { lowerTitle.contains($0) }
                if hasVaguePronoun {
                    if let lastContext = signal.trailingContext.last, !lastContext.isEmpty {
                        let shortCtx = lastContext.count > 44 ? String(lastContext.prefix(44)) + "…" : lastContext
                        enrichedTitle += " (\(shortCtx))"
                    } else if let win = signal.windowTitle, !win.isEmpty {
                        let shortWin = win.count > 36 ? String(win.prefix(36)) + "…" : win
                        enrichedTitle += " [\(shortWin)]"
                    }
                }

                let dedupKey = enrichedTitle.lowercased()
                guard seenTitles.insert(dedupKey).inserted else { continue }

                let resolvedDeadline = CommitmentGate.parseDeadline(
                    in: draft.dueHint ?? signal.text,
                    referenceDate: referenceDate
                )
                let confidence = min(0.95, max(0.62, eval.score + (eval.isExplicitHighPriority ? 0.22 : 0.12)))

                synthesized.append(
                    AmbientSynthesizedItem(
                        title: enrichedTitle,
                        owner: eval.inferredOwner,
                        dueDate: resolvedDeadline?.date ?? eval.detectedDueDate,
                        dueHint: draft.dueHint ?? resolvedDeadline?.hint ?? eval.detectedDueHint,
                        confidence: confidence,
                        isUrgent: eval.isExplicitHighPriority || resolvedDeadline != nil,
                        tags: draft.tags.isEmpty ? heur.tags : draft.tags,
                        sourceKind: signal.source.memoryKind,
                        sourceExcerpt: String(signal.text.prefix(240)),
                        sourceApp: signal.appName
                    )
                )
            }
        }

        let summary: String
        if !synthesized.isEmpty {
            summary = "Synthesized \(synthesized.count) action \(synthesized.count == 1 ? "item" : "items") locally."
        } else if !completedIDs.isEmpty {
            summary = "Detected \(completedIDs.count) completed \(completedIDs.count == 1 ? "task" : "tasks")."
        } else {
            summary = ""
        }

        return AmbientSynthesisBatchResult(
            summary: summary,
            items: synthesized,
            completedTodoIDs: Array(completedIDs),
            backendUsed: "On-Device Rules"
        )
    }
}
