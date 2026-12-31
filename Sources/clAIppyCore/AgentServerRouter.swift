import Foundation
import LauncherCore

public struct HTTPRequest: Sendable {
    public let method: String
    public let rawTarget: String
    public let path: String
    public let queryItems: [String: String]
    public let headers: [String: String]
    public let body: Data

    public init(
        method: String,
        rawTarget: String,
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.method = method.uppercased()
        self.rawTarget = rawTarget

        let components = URLComponents(string: "http://127.0.0.1\(rawTarget)")
        self.path = components?.path ?? rawTarget
        var parsedQuery: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            parsedQuery[item.name] = item.value ?? ""
        }
        self.queryItems = parsedQuery

        var lowerHeaders: [String: String] = [:]
        for (k, v) in headers {
            lowerHeaders[k.lowercased()] = v
        }
        self.headers = lowerHeaders
        self.body = body
    }

    public static func parse(from data: Data) -> HTTPRequest? {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let headerEndRange = data.range(of: separator) else { return nil }

        let headerData = data[..<headerEndRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        let bodyStart = headerEndRange.upperBound
        let body = bodyStart < data.endIndex ? Data(data[bodyStart...]) : Data()
        return HTTPRequest(method: parts[0], rawTarget: parts[1], headers: headers, body: body)
    }
}

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let reasonPhrase: String
    public let contentType: String
    public let body: Data

    public init(
        statusCode: Int,
        reasonPhrase: String,
        contentType: String = "application/json; charset=utf-8",
        body: Data = Data()
    ) {
        self.statusCode = statusCode
        self.reasonPhrase = reasonPhrase
        self.contentType = contentType
        self.body = body
    }

    public static func json(_ object: [String: Any], statusCode: Int = 200, reason: String = "OK") -> HTTPResponse {
        let data = (try? JSONSerialization.data(
            withJSONObject: object,
            options: [.sortedKeys]
        )) ?? Data("{}".utf8)
        return HTTPResponse(statusCode: statusCode, reasonPhrase: reason, body: data)
    }

    public static func jsonAny(_ object: Any, statusCode: Int = 200, reason: String = "OK") -> HTTPResponse {
        let data = (try? JSONSerialization.data(
            withJSONObject: object,
            options: [.sortedKeys]
        )) ?? Data("{}".utf8)
        return HTTPResponse(statusCode: statusCode, reasonPhrase: reason, body: data)
    }

    public static func error(_ message: String, statusCode: Int, reason: String) -> HTTPResponse {
        .json(["error": message], statusCode: statusCode, reason: reason)
    }

    public func serialized() -> Data {
        var head = "HTTP/1.1 \(statusCode) \(reasonPhrase)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }
}

@MainActor
public final class AgentServerRouter {
    public static let serverVersion = "2.0.0"

    private let clipboardManager: ClipboardManager
    private let secretVault: SecretVaultManager
    private let tokenProvider: @MainActor () -> String
    private var externalMCPProviders: [any ExternalMCPToolProvider] = []

    public init(
        clipboardManager: ClipboardManager,
        secretVault: SecretVaultManager,
        tokenProvider: @escaping @MainActor () -> String,
        externalMCPProviders: [any ExternalMCPToolProvider] = []
    ) {
        self.clipboardManager = clipboardManager
        self.secretVault = secretVault
        self.tokenProvider = tokenProvider
        self.externalMCPProviders = externalMCPProviders
    }

    public func registerExternalMCPProvider(_ provider: any ExternalMCPToolProvider) {
        externalMCPProviders.append(provider)
    }

