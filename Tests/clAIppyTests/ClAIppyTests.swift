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
}
