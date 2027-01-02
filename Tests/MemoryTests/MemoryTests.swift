import CaptureKit
import clAIppyCore
import Foundation
import LauncherCore
import MemoryKit
import Testing

private final class DummyPasteboard: PasteboardClient {
    var changeCount: Int = 0
    var currentContent: ClipboardContent?
    func isSensitiveOrTransient() -> Bool { false }
    func readContent() -> ClipboardContent? { currentContent }
    func writeContent(_ content: ClipboardContent) {
        currentContent = content
        changeCount += 1
    }
}

private func makeEphemeralDefaults() -> UserDefaults {
    let suite = "MemoryTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@Suite("MemoryKit")
@MainActor
struct MemoryTests {
    @Test("LocalEmbeddingService encodes/decodes vectors and scores similar text higher")
    func embeddingSimilarityAndCodec() {
        let service = LocalEmbeddingService()
        let v1 = service.embed("macOS screen recording permissions error dialog")
        let v2 = service.embed("permission error when recording mac screen")
        let v3 = service.embed("chocolate chip cookie baking recipe")

        #expect(!v1.isEmpty)
        let roundTripped = LocalEmbeddingService.decodeVector(LocalEmbeddingService.encodeVector(v1))
        #expect(roundTripped == v1)

        let relatedSim = LocalEmbeddingService.cosineSimilarity(v1, v2)
        let unrelatedSim = LocalEmbeddingService.cosineSimilarity(v1, v3)
        #expect(relatedSim > unrelatedSim)
    }

    @Test("MemoryStore indexes documents with SQLite FTS5 + vector hybrid search")
    func memoryStoreHybridSearch() throws {
        let store = try MemoryStore(databasePath: ":memory:")

        try store.upsert(
            document: MemoryDocument(
                id: "shot-1",
                kind: .screenshot,
                title: "Xcode compiler failure",
                body: "Cannot convert value of type String to Int in AuthService.swift",
                tags: ["xcode", "error", "swift"],
                filePath: "/tmp/shot-1.png",
                sourceApp: "Xcode"
            )
        )
        try store.upsert(
            document: MemoryDocument(
                id: "shot-2",
                kind: .screenshot,
                title: "March Cloud Pricing Table",
                body: "Starter $19/mo, Pro $49/mo, Enterprise custom billing",
                tags: ["pricing", "finance"],
                filePath: "/tmp/shot-2.png",
                sourceApp: "Safari"
            )
        )

        let pricingHits = store.searchDocuments(query: "pricing billing")
        #expect(pricingHits.first?.document.id == "shot-2")

        let errorHits = store.searchDocuments(query: "AuthService compiler")
        #expect(errorHits.first?.document.id == "shot-1")

        try store.deleteDocument(id: "shot-1")
        #expect(store.listDocuments().count == 1)
    }

    @Test("LocalLLMThoughtExtractor extracts todos, due hints, and tags offline")
    func heuristicAndJSONThoughtExtraction() {
        let brainDump = """
        Remind me to email Alex the Q1 deck by Friday and also fix the dark mode toggle tomorrow.
        Need to buy coffee beans today.
        """
        let extracted = LocalLLMThoughtExtractor.extractHeuristically(from: brainDump)

        #expect(extracted.todos.count == 3)
        #expect(extracted.todos[0].title.lowercased().contains("email alex"))
        #expect(extracted.todos[0].dueHint?.lowercased() == "by friday")
        #expect(extracted.todos[1].title.lowercased().contains("fix the dark mode toggle"))
        #expect(extracted.todos[1].dueHint?.lowercased() == "tomorrow")
        #expect(extracted.todos[2].dueHint?.lowercased() == "today")
        #expect(extracted.tags.contains("email"))
        #expect(extracted.tags.contains("code"))

        // Verify fenced LLM JSON parsing
        let rawJSON = """
        ```json
        {
          "summary": "Follow up on release",
          "tags": ["release", "swift"],
          "todos": [
            {"title": "Tag v1.3.0 on GitHub", "due_hint": "today", "tags": ["release"]}
          ]
        }
        ```
        """
        let parsed = LocalLLMThoughtExtractor.parseLLMJSON(rawJSON, fallbackText: "", backend: "Ollama")
        #expect(parsed?.summary == "Follow up on release")
        #expect(parsed?.todos.count == 1)
        #expect(parsed?.todos.first?.title == "Tag v1.3.0 on GitHub")
        #expect(parsed?.todos.first?.dueHint == "today")
    }

    @Test("MemoryManager indexes captures and deduplicates suggested todos")
    func memoryManagerCaptureIndexingAndTodoDedup() async throws {
        let store = try MemoryStore(databasePath: ":memory:")
        let manager = MemoryManager(store: store, userDefaults: makeEphemeralDefaults())
        manager.llmConfig.useAppleFoundationModels = false

        let asset = CapturedAsset(
            kind: .screenshot,
            filePath: "/tmp/demo-shot.png",
            label: "Stripe API Dashboard",
            tags: ["stripe", "billing"],
            ocrText: "Webhook endpoint succeeded 200 OK",
            sourceAppName: "Arc",
            pixelWidth: 800,
            pixelHeight: 600
        )
        manager.indexCapturedAsset(asset)

        let hits = manager.search(query: "stripe webhook")
        #expect(hits.first?.document.id == "asset:\(asset.id.uuidString)")

        // Capture same reminder twice — should not create duplicate suggested todos
        _ = await manager.captureThought("Remind me to ship phase 2 tonight", sourceKind: .voiceNote)
        _ = await manager.captureThought("Need to ship phase 2 tonight", sourceKind: .thought)
        #expect(manager.suggestedTodos.count == 1)

        let todo = try #require(manager.suggestedTodos.first)
        manager.acceptSuggestedTodo(todo)
        #expect(manager.suggestedTodos.isEmpty)
        #expect(manager.activeTodos.count == 1)

        manager.toggleComplete(manager.activeTodos[0])
        #expect(manager.completedTodos.count == 1)
    }

    @Test("AgentServerRouter exposes MemoryKit MCP tools end-to-end")
    func memoryKitMCPToolsIntegration() throws {
        let store = try MemoryStore(databasePath: ":memory:")
        let memory = MemoryManager(store: store, userDefaults: makeEphemeralDefaults())
        try store.upsert(
            document: MemoryDocument(
                id: "doc-mcp",
                kind: .screenshot,
                title: "Docker compose networking error",
                body: "ECONNREFUSED 127.0.0.1:5432 postgres",
                tags: ["docker", "postgres"]
            )
        )
        memory.refresh()

        let clipboard = ClipboardManager(
            pasteboard: DummyPasteboard(),
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )
        let vault = SecretVaultManager(store: InMemorySecretVaultStore())
        let router = AgentServerRouter(
            clipboardManager: clipboard,
            secretVault: vault,
            tokenProvider: { "secret-token" },
            externalMCPProviders: [memory]
        )

        func callMCP(method: String, params: [String: Any] = [:]) -> [String: Any] {
            let payload: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
            let body = try! JSONSerialization.data(withJSONObject: payload)
            let req = HTTPRequest(
                method: "POST",
                rawTarget: "/mcp",
                headers: ["host": "127.0.0.1:41923", "authorization": "Bearer secret-token"],
                body: body
            )
            let resp = router.handle(req)
            #expect(resp.statusCode == 200)
            return (try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any]) ?? [:]
        }

        // tools/list includes MemoryKit tools
        let listResp = callMCP(method: "tools/list")
        let tools = ((listResp["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        #expect(toolNames.contains("search_memory"))
        #expect(toolNames.contains("list_todos"))
        #expect(toolNames.contains("add_todo"))
        #expect(toolNames.contains("complete_todo"))

        // add_todo via MCP
        let addResp = callMCP(method: "tools/call", params: [
            "name": "add_todo",
            "arguments": ["title": "Review PR #42", "due_hint": "tomorrow"],
        ])
        #expect(((addResp["result"] as? [String: Any])?["isError"] as? Bool) == false)
        #expect(memory.activeTodos.count == 1)
        let addedID = memory.activeTodos[0].id.uuidString

        // complete_todo via MCP
        let doneResp = callMCP(method: "tools/call", params: [
            "name": "complete_todo",
            "arguments": ["id": addedID],
        ])
        #expect(((doneResp["result"] as? [String: Any])?["isError"] as? Bool) == false)
        #expect(memory.completedTodos.count == 1)

        // search_memory via MCP
        let searchResp = callMCP(method: "tools/call", params: [
            "name": "search_memory",
            "arguments": ["query": "postgres docker"],
        ])
        let contentArr = ((searchResp["result"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
        let text = contentArr.first?["text"] as? String ?? ""
        #expect(text.contains("Docker compose networking error"))
    }

    @Test("Zero-copy SIMD cosine similarity matches standard formula and scales cleanly across 300 docs")
    func zeroCopySIMDCosineAndSearchLatency() throws {
        let embedder = LocalEmbeddingService()
        let v1 = embedder.embed("swift memory optimization metal gpu")
        let v2 = embedder.embed("gpu and memory optimization in swift")
        let expected = LocalEmbeddingService.cosineSimilarity(v1, v2)
        let rawData = LocalEmbeddingService.encodeVector(v2)
        let zeroCopy = rawData.withUnsafeBytes { ptr in
            LocalEmbeddingService.cosineSimilarity(
                query: v1,
                rawBytes: ptr.baseAddress!,
                byteCount: rawData.count
            )
        }
        #expect(abs(expected - zeroCopy) < 1e-5)

        let store = try MemoryStore(databasePath: ":memory:", embedder: embedder)
        for i in 0..<300 {
            try store.upsert(
                document: MemoryDocument(
                    id: "bulk-\(i)",
                    kind: .screenshot,
                    title: i == 177 ? "Metal GPU Texture Budget Report" : "Sample capture item \(i)",
                    body: i == 177 ? "VRAM footprint reduced by 90 percent with downsampling" : "Routine log line \(i)",
                    tags: i == 177 ? ["gpu", "memory", "performance"] : ["log"]
                )
            )
        }

        let start = CFAbsoluteTimeGetCurrent()
        let hits = store.searchDocuments(query: "gpu memory performance", limit: 10)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        #expect(hits.first?.document.id == "bulk-177")
        #expect(elapsedMs < 350.0)
    }

    @Test("MCP exposes rich ranked clipboard context, latest clip, queue, and MCP resources")
    func mcpRichClipboardContextAndResources() throws {
        let store = try MemoryStore(databasePath: ":memory:")
        let memory = MemoryManager(store: store, userDefaults: makeEphemeralDefaults())

        final class AppBox: @unchecked Sendable {
            var current = SourceAppInfo(name: "Terminal", bundleID: "com.apple.Terminal")
        }
        let appBox = AppBox()
        let pb = DummyPasteboard()
        let clipboard = ClipboardManager(
            pasteboard: pb,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false,
            frontmostAppProvider: { appBox.current }
        )
        clipboard.onItemRecorded = { item in
            guard !item.isSecret, case .text(let s) = item.content else { return }
            let meta = ClipboardContextAnalyzer.analyze(item)
            memory.indexClipboardText(s, id: item.id, sourceApp: item.sourceAppName, tags: meta.contentKinds, createdAt: item.copiedAt)
        }

        // Record 3 clips: a docker error, a URL+JSON snippet, and a secret (must be redacted)
        pb.currentContent = .text("Fatal error: ECONNREFUSED 127.0.0.1:5432 docker postgres")
        pb.changeCount += 1
        clipboard.checkClipboard()

        appBox.current = SourceAppInfo(name: "Safari", bundleID: "com.apple.Safari")
        clipboard.setQueueMode(true)
        pb.currentContent = .text("Check docs at https://modelcontextprotocol.io/docs for MCP resources")
        pb.changeCount += 1
        clipboard.checkClipboard()
        clipboard.setQueueMode(false)

        pb.currentContent = .text("sk-proj-secretvalue1234567890abcdefghijklmnop")
        pb.changeCount += 1
        clipboard.checkClipboard()

        let vault = SecretVaultManager(store: InMemorySecretVaultStore())
        let router = AgentServerRouter(
            clipboardManager: clipboard,
            secretVault: vault,
            tokenProvider: { "tok" },
            externalMCPProviders: [memory]
        )

        func callMCP(method: String, params: [String: Any] = [:]) -> [String: Any] {
            let payload: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
            let body = try! JSONSerialization.data(withJSONObject: payload)
            let req = HTTPRequest(
                method: "POST",
                rawTarget: "/mcp",
                headers: ["host": "127.0.0.1:41923", "authorization": "Bearer tok"],
                body: body
            )
            let resp = router.handle(req)
            #expect(resp.statusCode == 200)
            return (try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any]) ?? [:]
        }

        // 1. initialize advertises tools + resources
        let initResp = callMCP(method: "initialize")
        let caps = ((initResp["result"] as? [String: Any])?["capabilities"] as? [String: Any]) ?? [:]
        #expect(caps["tools"] != nil)
        #expect(caps["resources"] != nil)

        // 2. get_clipboard_context ranks docker error first for query "docker postgres" and redacts latest secret
        let ctxResp = callMCP(method: "tools/call", params: [
            "name": "get_clipboard_context",
            "arguments": ["query": "docker postgres", "include_queue": true]
        ])
        let ctxText = ((((ctxResp["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String) ?? ""
        #expect(ctxText.contains("ECONNREFUSED"))
        #expect(ctxText.contains("modelcontextprotocol.io"))
        #expect(!ctxText.contains("secretvalue1234567890"))

        // 3. get_latest_clipboard returns redacted latest secret by default
        let latestResp = callMCP(method: "tools/call", params: ["name": "get_latest_clipboard", "arguments": [:]])
        let latestText = ((((latestResp["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String) ?? ""
        #expect(latestText.contains("\"redacted\" : true"))
        #expect(!latestText.contains("secretvalue1234567890"))

        // 4. resources/list includes clipboard + captures + todos resources
        let resList = callMCP(method: "resources/list")
        let resources = ((resList["result"] as? [String: Any])?["resources"] as? [[String: Any]]) ?? []
        let uris = Set(resources.compactMap { $0["uri"] as? String })
        #expect(uris.contains("claippy://clipboard/latest"))
        #expect(uris.contains("claippy://clipboard/context"))
        #expect(uris.contains("claippy://clipboard/queue"))
        #expect(uris.contains("claippy://captures/recent"))
        #expect(uris.contains("claippy://todos/open"))

        // 5. resources/read returns JSON payload for claippy://clipboard/context
        let readRes = callMCP(method: "resources/read", params: ["uri": "claippy://clipboard/context"])
        let contents = ((readRes["result"] as? [String: Any])?["contents"] as? [[String: Any]]) ?? []
        let readText = contents.first?["text"] as? String ?? ""
        #expect(readText.contains("modelcontextprotocol.io"))
        #expect(readText.contains("\"queueCount\" : 1"))
    }
}