    public func handle(_ request: HTTPRequest) -> HTTPResponse {
        // 1. Guard against DNS rebinding from browser pages.
        if let hostHeader = request.headers["host"], !isLoopbackHost(hostHeader) {
            return .error("Forbidden host header.", statusCode: 403, reason: "Forbidden")
        }

        // 2. Authenticate Bearer token in constant time.
        guard isAuthorized(request) else {
            return .error("Missing or invalid Bearer token.", statusCode: 401, reason: "Unauthorized")
        }

        // 3. Dispatch MCP JSON-RPC 2.0 endpoint.
        if request.path == "/mcp" {
            guard request.method == "POST" else {
                return .error("Use POST for /mcp JSON-RPC requests.", statusCode: 405, reason: "Method Not Allowed")
            }
            return handleMCP(request.body)
        }

        // 4. Dispatch REST v1 endpoints.
        if request.method == "GET" && request.path == "/v1/health" {
            return handleHealth()
        }

        if request.method == "GET" && request.path == "/v1/context" {
            return handleClipboardContextREST(queryItems: request.queryItems)
        }

        if request.method == "GET" && request.path == "/v1/history" {
            return handleSearchHistory(queryItems: request.queryItems)
        }

        if request.method == "GET" && request.path.hasPrefix("/v1/history/") {
            let idString = String(request.path.dropFirst("/v1/history/".count))
            let raw = isTruthy(request.queryItems["raw"])
            return handleGetHistoryItem(idString: idString, includeRawSecret: raw)
        }

        if request.method == "POST" && request.path == "/v1/clipboard" {
            return handleCopyToClipboard(body: request.body)
        }

        if request.method == "GET" && request.path == "/v1/secrets" {
            return handleListSecrets()
        }

        if request.method == "POST" && request.path == "/v1/secrets" {
            return handleCreateOrUpdateSecret(nameFromPath: nil, body: request.body)
        }

        if request.path.hasPrefix("/v1/secrets/") {
            let encodedName = String(request.path.dropFirst("/v1/secrets/".count))
            let name = encodedName.removingPercentEncoding ?? encodedName
            switch request.method {
            case "GET":
                return handleGetSecret(name: name)
            case "PUT":
                return handleCreateOrUpdateSecret(nameFromPath: name, body: request.body)
            case "DELETE":
                return handleDeleteSecret(name: name)
            default:
                return .error("Method not allowed.", statusCode: 405, reason: "Method Not Allowed")
            }
        }

        return .error("Route not found: \(request.method) \(request.path)", statusCode: 404, reason: "Not Found")
    }

    // MARK: - Auth & Host Guards

    private func isLoopbackHost(_ rawHost: String) -> Bool {
        let lower = rawHost.trimmingCharacters(in: .whitespaces).lowercased()
        if lower == "127.0.0.1" || lower == "localhost" || lower == "[::1]" {
            return true
        }
        if lower.hasPrefix("127.0.0.1:") || lower.hasPrefix("localhost:") || lower.hasPrefix("[::1]:") {
            return true
        }
        return false
    }

    private func isAuthorized(_ request: HTTPRequest) -> Bool {
        guard let header = request.headers["authorization"] else { return false }
        let prefix = "Bearer "
        guard header.count > prefix.count,
              header.prefix(prefix.count).caseInsensitiveCompare(prefix) == .orderedSame else {
            return false
        }
        let provided = String(header.dropFirst(prefix.count))
        let expected = tokenProvider()
        return Self.constantTimeEquals(provided, expected)
    }

    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard !a.isEmpty, a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    private func isTruthy(_ value: String?) -> Bool {
        guard let value else { return false }
        return ["1", "true", "yes"].contains(value.lowercased())
    }

    // MARK: - REST Handlers

    private func handleHealth() -> HTTPResponse {
        .json([
            "status": "ok",
            "app": "cl(AI)ppy",
            "version": Self.serverVersion,
            "historyCount": clipboardManager.history.count,
            "secretCount": secretVault.secrets.count,
            "queueCount": clipboardManager.queue.count
        ])
    }

    private func handleSearchHistory(queryItems: [String: String]) -> HTTPResponse {
        let query = queryItems["q"] ?? ""
        let appFilter = queryItems["app"]
        let limit = min(max(Int(queryItems["limit"] ?? "20") ?? 20, 1), 100)
        let includeSecrets = isTruthy(queryItems["include_secrets"])

        let matches = clipboardManager
            .filteredHistory(matching: query, appFilter: appFilter)
            .prefix(limit)
            .map { serializeItem($0, includeRawSecret: includeSecrets) }

        return .json([
            "count": matches.count,
            "items": matches
        ])
    }

