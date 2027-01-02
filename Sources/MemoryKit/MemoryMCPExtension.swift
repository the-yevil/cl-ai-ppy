import Foundation
import LauncherCore

extension MemoryManager: ExternalMCPToolProvider {
    public var mcpToolDefinitions: [[String: Any]] {
        [
            makeTool(
                name: "search_memory",
                description: "Hybrid semantic + full-text search across cl(AI)ppy's local visual memory (labeled screenshots, GIFs, OCR text) and saved thoughts/voice notes.",
                properties: [
                    "query": ["type": "string", "description": "Natural-language or keyword search query."],
                    "kind": ["type": "string", "description": "Optional filter: screenshot, gif, thought, voiceNote, clipboard."],
                    "limit": ["type": "integer", "description": "Maximum number of results (1-50, default 10)."],
                ],
                required: ["query"]
            ),
            makeTool(
                name: "list_todos",
                description: "List local todos and AI-suggested reminders managed by cl(AI)ppy.",
                properties: [
                    "status": ["type": "string", "description": "Optional status filter: suggested, active, completed, dismissed."],
                    "limit": ["type": "integer", "description": "Maximum number of todos to return (default 50)."],
                ]
            ),
            makeTool(
                name: "add_todo",
                description: "Add a new task to cl(AI)ppy's local Todo Inbox.",
                properties: [
                    "title": ["type": "string", "description": "Concise imperative task title."],
                    "due_hint": ["type": "string", "description": "Optional natural due-date hint (e.g. 'tomorrow', 'by Friday')."],
                ],
                required: ["title"]
            ),
            makeTool(
                name: "complete_todo",
                description: "Mark a cl(AI)ppy todo item completed by its UUID.",
                properties: [
                    "id": ["type": "string", "description": "UUID of the todo item."],
                ],
                required: ["id"]
            ),
        ]
    }

    public var mcpResourceDefinitions: [[String: Any]] {
        [
            [
                "uri": "claippy://captures/recent",
                "name": "Recent Screenshots & GIFs",
                "description": "Auto-tagged screenshots and GIFs created with cl(AI)ppy, including creation timestamps, tags, file paths, and extracted OCR text.",
                "mimeType": "application/json"
            ],
            [
                "uri": "claippy://todos/open",
                "name": "Open Todos & Suggested Reminders",
                "description": "Active and AI-suggested todos tracked in cl(AI)ppy.",
                "mimeType": "application/json"
            ]
        ]
    }

    public func semanticClipboardMatches(query: String, limit: Int) -> [(id: UUID, score: Double)] {
        let hits = store.searchDocuments(query: query, kind: .clipboard, limit: limit)
        return hits.compactMap { hit in
            guard hit.document.id.hasPrefix("clip:"),
                  let uuid = UUID(uuidString: String(hit.document.id.dropFirst(5))) else {
                return nil
            }
            return (uuid, hit.score)
        }
    }

    public func readMCPResource(uri: String) -> [String: Any]? {
        let iso = ISO8601DateFormatter()

        func jsonResource(_ payload: [String: Any]) -> [String: Any] {
            let text: String
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                text = str
            } else {
                text = "{}"
            }
            return [
                "contents": [
                    [
                        "uri": uri,
                        "mimeType": "application/json",
                        "text": text
                    ]
                ]
            ]
        }

