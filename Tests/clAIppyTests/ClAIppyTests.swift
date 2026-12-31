import clAIppyCore
import Foundation
import Testing

private final class MockPasteboardClient: PasteboardClient {
    var changeCount: Int = 0
    var sensitiveOrTransient: Bool = false
    var currentContent: ClipboardContent?
    var writtenContents: [ClipboardContent] = []

    func isSensitiveOrTransient() -> Bool {
        sensitiveOrTransient
    }

    func readContent() -> ClipboardContent? {
        currentContent
    }

    func writeContent(_ content: ClipboardContent) {
        writtenContents.append(content)
        currentContent = content
        changeCount += 1
    }

    func simulateCopy(_ content: ClipboardContent?, sensitive: Bool = false) {
        sensitiveOrTransient = sensitive
        currentContent = content
        changeCount += 1
    }
}

private final class ValueBox<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

private func makeEphemeralDefaults() -> UserDefaults {
    let suiteName = "clAIppyTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return defaults
}

@Suite("cl(AI)ppy")
@MainActor
struct ClAIppyTests {
    @Test("Preserves raw whitespace while sanitizing display preview")
    func preservesRawWhitespaceWhileSanitizingPreview() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )

        let indentedCode = "    func greet() {\n        print(\"hi\")\n    }\n"
        pasteboard.simulateCopy(.text(indentedCode))
        manager.checkClipboard()

        #expect(manager.history.count == 1)
        #expect(manager.history.first?.content == .text(indentedCode))
        #expect(manager.history.first?.content.previewTitle == "func greet() { print(\"hi\") }")
    }

    @Test("Skips sensitive and transient pasteboard entries")
    func skipsSensitiveAndTransientEntries() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )

        pasteboard.simulateCopy(.text("super-secret-password"), sensitive: true)
        manager.checkClipboard()

        #expect(manager.history.isEmpty)

        pasteboard.simulateCopy(.text("public note"), sensitive: false)
        manager.checkClipboard()

        #expect(manager.history.count == 1)
        #expect(manager.history.first?.content == .text("public note"))
    }

    @Test("Deduplicates entries and promotes re-copied items to top")
    func deduplicatesAndPromotesToTop() {
        let pasteboard = MockPasteboardClient()
        let now = ValueBox(Date(timeIntervalSince1970: 1_000))
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false,
            dateProvider: { now.value }
        )

        pasteboard.simulateCopy(.text("first"))
        manager.checkClipboard()

        now.value = Date(timeIntervalSince1970: 1_010)
        pasteboard.simulateCopy(.text("second"))
        manager.checkClipboard()

        now.value = Date(timeIntervalSince1970: 1_020)
        pasteboard.simulateCopy(.text("first"))
        manager.checkClipboard()

        #expect(manager.history.map(\.content) == [.text("first"), .text("second")])
        #expect(manager.history.first?.copiedAt == Date(timeIntervalSince1970: 1_020))
    }

    @Test("Enforces maxHistory and maxImages limits")
    func enforcesMaxHistoryAndMaxImages() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            maxHistory: 4,
            maxImages: 2,
            captureInitialItem: false,
            startImmediately: false
        )

        let img1 = ImagePayload(pngData: Data([0x01, 0x02]), pixelWidth: 100, pixelHeight: 100)
        let img2 = ImagePayload(pngData: Data([0x03, 0x04]), pixelWidth: 200, pixelHeight: 100)
        let img3 = ImagePayload(pngData: Data([0x05, 0x06]), pixelWidth: 300, pixelHeight: 100)

        pasteboard.simulateCopy(.image(img1))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("keep me"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.image(img2))
        manager.checkClipboard()
        pasteboard.simulateCopy(.image(img3))
        manager.checkClipboard()

        #expect(manager.history.map(\.content) == [.image(img3), .image(img2), .text("keep me")])

        pasteboard.simulateCopy(.text("a"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("b"))
        manager.checkClipboard()

        #expect(manager.history.count == 4)
        #expect(manager.history.first?.content == .text("b"))
    }

    @Test("Copying from history writes back and promotes without duplicating")
    func copyToClipboardWritesBackAndPromotesWithoutDuplicating() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )

        pasteboard.simulateCopy(.text("older"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("newer"))
        manager.checkClipboard()

        let olderItem = manager.history[1]
        manager.copyToClipboard(olderItem)
        manager.checkClipboard()

        #expect(pasteboard.writtenContents.last == .text("older"))
        #expect(manager.history.map(\.content) == [.text("older"), .text("newer")])
    }

    @Test("Search filters across text, file names, and source app names")
    func searchFiltersByTextFilesAndSourceApp() {
        let pasteboard = MockPasteboardClient()
        let currentApp = ValueBox(SourceAppInfo(name: "Terminal", bundleID: "com.apple.Terminal"))
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false,
            frontmostAppProvider: { currentApp.value }
        )

        pasteboard.simulateCopy(.text("git status --short"))
        manager.checkClipboard()

        currentApp.value = SourceAppInfo(name: "Finder", bundleID: "com.apple.finder")
        let fileURL = URL(fileURLWithPath: "/Users/test/Desktop/QuarterlyReport.pdf")
        pasteboard.simulateCopy(.files([fileURL]))
        manager.checkClipboard()

        #expect(manager.filteredHistory(matching: "git").count == 1)
        #expect(manager.filteredHistory(matching: "quarterly").count == 1)
        #expect(manager.filteredHistory(matching: "terminal").count == 1)
        #expect(manager.filteredHistory(matching: "  ").count == 2)
        #expect(manager.filteredHistory(matching: "nonexistent").isEmpty)
    }

    @Test("Removing a single item and clearing history")
    func removeAndClearHistory() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )

        pasteboard.simulateCopy(.text("one"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("two"))
        manager.checkClipboard()

        manager.remove(manager.history[0])
        #expect(manager.history.map(\.content) == [.text("one")])

        manager.clearHistory()
        #expect(manager.history.isEmpty)
    }

    @Test("Sanitize single-line preview collapses whitespace and truncates with ellipsis")
    func sanitizeSingleLinePreviewTruncatesWithEllipsis() {
        let longText = "   hello   \n\t  world  " + String(repeating: "x", count: 40)
        let preview = ClipboardContent.sanitizeSingleLinePreview(longText, maxLength: 15)
        #expect(preview == "hello world xxx…")
    }

    @Test("LaunchAtLoginManager detects non-app bundle environment")
    func launchAtLoginDetectsNonAppBundle() {
        let manager = LaunchAtLoginManager(bundleURL: URL(fileURLWithPath: "/tmp/clAIppy"))
        #expect(!manager.isSupportedInCurrentEnvironment)
        #expect(!manager.isEnabled)
    }

    // MARK: - Secret Shield Tests

    @Test("SecretDetector identifies API keys, JWTs, auth headers, and .env secrets without false positives")
    func secretDetectorMasksCommonSecrets() {
        let logSnippet = """
        curl -H "Authorization: Bearer superSecretTokenValue98765" \\
             -H "X-Key: sk-proj-abcdef12345678909a2f"
        DATABASE_PASSWORD=myStrongDbPassword42
        """

        let info = SecretDetector.analyze(logSnippet)
        #expect(info != nil)
        #expect(info?.matchCount == 3)
        #expect(info?.redactedText.contains("Bearer ••••8765") == true)
        #expect(info?.redactedText.contains("sk-••••9a2f") == true)
        #expect(info?.redactedText.contains("DATABASE_PASSWORD=••••rd42") == true)
        #expect(info?.redactedText.contains("superSecretTokenValue98765") == false)

        // Already redacted output should not trigger again.
        #expect(SecretDetector.analyze(info!.redactedText) == nil)

        // Normal prose and URLs should not trigger.
        #expect(SecretDetector.analyze("Meet at 3pm to review https://example.com/docs/getting-started") == nil)
    }

    @Test("Secret Shield auto-expires secrets after 60s unless kept, and supports redacted paste")
    func secretShieldAutoExpiresAndRedacts() {
        let pasteboard = MockPasteboardClient()
        let now = ValueBox(Date(timeIntervalSince1970: 5_000))
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            secretExpirationInterval: 60,
            captureInitialItem: false,
            startImmediately: false,
            dateProvider: { now.value }
        )

        let secret = "OPENAI_API_KEY=sk-proj-1234567890abcdef9a2f"
        pasteboard.simulateCopy(.text(secret))
        manager.checkClipboard()

        guard let secretItem = manager.history.first else {
            Issue.record("Expected secret item to be captured")
            return
        }
        #expect(secretItem.isSecret)
        #expect(secretItem.safePreviewTitle.contains("••••9a2f"))
        #expect(!secretItem.safePreviewTitle.contains("1234567890"))

        // Copy redacted version writes masked text without re-capturing a duplicate.
        manager.copyRedactedToClipboard(secretItem)
        manager.checkClipboard()
        if case .text(let written) = pasteboard.writtenContents.last {
            #expect(written == "OPENAI_API_KEY=sk-••••9a2f")
        } else {
            Issue.record("Expected redacted text on pasteboard")
        }

        // Advance past 60s expiration -> secret auto-purges.
        now.value = Date(timeIntervalSince1970: 5_061)
        manager.checkClipboard()
        #expect(manager.history.isEmpty)

        // Copy another secret and explicitly keep it -> survives past 60s.
        pasteboard.simulateCopy(.text("ghp_1234567890abcdefghij123456"))
        manager.checkClipboard()
        let keptItem = manager.history.first!
        manager.keepSecret(keptItem)

        now.value = Date(timeIntervalSince1970: 5_200)
        manager.checkClipboard()
        #expect(manager.history.count == 1)
    }

    // MARK: - Copy-Queue (FIFO) Tests

    @Test("Copy-Queue records copies in FIFO order and pops sequentially without re-enqueueing")
    func copyQueueFIFOOrderAndPop() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )

        manager.setQueueMode(true)

        pasteboard.simulateCopy(.text("Alice"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("alice@example.com"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("ORD-90210"))
        manager.checkClipboard()

        // History is LIFO (newest first), Queue is FIFO (oldest first).
        #expect(manager.history.map(\.content) == [.text("ORD-90210"), .text("alice@example.com"), .text("Alice")])
        #expect(manager.queue.map(\.content) == [.text("Alice"), .text("alice@example.com"), .text("ORD-90210")])

        let first = manager.popNextFromQueue()
        manager.checkClipboard()
        #expect(first?.content == .text("Alice"))
        #expect(pasteboard.writtenContents.last == .text("Alice"))
        #expect(manager.queue.count == 2)

        let second = manager.popNextFromQueue()
        manager.checkClipboard()
        #expect(second?.content == .text("alice@example.com"))

        let third = manager.popNextFromQueue()
        manager.checkClipboard()
        #expect(third?.content == .text("ORD-90210"))

        #expect(manager.popNextFromQueue() == nil)
        #expect(manager.queue.isEmpty)
    }

    // MARK: - Instant Clipboard Diff Tests

    @Test("ClipboardDiff auto-selects word diff for single-line and line diff for multiline")
    func clipboardDiffWordsAndLines() {
        let urlDiff = ClipboardDiff.diff(
            older: "https://api.example.com/v1/users?limit=10",
            newer: "https://api.example.com/v2/users?limit=50",
            mode: .auto
        )
        #expect(urlDiff.resolvedMode == .words)
        #expect(!urlDiff.isIdentical)
        #expect(urlDiff.addedCount == 2)
        #expect(urlDiff.removedCount == 2)

        let multilineDiff = ClipboardDiff.diff(
            older: "line 1\nold line 2\nline 3",
            newer: "line 1\nnew line 2\nline 3\nline 4",
            mode: .auto
        )
        #expect(multilineDiff.resolvedMode == .lines)
        #expect(multilineDiff.addedCount == 2)
        #expect(multilineDiff.removedCount == 1)
        #expect(multilineDiff.unifiedText.contains("- old line 2"))
        #expect(multilineDiff.unifiedText.contains("+ new line 2"))
        #expect(multilineDiff.unifiedText.contains("+ line 4"))

        let sameDiff = ClipboardDiff.diff(older: "identical", newer: "identical")
        #expect(sameDiff.isIdentical)
    }

    @Test("latestTwoTextItems skips non-text items and returns older before newer")
    func latestTwoTextItemsSkipsImages() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )

        pasteboard.simulateCopy(.text("first text"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.image(ImagePayload(pngData: Data([0x01]), pixelWidth: 10, pixelHeight: 10)))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("second text"))
        manager.checkClipboard()

        let pair = manager.latestTwoTextItems()
        #expect(pair?.older.content == .text("first text"))
        #expect(pair?.newer.content == .text("second text"))
    }

    // MARK: - Smart Clipboard Pipes Tests

    @Test("ClipboardTransformer strips URL trackers, builds Markdown link, and extracts query JSON")
    func clipboardPipesURLTransforms() {
        let dirtyURL = "https://www.example.com/posts/swift?id=42&utm_source=twitter&fbclid=abc123"
        let analysis = ClipboardTransformer.analyze(dirtyURL)

        #expect(analysis.badgeLabel == "URL")
        let cleanOption = analysis.options.first { $0.id == "url.clean" }
        #expect(cleanOption?.output == "https://www.example.com/posts/swift?id=42")

        let mdOption = analysis.options.first { $0.id == "url.markdown" }
        #expect(mdOption?.output == "[example.com/posts/swift](\(dirtyURL))")

        let jsonOption = analysis.options.first { $0.id == "url.queryJson" }
        #expect(jsonOption?.output.contains("\"id\" : \"42\"") == true)
    }

    @Test("ClipboardTransformer handles JSON pretty-print, minify, and stringified JSON unescape")
    func clipboardPipesJSONTransforms() {
        let rawJSON = #"{"b":2,"a":1}"#
        let analysis = ClipboardTransformer.analyze(rawJSON)
        #expect(analysis.badgeLabel == "JSON")
        #expect(analysis.options.first { $0.id == "json.pretty" }?.output.contains("\n") == true)
        #expect(analysis.options.first { $0.id == "json.minify" }?.output == #"{"a":1,"b":2}"#)

        let stringified = #""{\"hello\":\"world\"}""#
        let unescaped = ClipboardTransformer.analyze(stringified)
        #expect(unescaped.badgeLabel == "JSON String")
        #expect(unescaped.options.first { $0.id == "json.unescapeMinify" }?.output == #"{"hello":"world"}"#)
    }

    @Test("ClipboardTransformer detects hex and RGB colors and converts formats")
    func clipboardPipesColorTransforms() {
        let hexAnalysis = ClipboardTransformer.analyze("#3B82F6")
        #expect(hexAnalysis.detectedColor != nil)
        #expect(hexAnalysis.options.first { $0.id == "color.rgb" }?.output == "rgb(59, 130, 246)")
        #expect(hexAnalysis.options.first { $0.id == "color.hsl" }?.output == "hsl(217, 91%, 60%)")
        #expect(hexAnalysis.options.first { $0.id == "color.swiftui" }?.output == "Color(red: 0.231, green: 0.510, blue: 0.965)")

        let rgbAnalysis = ClipboardTransformer.analyze("rgb(255, 0, 128)")
        #expect(rgbAnalysis.detectedColor?.hexString == "#FF0080")
    }

    @Test("ClipboardTransformer detects Unix timestamps and ISO-8601 dates")
    func clipboardPipesDateTransforms() {
        let utc = TimeZone(secondsFromGMT: 0)!
        let unixAnalysis = ClipboardTransformer.analyze("1700000000", timeZone: utc)
        #expect(unixAnalysis.options.first { $0.id == "date.iso" }?.output == "2023-11-14T22:13:20Z")

        let isoAnalysis = ClipboardTransformer.analyze("2023-11-14T22:13:20Z", timeZone: utc)
        #expect(isoAnalysis.options.first { $0.id == "date.unix" }?.output == "1700000000")
    }

    @Test("ClipboardTransformer offers deduplicate, sort, SQL IN, and JSON array for multi-line lists")
    func clipboardPipesMultilineListTransforms() {
        let list = "banana\napple\nbanana\no'connor"
        let analysis = ClipboardTransformer.analyze(list)

        #expect(analysis.options.first { $0.id == "list.dedupe" }?.output == "banana\napple\no'connor")
        #expect(analysis.options.first { $0.id == "list.sort" }?.output == "apple\nbanana\nbanana\no'connor")
        #expect(analysis.options.first { $0.id == "list.comma" }?.output == "banana, apple, banana, o'connor")
        #expect(analysis.options.first { $0.id == "list.sqlIn" }?.output == "IN ('banana', 'apple', 'banana', 'o''connor')")
        #expect(analysis.options.first { $0.id == "list.jsonArray" }?.output == #"["banana","apple","banana","o'connor"]"#)
    }

    // MARK: - Stitch Mode Tests

    @Test("ClipboardStitcher merges multiple items with chosen separators")
    func clipboardStitcherSeparators() {
        let items = [
            ClipboardItem(content: .text("alpha")),
            ClipboardItem(content: .text("beta")),
            ClipboardItem(content: .files([URL(fileURLWithPath: "/tmp/file.txt")]))
        ]

        #expect(ClipboardStitcher.stitch(items, separator: .newline) == "alpha\nbeta\n/tmp/file.txt")
        #expect(ClipboardStitcher.stitch(items, separator: .blankLine) == "alpha\n\nbeta\n\n/tmp/file.txt")
        #expect(ClipboardStitcher.stitch(items, separator: .markdownBullets) == "- alpha\n- beta\n- /tmp/file.txt")
        #expect(ClipboardStitcher.stitch(items, separator: .comma) == "alpha, beta, /tmp/file.txt")
        #expect(ClipboardStitcher.stitch(items, separator: .codeBlock) == "```\nalpha\nbeta\n/tmp/file.txt\n```")
    }

    // MARK: - Source-App Filter & Ignore List Tests

    @Test("Source-app filter and per-app ignore list skip and purge ignored apps")
    func sourceAppFilterAndIgnoreList() {
        let pasteboard = MockPasteboardClient()
        let defaults = makeEphemeralDefaults()
        let currentApp = ValueBox(SourceAppInfo(name: "Terminal", bundleID: "com.apple.Terminal"))
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: defaults,
            captureInitialItem: false,
            startImmediately: false,
            frontmostAppProvider: { currentApp.value }
        )

        pasteboard.simulateCopy(.text("ls -la"))
        manager.checkClipboard()

        currentApp.value = SourceAppInfo(name: "Safari", bundleID: "com.apple.Safari")
        pasteboard.simulateCopy(.text("https://swift.org"))
        manager.checkClipboard()

        #expect(manager.sourceAppNames == ["Safari", "Terminal"])
        #expect(manager.filteredHistory(matching: "", appFilter: "Terminal").count == 1)
        #expect(manager.filteredHistory(matching: "", appFilter: "Safari").count == 1)

        // Ignore Safari -> existing Safari clips removed and future Safari copies skipped.
        manager.ignoreApp(bundleID: "com.apple.Safari", displayName: "Safari")
        #expect(manager.history.map(\.content) == [.text("ls -la")])

        pasteboard.simulateCopy(.text("https://private.example.com"))
        manager.checkClipboard()
        #expect(manager.history.map(\.content) == [.text("ls -la")])

        // Unignore Safari -> future Safari copies captured again.
        manager.unignoreApp(bundleID: "com.apple.Safari")
        pasteboard.simulateCopy(.text("https://swift.org/blog"))
        manager.checkClipboard()
        #expect(manager.history.count == 2)
    }

    // MARK: - On-Device AI Tests

    @Test("OnDeviceAITransformer rejects empty input cleanly")
    func onDeviceAIRejectsEmptyInput() async {
        do {
            _ = try await OnDeviceAITransformer.transform("   \n\t  ", preset: .summarize)
            Issue.record("Expected emptyInput error")
        } catch let error as OnDeviceAIError {
            if case .emptyInput = error {
                // Expected
            } else {
                Issue.record("Unexpected OnDeviceAIError: \(error)")
            }
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // MARK: - Keychain Vault & Agent Server Tests

    @Test("SecretVaultManager saves, lists masked previews, retrieves, deletes, and suggests names")
    func secretVaultCRUDAndDraftSuggestion() throws {
        let store = InMemorySecretVaultStore()
        let vault = SecretVaultManager(store: store)

        let saved = try vault.set(
            name: "OPENAI_API_KEY",
            value: "sk-proj-1234567890abcdef9a2f",
            note: "Dev key"
        )
        #expect(saved.name == "OPENAI_API_KEY")
        #expect(saved.maskedPreview.contains("••••9a2f"))
        #expect(!saved.maskedPreview.contains("1234567890"))
        #expect(vault.secrets.count == 1)

        let fetched = try vault.get(name: "OPENAI_API_KEY")
        #expect(fetched?.value == "sk-proj-1234567890abcdef9a2f")
        #expect(fetched?.note == "Dev key")

        try vault.delete(name: "OPENAI_API_KEY")
        #expect(vault.secrets.isEmpty)
        #expect(try vault.get(name: "OPENAI_API_KEY") == nil)

        let envDraft = SecretVaultManager.suggestDraft(from: "STRIPE_KEY=\"sk_test_abcdef1234567890\"")
        #expect(envDraft.name == "STRIPE_KEY")
        #expect(envDraft.value == "sk_test_abcdef1234567890")

        let ghDraft = SecretVaultManager.suggestDraft(from: "ghp_1234567890abcdefghij123456")
        #expect(ghDraft.name == "GITHUB_TOKEN")
    }

    @Test("AgentServerRouter enforces Bearer token auth and loopback Host guard")
    func agentServerSecurityGuards() {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )
        let vault = SecretVaultManager(store: InMemorySecretVaultStore())
        let router = AgentServerRouter(
            clipboardManager: manager,
            secretVault: vault,
            tokenProvider: { "test-secret-token" }
        )

        // Missing token -> 401
        let unauth = router.handle(HTTPRequest(method: "GET", rawTarget: "/v1/health"))
        #expect(unauth.statusCode == 401)

        // Wrong token -> 401
        let wrongToken = router.handle(HTTPRequest(
            method: "GET",
            rawTarget: "/v1/health",
            headers: ["Authorization": "Bearer wrong-token"]
        ))
        #expect(wrongToken.statusCode == 401)

        // Non-loopback Host header (DNS rebinding attempt) -> 403
        let badHost = router.handle(HTTPRequest(
            method: "GET",
            rawTarget: "/v1/health",
            headers: [
                "Host": "evil.example.com:41923",
                "Authorization": "Bearer test-secret-token"
            ]
        ))
        #expect(badHost.statusCode == 403)

        // Valid loopback Host + Bearer token -> 200
        let ok = router.handle(HTTPRequest(
            method: "GET",
            rawTarget: "/v1/health",
            headers: [
                "Host": "127.0.0.1:41923",
                "Authorization": "Bearer test-secret-token"
            ]
        ))
        #expect(ok.statusCode == 200)
    }

    @Test("AgentServerRouter REST endpoints search history, redact secrets by default, and manage Vault")
    func agentServerRESTEndpoints() throws {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false,
            frontmostAppProvider: { SourceAppInfo(name: "Terminal", bundleID: "com.apple.Terminal") }
        )
        let vault = SecretVaultManager(store: InMemorySecretVaultStore())
        let token = "valid-token-123"
        let router = AgentServerRouter(
            clipboardManager: manager,
            secretVault: vault,
            tokenProvider: { token }
        )
        let authHeaders = ["Host": "127.0.0.1:41923", "Authorization": "Bearer \(token)"]

        pasteboard.simulateCopy(.text("swift build -c release"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("sk-proj-1234567890abcdef9a2f"))
        manager.checkClipboard()

        // Search history -> secret is redacted by default
        let searchResp = router.handle(HTTPRequest(method: "GET", rawTarget: "/v1/history?q=sk-", headers: authHeaders))
        #expect(searchResp.statusCode == 200)
        let searchJSON = try JSONSerialization.jsonObject(with: searchResp.body) as? [String: Any]
        let items = searchJSON?["items"] as? [[String: Any]]
        #expect(items?.count == 1)
        #expect(items?.first?["redacted"] as? Bool == true)
        #expect((items?.first?["text"] as? String)?.contains("••••9a2f") == true)

        // Copy to clipboard via POST /v1/clipboard
        let copyBody = try JSONSerialization.data(withJSONObject: ["text": "hello from agent"])
        let copyResp = router.handle(HTTPRequest(method: "POST", rawTarget: "/v1/clipboard", headers: authHeaders, body: copyBody))
        #expect(copyResp.statusCode == 200)
        #expect(pasteboard.writtenContents.last == .text("hello from agent"))

        // Vault PUT -> GET list (masked) -> GET single (raw) -> DELETE
        let putBody = try JSONSerialization.data(withJSONObject: ["value": "ghp_1234567890abcdefghij9999", "note": "CI"])
        let putResp = router.handle(HTTPRequest(method: "PUT", rawTarget: "/v1/secrets/GH_TOKEN", headers: authHeaders, body: putBody))
        #expect(putResp.statusCode == 200)

        let listResp = router.handle(HTTPRequest(method: "GET", rawTarget: "/v1/secrets", headers: authHeaders))
        let listJSON = try JSONSerialization.jsonObject(with: listResp.body) as? [String: Any]
        let secretsList = listJSON?["secrets"] as? [[String: Any]]
        #expect(secretsList?.count == 1)
        #expect(secretsList?.first?["value"] == nil)

        let getResp = router.handle(HTTPRequest(method: "GET", rawTarget: "/v1/secrets/GH_TOKEN", headers: authHeaders))
        let getJSON = try JSONSerialization.jsonObject(with: getResp.body) as? [String: Any]
        #expect(getJSON?["value"] as? String == "ghp_1234567890abcdefghij9999")

        let delResp = router.handle(HTTPRequest(method: "DELETE", rawTarget: "/v1/secrets/GH_TOKEN", headers: authHeaders))
        #expect(delResp.statusCode == 200)
        #expect(vault.secrets.isEmpty)
    }

    @Test("AgentServerRouter MCP endpoint supports initialize, tools/list, and tools/call")
    func agentServerMCPEndpoint() throws {
        let pasteboard = MockPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )
        let vault = SecretVaultManager(store: InMemorySecretVaultStore())
        let token = "mcp-token-xyz"
        let router = AgentServerRouter(
            clipboardManager: manager,
            secretVault: vault,
            tokenProvider: { token }
        )
        let headers = ["Host": "localhost:41923", "Authorization": "Bearer \(token)"]

        func sendRPC(_ payload: [String: Any]) throws -> (HTTPResponse, [String: Any]?) {
            let body = try JSONSerialization.data(withJSONObject: payload)
            let resp = router.handle(HTTPRequest(method: "POST", rawTarget: "/mcp", headers: headers, body: body))
            let json = resp.body.isEmpty ? nil : (try JSONSerialization.jsonObject(with: resp.body) as? [String: Any])
            return (resp, json)
        }

        // initialize
        let (initResp, initJSON) = try sendRPC(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:]])
        #expect(initResp.statusCode == 200)
        let initResult = initJSON?["result"] as? [String: Any]
        let serverInfo = initResult?["serverInfo"] as? [String: Any]
        #expect(serverInfo?["name"] as? String == "clAIppy")

        // tools/list
        let (_, listJSON) = try sendRPC(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        let tools = (listJSON?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        #expect(tools?.count == 10)

        // tools/call: set_secret -> get_secret
        let (_, setJSON) = try sendRPC([
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": [
                "name": "set_secret",
                "arguments": ["name": "API_TOKEN", "value": "secret-val-42"]
            ]
        ])
        let setResult = setJSON?["result"] as? [String: Any]
        #expect(setResult?["isError"] as? Bool == false)

        let (_, getJSON) = try sendRPC([
            "jsonrpc": "2.0",
            "id": 4,
            "method": "tools/call",
            "params": [
                "name": "get_secret",
                "arguments": ["name": "API_TOKEN"]
            ]
        ])
        let getContent = ((getJSON?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String
        #expect(getContent?.contains("secret-val-42") == true)
    }

    @Test("HTTPRequest.parse decodes HTTP/1.1 request line, headers, query params, and body")
    func httpRequestParsing() {
        let raw = "POST /v1/clipboard?source=agent HTTP/1.1\r\nHost: 127.0.0.1:41923\r\nAuthorization: Bearer abc\r\nContent-Length: 16\r\n\r\n{\"text\":\"hello\"}"
        let parsed = HTTPRequest.parse(from: Data(raw.utf8))

        #expect(parsed?.method == "POST")
        #expect(parsed?.path == "/v1/clipboard")
        #expect(parsed?.queryItems["source"] == "agent")
        #expect(parsed?.headers["authorization"] == "Bearer abc")
        #expect(String(data: parsed?.body ?? Data(), encoding: .utf8) == "{\"text\":\"hello\"}")
    }

    // MARK: - Retention & Disk Persistence Tests

    @Test("Default retention is 7 days for images and 30 days for text/files, and can be changed in settings")
    func retentionDefaultsAndExpiration() {
        let pasteboard = MockPasteboardClient()
        let defaults = makeEphemeralDefaults()
        let store = InMemoryHistoryStore()
        let day: TimeInterval = 24 * 60 * 60
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let now = ValueBox(baseDate)

        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: store,
            userDefaults: defaults,
            captureInitialItem: false,
            startImmediately: false,
            dateProvider: { now.value }
        )

        #expect(manager.persistHistory == true)
        #expect(manager.imageRetention == .sevenDays)
        #expect(manager.itemRetention == .thirtyDays)

        // Day 0: copy a text item and an image
        pasteboard.simulateCopy(.text("remember this note"))
        manager.checkClipboard()
        let oldImg = ImagePayload(pngData: Data([0x89, 0x50, 0x4E, 0x47, 0x01]), pixelWidth: 100, pixelHeight: 100)
        pasteboard.simulateCopy(.image(oldImg))
        manager.checkClipboard()

        // Day 5: copy a newer image
        now.value = baseDate.addingTimeInterval(5 * day)
        let recentImg = ImagePayload(pngData: Data([0x89, 0x50, 0x4E, 0x47, 0x02]), pixelWidth: 200, pixelHeight: 200)
        pasteboard.simulateCopy(.image(recentImg))
        manager.checkClipboard()
        #expect(manager.history.count == 3)

        // Day 8: oldImg (8 days old) expires under 7-day image rule; recentImg (3 days old) and text (8 days old) remain
        now.value = baseDate.addingTimeInterval(8 * day)
        manager.checkClipboard()
        #expect(manager.history.map(\.content) == [.image(recentImg), .text("remember this note")])

        // Day 31: text (31 days old) expires under 30-day default rule; recentImg (26 days old) also expired
        now.value = baseDate.addingTimeInterval(31 * day)
        manager.checkClipboard()
        #expect(manager.history.isEmpty)

        // User updates retention settings -> persisted in UserDefaults and applied immediately
        now.value = baseDate.addingTimeInterval(40 * day)
        pasteboard.simulateCopy(.text("short lived"))
        manager.checkClipboard()
        now.value = baseDate.addingTimeInterval(42 * day) // 2 days later
        manager.setItemRetention(.oneDay)
        #expect(manager.history.isEmpty)

        manager.setImageRetention(.forever)
        let reloaded = ClipboardManager(
            pasteboard: MockPasteboardClient(),
            historyStore: store,
            userDefaults: defaults,
            captureInitialItem: false,
            startImmediately: false,
            dateProvider: { now.value }
        )
        #expect(reloaded.itemRetention == .oneDay)
        #expect(reloaded.imageRetention == .forever)
    }

    @Test("FileHistoryStore persists text/files/images, skips secrets, and garbage-collects deleted images")
    func fileHistoryStoreRoundTripAndSecurity() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("claippy-history-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = FileHistoryStore(directoryURL: tempDir)
        let pasteboard = MockPasteboardClient()
        let defaults = makeEphemeralDefaults()

        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: store,
            userDefaults: defaults,
            captureInitialItem: false,
            startImmediately: false
        )

        pasteboard.simulateCopy(.text("https://example.com?utm_source=test"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text("sk-proj-1234567890abcdef9a2f")) // secret -> must NOT be saved to disk
        manager.checkClipboard()
        let img = ImagePayload(pngData: Data([0x01, 0x02, 0x03, 0x04]), pixelWidth: 64, pixelHeight: 64)
        pasteboard.simulateCopy(.image(img))
        manager.checkClipboard()

        #expect(manager.history.count == 3)
        #expect(store.diskUsageBytes() > 0)

        // Reload in a fresh ClipboardManager -> secret is absent, text (with pipes) & image are restored
        let reloaded = ClipboardManager(
            pasteboard: MockPasteboardClient(),
            historyStore: store,
            userDefaults: defaults,
            captureInitialItem: false,
            startImmediately: false
        )
        #expect(reloaded.history.count == 2)
        #expect(reloaded.history.contains { $0.isSecret } == false)
        #expect(reloaded.history.first?.content == .image(img))
        #expect(reloaded.history.last?.pipeAnalysis?.badgeLabel == "URL")

        // Removing the image cleans up its PNG file on disk
        let imagesDir = tempDir.appendingPathComponent("images", isDirectory: true)
        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: imagesDir.path)
        #expect(filesBefore.count == 1)

        reloaded.remove(reloaded.history[0])
        let filesAfter = try FileManager.default.contentsOfDirectory(atPath: imagesDir.path)
        #expect(filesAfter.isEmpty)
    }

    // MARK: - Auto-Vaulting, Touch ID Auth, & Secret CLI Tests

    @Test("Copied LLM and API keys auto-vault for MCP/local programs without duplicates or overwrites")
    func autoVaultsDetectedLLMKeys() throws {
        let pasteboard = MockPasteboardClient()
        let defaults = makeEphemeralDefaults()
        let vault = SecretVaultManager(store: InMemorySecretVaultStore())
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: defaults,
            captureInitialItem: false,
            startImmediately: false,
            frontmostAppProvider: { SourceAppInfo(name: "Safari", bundleID: "com.apple.Safari") }
        )
        manager.onSecretDetected = { text, _, sourceApp in
            vault.autoSaveDetectedSecret(from: text, sourceAppName: sourceApp)
        }

        #expect(manager.autoVaultSecrets == true)

        // Copy OpenAI key -> auto-vaults as OPENAI_API_KEY
        let key1 = "sk-proj-1234567890abcdef9a2f"
        pasteboard.simulateCopy(.text(key1))
        manager.checkClipboard()
        #expect(manager.history.first?.secretInfo?.vaultedName == "OPENAI_API_KEY")
        #expect(try vault.get(name: "OPENAI_API_KEY")?.value == key1)

        // Copy same key again -> reuses OPENAI_API_KEY (no duplicate)
        pasteboard.simulateCopy(.text("unrelated text"))
        manager.checkClipboard()
        pasteboard.simulateCopy(.text(key1))
        manager.checkClipboard()
        #expect(vault.secrets.count == 1)

        // Copy a DIFFERENT OpenAI key -> saves as OPENAI_API_KEY_2 without overwriting key1
        let key2 = "sk-proj-9999999999abcdef1111"
        pasteboard.simulateCopy(.text(key2))
        manager.checkClipboard()
        #expect(manager.history.first?.secretInfo?.vaultedName == "OPENAI_API_KEY_2")
        #expect(try vault.get(name: "OPENAI_API_KEY")?.value == key1)
        #expect(try vault.get(name: "OPENAI_API_KEY_2")?.value == key2)

        // Copy a Groq LLM key -> saves as GROQ_API_KEY
        let groqKey = "gsk_1234567890abcdefghij5678"
        pasteboard.simulateCopy(.text(groqKey))
        manager.checkClipboard()
        #expect(manager.history.first?.secretInfo?.vaultedName == "GROQ_API_KEY")
        #expect(try vault.get(name: "GROQ_API_KEY")?.value == groqKey)
    }

    @Test("BiometricAuthManager gates secret reveal via LocalAuthentication authenticator")
    func biometricAuthManagerFlow() async {
        let mockAuth = MockBiometricAuthenticator(shouldSucceed: true)
        let manager = BiometricAuthManager(authenticator: mockAuth)

        let granted = await manager.authenticate(reason: "display secret 'OPENAI_API_KEY'")
        #expect(granted == true)
        #expect(manager.isAuthenticating == false)
        #expect(mockAuth.lastReason == "display secret 'OPENAI_API_KEY'")

        mockAuth.shouldSucceed = false
        let denied = await manager.authenticate(reason: "display secret 'OPENAI_API_KEY'")
        #expect(denied == false)
        #expect(manager.isAuthenticating == false)
    }

    @Test("SecretCLI supports set, list, get, and delete for local programs")
    func secretCLICommands() throws {
        let store = InMemorySecretVaultStore()

        #expect(SecretCLI.run(arguments: ["set", "ANTHROPIC_API_KEY", "sk-ant-1234567890abcdef"], store: store) == 0)
        #expect(try store.loadEntry(named: "ANTHROPIC_API_KEY")?.value == "sk-ant-1234567890abcdef")

        #expect(SecretCLI.run(arguments: ["list"], store: store) == 0)
        #expect(SecretCLI.run(arguments: ["get", "ANTHROPIC_API_KEY"], store: store) == 0)
        #expect(SecretCLI.run(arguments: ["get", "MISSING_KEY"], store: store) == 1)

        #expect(SecretCLI.run(arguments: ["delete", "ANTHROPIC_API_KEY"], store: store) == 0)
        #expect(try store.loadEntry(named: "ANTHROPIC_API_KEY") == nil)
    }
}