    private func handleGetHistoryItem(idString: String, includeRawSecret: Bool) -> HTTPResponse {
        guard let uuid = UUID(uuidString: idString),
              let item = clipboardManager.history.first(where: { $0.id == uuid }) else {
            return .error("Clipboard item not found.", statusCode: 404, reason: "Not Found")
        }
        return .json(serializeItem(item, includeRawSecret: includeRawSecret))
    }

    private func handleCopyToClipboard(body: Data) -> HTTPResponse {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let text = json["text"] as? String,
              !text.isEmpty else {
            return .error("Request body must be JSON with non-empty 'text' string.", statusCode: 400, reason: "Bad Request")
        }
        clipboardManager.copyRawText(text)
        return .json(["status": "copied", "length": text.count], statusCode: 200, reason: "OK")
    }

    private func handleListSecrets() -> HTTPResponse {
        let iso = ISO8601DateFormatter()
        let items: [[String: Any]] = secretVault.secrets.map { summary in
            var dict: [String: Any] = [
                "name": summary.name,
                "maskedPreview": summary.maskedPreview,
                "updatedAt": iso.string(from: summary.updatedAt)
            ]
            if let note = summary.note {
                dict["note"] = note
            }
            return dict
        }
        return .json(["count": items.count, "secrets": items])
    }

    private func handleGetSecret(name: String) -> HTTPResponse {
        do {
            guard let entry = try secretVault.get(name: name) else {
                return .error("Secret '\(name)' not found.", statusCode: 404, reason: "Not Found")
            }
            let iso = ISO8601DateFormatter()
            var dict: [String: Any] = [
                "name": entry.name,
                "value": entry.value,
                "updatedAt": iso.string(from: entry.updatedAt)
            ]
            if let note = entry.note {
                dict["note"] = note
            }
            return .json(dict)
        } catch {
            return .error(error.localizedDescription, statusCode: 500, reason: "Internal Server Error")
        }
    }

    private func handleCreateOrUpdateSecret(nameFromPath: String?, body: Data) -> HTTPResponse {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let value = json["value"] as? String else {
            return .error("Request body must be JSON with 'value' string.", statusCode: 400, reason: "Bad Request")
        }
        let name = nameFromPath ?? (json["name"] as? String ?? "")
        let note = json["note"] as? String

        do {
            let summary = try secretVault.set(name: name, value: value, note: note)
            let iso = ISO8601DateFormatter()
            var dict: [String: Any] = [
                "status": "saved",
                "name": summary.name,
                "maskedPreview": summary.maskedPreview,
                "updatedAt": iso.string(from: summary.updatedAt)
            ]
            if let note = summary.note {
                dict["note"] = note
            }
            return .json(dict, statusCode: 200, reason: "OK")
        } catch let err as SecretVaultError {
            return .error(err.localizedDescription, statusCode: 400, reason: "Bad Request")
        } catch {
            return .error(error.localizedDescription, statusCode: 500, reason: "Internal Server Error")
        }
    }

    private func handleDeleteSecret(name: String) -> HTTPResponse {
        do {
            try secretVault.delete(name: name)
            return .json(["status": "deleted", "name": name])
        } catch {
            return .error(error.localizedDescription, statusCode: 500, reason: "Internal Server Error")
        }
    }

    private func handleClipboardContextREST(queryItems: [String: String]) -> HTTPResponse {
        let query = queryItems["q"] ?? ""
        let appFilter = queryItems["app"]
        let typeFilter = queryItems["type"]
        let sinceMinutes = Double(queryItems["since_minutes"] ?? "")
        let limit = min(max(Int(queryItems["limit"] ?? "10") ?? 10, 1), 50)
        let includeQueue = queryItems["include_queue"].map(isTruthy) ?? true
        let includeSecrets = isTruthy(queryItems["include_secrets"])

        let payload = buildClipboardContextPayload(
            query: query,
            appFilter: appFilter,
            typeFilter: typeFilter,
            sinceMinutes: sinceMinutes,
            limit: limit,
            includeQueue: includeQueue,
            includeSecrets: includeSecrets
        )
        return .json(payload)
    }

