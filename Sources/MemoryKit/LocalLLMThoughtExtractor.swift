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
}