        switch uri {
        case "claippy://captures/recent":
            let docs = store.listDocuments(limit: 40).filter { $0.kind == .screenshot || $0.kind == .gif }
            let rows: [[String: Any]] = docs.prefix(20).map { doc in
                var row: [String: Any] = [
                    "id": doc.id,
                    "kind": doc.kind.rawValue,
                    "title": doc.title,
                    "tags": doc.tags,
                    "ocrText": String(doc.body.prefix(800)),
                    "createdAt": iso.string(from: doc.createdAt),
                ]
                if let path = doc.filePath { row["filePath"] = path }
                if let app = doc.sourceApp { row["sourceApp"] = app }
                return row
            }
            return jsonResource(["count": rows.count, "captures": rows])

        case "claippy://todos/open":
            let open = suggestedTodos + activeTodos
            let rows: [[String: Any]] = open.map { todo in
                var row: [String: Any] = [
                    "id": todo.id.uuidString,
                    "title": todo.title,
                    "status": todo.status.rawValue,
                    "tags": todo.tags,
                    "createdAt": iso.string(from: todo.createdAt),
                ]
                if let due = todo.dueHint { row["dueHint"] = due }
                if let notes = todo.notes { row["notes"] = notes }
                return row
            }
            return jsonResource(["count": rows.count, "todos": rows])

        default:
            return nil
        }
    }

    public func handleMCPTool(name: String, arguments: [String: Any]) -> [String: Any]? {
        let iso = ISO8601DateFormatter()

        func jsonText(_ payload: [String: Any], isError: Bool = false) -> [String: Any] {
            let text: String
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                text = str
            } else {
                text = "{}"
            }
            return [
                "content": [["type": "text", "text": text]],
                "isError": isError,
            ]
        }

        switch name {
        case "search_memory":
            let query = arguments["query"] as? String ?? ""
            let kind = (arguments["kind"] as? String).flatMap(MemoryDocumentKind.init(rawValue:))
            let limit = min(max((arguments["limit"] as? Int) ?? 10, 1), 50)
            let hits = search(query: query, kind: kind, limit: limit)
            let serialized: [[String: Any]] = hits.map { hit in
                var row: [String: Any] = [
                    "id": hit.document.id,
                    "kind": hit.document.kind.rawValue,
                    "title": hit.document.title,
                    "body": String(hit.document.body.prefix(800)),
                    "tags": hit.document.tags,
                    "score": round(hit.score * 1000) / 1000,
                    "createdAt": iso.string(from: hit.document.createdAt),
                ]
                if let path = hit.document.filePath { row["filePath"] = path }
                if let app = hit.document.sourceApp { row["sourceApp"] = app }
                return row
            }
            return jsonText(["count": serialized.count, "results": serialized])

        case "list_todos":
            let status = (arguments["status"] as? String).flatMap(TodoStatus.init(rawValue:))
            let limit = min(max((arguments["limit"] as? Int) ?? 50, 1), 200)
            let filtered = store.listTodos(status: status, limit: limit)
            let serialized: [[String: Any]] = filtered.map { todo in
                var row: [String: Any] = [
                    "id": todo.id.uuidString,
                    "title": todo.title,
                    "status": todo.status.rawValue,
                    "sourceKind": todo.sourceKind.rawValue,
                    "tags": todo.tags,
                    "createdAt": iso.string(from: todo.createdAt),
                ]
                if let due = todo.dueHint { row["dueHint"] = due }
                if let notes = todo.notes { row["notes"] = notes }
                return row
            }
            return jsonText(["count": serialized.count, "todos": serialized])

        case "add_todo":
            guard let title = arguments["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return jsonText(["error": "Missing non-empty 'title' argument."], isError: true)
            }
            let dueHint = arguments["due_hint"] as? String
            guard let created = addManualTodo(title: title, dueHint: dueHint) else {
                return jsonText(["error": "Could not create todo."], isError: true)
            }
            return jsonText([
                "status": "created",
                "id": created.id.uuidString,
                "title": created.title,
            ])

        case "complete_todo":
            guard let idString = arguments["id"] as? String,
                  let uuid = UUID(uuidString: idString),
                  let existing = todos.first(where: { $0.id == uuid }) else {
                return jsonText(["error": "Todo item not found."], isError: true)
            }
            if existing.status != .completed {
                toggleComplete(existing)
            }
            return jsonText(["status": "completed", "id": uuid.uuidString])

        default:
            return nil
        }
    }

    private func makeTool(
        name: String,
        description: String,
        properties: [String: [String: String]] = [:],
        required: [String] = []
    ) -> [String: Any] {
        var schema: [String: Any] = [
            "type": "object",
            "properties": properties,
        ]
        if !required.isEmpty {
            schema["required"] = required
        }
        return [
            "name": name,
            "description": description,
            "inputSchema": schema,
        ]
    }
}