    private func buildClipboardContextPayload(
        query: String,
        appFilter: String?,
        typeFilter: String?,
        sinceMinutes: Double?,
        limit: Int,
        includeQueue: Bool,
        includeSecrets: Bool
    ) -> [String: Any] {
        let now = Date()
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Gather semantic clipboard scores from any registered external provider (MemoryManager).
        var semanticScores: [UUID: Double] = [:]
        if !trimmedQuery.isEmpty {
            for provider in externalMCPProviders {
                for (id, score) in provider.semanticClipboardMatches(query: trimmedQuery, limit: max(limit * 3, 25)) {
                    semanticScores[id] = max(semanticScores[id] ?? 0, score)
                }
            }
        }

        let normalizedApp = appFilter?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedType = typeFilter?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let candidates = clipboardManager.history.filter { item in
            if let normalizedApp, !normalizedApp.isEmpty {
                guard item.sourceAppName?.localizedCaseInsensitiveContains(normalizedApp) == true else {
                    return false
                }
            }
            if let sinceMinutes, sinceMinutes > 0 {
                guard now.timeIntervalSince(item.copiedAt) <= sinceMinutes * 60.0 else {
                    return false
                }
            }
            if let normalizedType, !normalizedType.isEmpty, normalizedType != "all" {
                switch (normalizedType, item.content) {
                case ("text", .text): break
                case ("image", .image): break
                case ("files", .files): break
                default: return false
                }
            }
            return true
        }

        let scored: [(item: ClipboardItem, score: Double)] = candidates.compactMap { item in
            let meta = ClipboardContextAnalyzer.analyze(item)
            let score = ClipboardContextAnalyzer.relevanceScore(
                for: item,
                metadata: meta,
                query: trimmedQuery,
                semanticScore: semanticScores[item.id],
                now: now
            )
            if !trimmedQuery.isEmpty && score <= 0 {
                return nil
            }
            return (item, score)
        }
        .sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            return lhs.item.copiedAt > rhs.item.copiedAt
        }

        let relevantItems = scored.prefix(limit).map { entry in
            serializeItem(
                entry.item,
                includeRawSecret: includeSecrets,
                relevanceScore: entry.score,
                now: now
            )
        }

        var payload: [String: Any] = [
            "totalHistoryCount": clipboardManager.history.count,
            "returnedCount": relevantItems.count,
            "query": trimmedQuery,
            "relevantItems": relevantItems,
        ]

        if let latest = clipboardManager.history.first {
            payload["latest"] = serializeItem(latest, includeRawSecret: includeSecrets, now: now)
        }

        if includeQueue {
            payload["queueModeEnabled"] = clipboardManager.isQueueModeEnabled
            payload["queueCount"] = clipboardManager.queue.count
            payload["queue"] = clipboardManager.queue.map {
                serializeItem($0, includeRawSecret: includeSecrets, now: now)
            }
        }

        return payload
    }

    private func serializeItem(
        _ item: ClipboardItem,
        includeRawSecret: Bool,
        relevanceScore: Double? = nil,
        now: Date = Date()
    ) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        let meta = ClipboardContextAnalyzer.analyze(item)
        var dict: [String: Any] = [
            "id": item.id.uuidString,
            "preview": item.safePreviewTitle,
            "copiedAt": iso.string(from: item.copiedAt),
            "ageSeconds": max(0, Int(now.timeIntervalSince(item.copiedAt))),
            "isSecret": item.isSecret,
            "contentKinds": meta.contentKinds,
            "lineCount": meta.lineCount,
            "charCount": meta.charCount,
        ]

        if !meta.detectedURLs.isEmpty {
            dict["detectedURLs"] = meta.detectedURLs
        }
        if let relevanceScore {
            dict["relevanceScore"] = round(relevanceScore * 1000) / 1000
        }
        if let app = item.sourceAppName {
            dict["sourceApp"] = app
        }
        if let secretInfo = item.secretInfo {
            dict["secretKind"] = secretInfo.kindLabel
            if let vaultedName = secretInfo.vaultedName {
                dict["vaultedName"] = vaultedName
            }
        }

        switch item.content {
        case .text(let string):
            dict["type"] = "text"
            if let secretInfo = item.secretInfo, !includeRawSecret {
                dict["text"] = secretInfo.redactedText
                dict["redacted"] = true
            } else {
                dict["text"] = string
                dict["redacted"] = false
            }
        case .image(let payload):
            dict["type"] = "image"
            dict["width"] = payload.pixelWidth
            dict["height"] = payload.pixelHeight
            dict["byteSize"] = payload.pngData.count
        case .files(let urls):
            dict["type"] = "files"
            dict["files"] = urls.map(\.path)
        }

        return dict
    }

    // MARK: - MCP JSON-RPC 2.0 Handler

    private func handleMCP(_ body: Data) -> HTTPResponse {
        guard let rpc = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let method = rpc["method"] as? String else {
            return .json([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32600, "message": "Invalid JSON-RPC 2.0 request."]
            ], statusCode: 400, reason: "Bad Request")
        }

        let id = rpc["id"]
        let params = rpc["params"] as? [String: Any] ?? [:]

        // Notifications (no id) such as notifications/initialized
        if method.hasPrefix("notifications/") || id == nil {
            return HTTPResponse(statusCode: 202, reasonPhrase: "Accepted", body: Data())
        }

        let responseID: Any = id ?? NSNull()

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": "2025-03-26",
                "capabilities": [
                    "tools": [:],
                    "resources": [:]
                ],
                "serverInfo": [
                    "name": "clAIppy",
                    "version": Self.serverVersion
                ]
            ]
            return .json(["jsonrpc": "2.0", "id": responseID, "result": result])

        case "ping":
            return .json(["jsonrpc": "2.0", "id": responseID, "result": [:]])

        case "tools/list":
            let allTools = Self.mcpToolDefinitions + externalMCPProviders.flatMap(\.mcpToolDefinitions)
            return .json([
                "jsonrpc": "2.0",
                "id": responseID,
                "result": ["tools": allTools]
            ])

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return .json([
                    "jsonrpc": "2.0",
                    "id": responseID,
                    "error": ["code": -32602, "message": "Missing tool 'name'."]
                ])
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let toolResult = executeMCPTool(name: toolName, arguments: args)
            return .json([
                "jsonrpc": "2.0",
                "id": responseID,
                "result": toolResult
            ])

        case "resources/list":
            let allResources = Self.mcpResourceDefinitions + externalMCPProviders.flatMap(\.mcpResourceDefinitions)
            return .json([
                "jsonrpc": "2.0",
                "id": responseID,
                "result": ["resources": allResources]
            ])

        case "resources/read":
            guard let uri = params["uri"] as? String, !uri.isEmpty else {
                return .json([
                    "jsonrpc": "2.0",
                    "id": responseID,
                    "error": ["code": -32602, "message": "Missing resource 'uri'."]
                ])
            }
            guard let resourceResult = readMCPResource(uri: uri) else {
                return .json([
                    "jsonrpc": "2.0",
                    "id": responseID,
                    "error": ["code": -32002, "message": "Resource not found: \(uri)"]
                ])
            }
            return .json([
                "jsonrpc": "2.0",
                "id": responseID,
                "result": resourceResult
            ])

        default:
            return .json([
                "jsonrpc": "2.0",
                "id": responseID,
                "error": ["code": -32601, "message": "Method not found: \(method)"]
            ])
        }
    }

    private func executeMCPTool(name: String, arguments: [String: Any]) -> [String: Any] {
        func textResult(_ text: String, isError: Bool = false) -> [String: Any] {
            [
                "content": [["type": "text", "text": text]],
                "isError": isError
            ]
        }

        func jsonResult(_ payload: [String: Any], isError: Bool = false) -> [String: Any] {
            let text: String
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let jsonString = String(data: data, encoding: .utf8) {
                text = jsonString
            } else {
                text = "{}"
            }
            return textResult(text, isError: isError)
        }

        switch name {
        case "get_clipboard_context":
            let query = arguments["query"] as? String ?? ""
            let app = arguments["app"] as? String
            let typeFilter = arguments["type"] as? String
            let sinceMinutes: Double? = {
                if let d = arguments["since_minutes"] as? Double { return d }
                if let i = arguments["since_minutes"] as? Int { return Double(i) }
                return nil
            }()
            let limit = min(max((arguments["limit"] as? Int) ?? 10, 1), 50)
            let includeQueue = (arguments["include_queue"] as? Bool) ?? true
            let includeSecrets = (arguments["include_secrets"] as? Bool) ?? false

            let payload = buildClipboardContextPayload(
                query: query,
                appFilter: app,
                typeFilter: typeFilter,
                sinceMinutes: sinceMinutes,
                limit: limit,
                includeQueue: includeQueue,
                includeSecrets: includeSecrets
            )
            return jsonResult(payload)

        case "get_latest_clipboard":
            guard let latest = clipboardManager.history.first else {
                return jsonResult(["empty": true, "message": "Clipboard history is currently empty."])
            }
            let includeSecrets = (arguments["include_secrets"] as? Bool) ?? false
            return jsonResult(serializeItem(latest, includeRawSecret: includeSecrets))

        case "list_clipboard_queue":
            let includeSecrets = (arguments["include_secrets"] as? Bool) ?? false
            let items = clipboardManager.queue.map { serializeItem($0, includeRawSecret: includeSecrets) }
            return jsonResult([
                "queueModeEnabled": clipboardManager.isQueueModeEnabled,
                "count": items.count,
                "items": items
            ])

        case "search_clipboard":
            let query = arguments["query"] as? String ?? ""
            let app = arguments["app"] as? String
            let limit = min(max((arguments["limit"] as? Int) ?? 20, 1), 100)
            let includeSecrets = (arguments["include_secrets"] as? Bool) ?? false

            let items = clipboardManager
                .filteredHistory(matching: query, appFilter: app)
                .prefix(limit)
                .map { serializeItem($0, includeRawSecret: includeSecrets) }

            return jsonResult(["count": items.count, "items": items])

        case "get_clipboard_item":
            guard let idString = arguments["id"] as? String,
                  let uuid = UUID(uuidString: idString),
                  let item = clipboardManager.history.first(where: { $0.id == uuid }) else {
                return textResult("Clipboard item not found.", isError: true)
            }
            let raw = (arguments["raw"] as? Bool) ?? false
            return jsonResult(serializeItem(item, includeRawSecret: raw))

        case "copy_to_clipboard":
            guard let text = arguments["text"] as? String, !text.isEmpty else {
                return textResult("Missing non-empty 'text' argument.", isError: true)
            }
            clipboardManager.copyRawText(text)
            return jsonResult(["status": "copied", "length": text.count])

        case "list_secrets":
            let iso = ISO8601DateFormatter()
            let list: [[String: Any]] = secretVault.secrets.map { s in
                var d: [String: Any] = [
                    "name": s.name,
                    "maskedPreview": s.maskedPreview,
                    "updatedAt": iso.string(from: s.updatedAt)
                ]
                if let note = s.note { d["note"] = note }
                return d
            }
            return jsonResult(["count": list.count, "secrets": list])

        case "get_secret":
            guard let secretName = arguments["name"] as? String, !secretName.isEmpty else {
                return textResult("Missing 'name' argument.", isError: true)
            }
            do {
                guard let entry = try secretVault.get(name: secretName) else {
                    return textResult("Secret '\(secretName)' not found.", isError: true)
                }
                let iso = ISO8601DateFormatter()
                var dict: [String: Any] = [
                    "name": entry.name,
                    "value": entry.value,
                    "updatedAt": iso.string(from: entry.updatedAt)
                ]
                if let note = entry.note { dict["note"] = note }
                return jsonResult(dict)
            } catch {
                return textResult(error.localizedDescription, isError: true)
            }

        case "set_secret":
            guard let secretName = arguments["name"] as? String,
                  let value = arguments["value"] as? String else {
                return textResult("Missing 'name' or 'value' argument.", isError: true)
            }
            let note = arguments["note"] as? String
            do {
                let summary = try secretVault.set(name: secretName, value: value, note: note)
                return jsonResult([
                    "status": "saved",
                    "name": summary.name,
                    "maskedPreview": summary.maskedPreview
                ])
            } catch {
                return textResult(error.localizedDescription, isError: true)
            }

        case "delete_secret":
            guard let secretName = arguments["name"] as? String, !secretName.isEmpty else {
                return textResult("Missing 'name' argument.", isError: true)
            }
            do {
                try secretVault.delete(name: secretName)
                return jsonResult(["status": "deleted", "name": secretName])
            } catch {
                return textResult(error.localizedDescription, isError: true)
            }

        default:
            for provider in externalMCPProviders {
                if let result = provider.handleMCPTool(name: name, arguments: arguments) {
                    return result
                }
            }
            return textResult("Unknown tool: \(name)", isError: true)
        }
    }

    private static func makeToolDefinition(
        name: String,
        description: String,
        properties: [String: [String: String]] = [:],
        required: [String] = []
    ) -> [String: Any] {
        var schema: [String: Any] = [
            "type": "object",
            "properties": properties
        ]
        if !required.isEmpty {
            schema["required"] = required
        }
        return [
            "name": name,
            "description": description,
            "inputSchema": schema
        ]
    }

    private func readMCPResource(uri: String) -> [String: Any]? {
        func jsonResource(_ payload: [String: Any]) -> [String: Any] {
            let text: String
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let jsonString = String(data: data, encoding: .utf8) {
                text = jsonString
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
        case "claippy://clipboard/latest":
            guard let latest = clipboardManager.history.first else {
                return jsonResource(["empty": true])
            }
            return jsonResource(serializeItem(latest, includeRawSecret: false))

        case "claippy://clipboard/context":
            let payload = buildClipboardContextPayload(
                query: "",
                appFilter: nil,
                typeFilter: nil,
                sinceMinutes: nil,
                limit: 15,
                includeQueue: true,
                includeSecrets: false
            )
            return jsonResource(payload)

        case "claippy://clipboard/queue":
            let items = clipboardManager.queue.map { serializeItem($0, includeRawSecret: false) }
            return jsonResource([
                "queueModeEnabled": clipboardManager.isQueueModeEnabled,
                "count": items.count,
                "items": items
            ])

        default:
            for provider in externalMCPProviders {
                if let res = provider.readMCPResource(uri: uri) {
                    return res
                }
            }
            return nil
        }
    }

    public var totalMCPToolCount: Int {
        Self.mcpToolDefinitions.count + externalMCPProviders.reduce(0) { $0 + $1.mcpToolDefinitions.count }
    }

    public var totalMCPResourceCount: Int {
        Self.mcpResourceDefinitions.count + externalMCPProviders.reduce(0) { $0 + $1.mcpResourceDefinitions.count }
    }

    private static var mcpResourceDefinitions: [[String: Any]] {
        [
            [
                "uri": "claippy://clipboard/latest",
                "name": "Latest Clipboard Item",
                "description": "The user's current active macOS clipboard entry with detected content types, URLs, and source app (secrets redacted).",
                "mimeType": "application/json"
            ],
            [
                "uri": "claippy://clipboard/context",
                "name": "Recent Clipboard Context",
                "description": "Structured bundle of the 15 most recent clipboard entries with content classification, timestamps, source apps, and active Copy-Queue.",
                "mimeType": "application/json"
            ],
            [
                "uri": "claippy://clipboard/queue",
                "name": "Clipboard Copy-Queue",
                "description": "Items staged in cl(AI)ppy's FIFO Copy-Queue.",
                "mimeType": "application/json"
            ]
        ]
    }

    private static var mcpToolDefinitions: [[String: Any]] {
        [
            makeToolDefinition(
                name: "get_clipboard_context",
                description: "Retrieve relevant structured context from the user's macOS clipboard (current item, semantically/lexically ranked recent clips with content kinds, extracted URLs, source apps, timestamps, and Copy-Queue). Secrets are redacted by default.",
                properties: [
                    "query": ["type": "string", "description": "Optional topic or keywords to rank the most relevant clipboard items (uses hybrid semantic + keyword + recency scoring)."],
                    "app": ["type": "string", "description": "Optional source app filter (e.g., Terminal, Xcode, Safari)."],
                    "type": ["type": "string", "description": "Optional content type filter: text, image, files, or all."],
                    "since_minutes": ["type": "integer", "description": "Optional lookback window in minutes (e.g., 30 for clips from the last 30 minutes)."],
                    "limit": ["type": "integer", "description": "Maximum number of relevant items to return (1-50, default 10)."],
                    "include_queue": ["type": "boolean", "description": "Include staged Copy-Queue items (default true)."],
                    "include_secrets": ["type": "boolean", "description": "If true, include unredacted secret values (default false)."]
                ]
            ),
            makeToolDefinition(
                name: "get_latest_clipboard",
                description: "Return the user's current active macOS clipboard item with detected content kinds (url, json, code, error, terminal, file_path, etc.), URLs, source app, and timestamp.",
                properties: [
                    "include_secrets": ["type": "boolean", "description": "If true, return unredacted secret value if the latest clip is a secret (default false)."]
                ]
            ),
            makeToolDefinition(
                name: "list_clipboard_queue",
                description: "List items currently staged in the user's FIFO Copy-Queue in cl(AI)ppy.",
                properties: [
                    "include_secrets": ["type": "boolean", "description": "If true, include unredacted secret text (default false)."]
                ]
            ),
            makeToolDefinition(
                name: "search_clipboard",
                description: "Search recent macOS clipboard history in cl(AI)ppy by keyword and/or source application. Detected secrets are redacted by default unless include_secrets is true.",
                properties: [
                    "query": ["type": "string", "description": "Optional case-insensitive search query."],
                    "app": ["type": "string", "description": "Optional source application name filter (e.g., Terminal, Safari)."],
                    "limit": ["type": "integer", "description": "Maximum number of items to return (1-100, default 20)."],
                    "include_secrets": ["type": "boolean", "description": "If true, return unredacted text for detected clipboard secrets (default false)."]
                ]
            ),
            makeToolDefinition(
                name: "get_clipboard_item",
                description: "Retrieve a specific clipboard history item by its UUID.",
                properties: [
                    "id": ["type": "string", "description": "UUID of the clipboard item."],
                    "raw": ["type": "boolean", "description": "If true, return unredacted text for a detected secret item."]
                ],
                required: ["id"]
            ),
            makeToolDefinition(
                name: "copy_to_clipboard",
                description: "Write text to the macOS system clipboard via cl(AI)ppy.",
                properties: [
                    "text": ["type": "string", "description": "Text to copy onto the clipboard."]
                ],
                required: ["text"]
            ),
            makeToolDefinition(
                name: "list_secrets",
                description: "List all named secrets stored in the cl(AI)ppy macOS Keychain Vault (returns names, notes, and masked previews only)."
            ),
            makeToolDefinition(
                name: "get_secret",
                description: "Retrieve a named secret's value from the cl(AI)ppy macOS Keychain Vault.",
                properties: [
                    "name": ["type": "string", "description": "Exact name of the secret (e.g., OPENAI_API_KEY)."]
                ],
                required: ["name"]
            ),
            makeToolDefinition(
                name: "set_secret",
                description: "Store or update a named secret in the cl(AI)ppy macOS Keychain Vault.",
                properties: [
                    "name": ["type": "string", "description": "Name of the secret (e.g., OPENAI_API_KEY)."],
                    "value": ["type": "string", "description": "Secret value to encrypt and store in Keychain."],
                    "note": ["type": "string", "description": "Optional human-readable note."]
                ],
                required: ["name", "value"]
            ),
            makeToolDefinition(
                name: "delete_secret",
                description: "Delete a named secret from the cl(AI)ppy macOS Keychain Vault.",
                properties: [
                    "name": ["type": "string", "description": "Name of the secret to remove."]
                ],
                required: ["name"]
            )
        ]
    }
}
