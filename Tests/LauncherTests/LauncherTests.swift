import clAIppyCore
import Foundation
import LauncherCore
import Testing
import UtilitiesKit

private final class StubProvider: CommandProvider, Sendable {
    let id: String
    let displayName: String
    let icon: CommandIcon = .sfSymbol("star")
    let priority: Int
    let items: [CommandItem]

    init(id: String, displayName: String, priority: Int, items: [CommandItem]) {
        self.id = id
        self.displayName = displayName
        self.priority = priority
        self.items = items
    }

    func results(for query: String) async -> [CommandItem] {
        items
    }
}

private final class StubPasteboardClient: PasteboardClient {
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
    let suite = "LauncherTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@Suite("LauncherCore & UtilitiesKit")
@MainActor
struct LauncherTests {
    // MARK: - FuzzyMatcher

    @Test("FuzzyMatcher ranks exact > prefix > word boundary > scattered")
    func fuzzyMatcherRanking() {
        let exact = FuzzyMatcher.match(query: "safari", against: "Safari")
        let prefix = FuzzyMatcher.match(query: "saf", against: "Safari")
        let boundary = FuzzyMatcher.match(query: "lh", against: "Left Half")
        let scattered = FuzzyMatcher.match(query: "lh", against: "Alphabet")

        #expect(exact != nil)
        #expect(prefix != nil)
        #expect(boundary != nil)
        #expect(scattered != nil)
        #expect(exact!.score > prefix!.score)
        #expect(prefix!.score > boundary!.score)
        #expect(boundary!.score > scattered!.score)
        #expect(prefix!.matchedOffsets == [0, 1, 2])
        #expect(boundary!.matchedOffsets == [0, 5])
    }

    @Test("FuzzyMatcher supports diacritic folding and multi-token queries")
    func fuzzyMatcherDiacriticsAndMultiToken() {
        let cafe = FuzzyMatcher.match(query: "cafe", against: "Café")
        #expect(cafe != nil)
        #expect(cafe!.score == 1000)

        let multi = FuzzyMatcher.bestScore(
            query: "left window",
            title: "Left Half",
            subtitle: "Tile active window to left 50%",
            keywords: ["window", "tile"]
        )
        #expect(multi != nil)
        #expect(multi!.titleOffsets == [0, 1, 2, 3])
    }

    // MARK: - FrecencyStore

    @Test("FrecencyStore boosts frequent recent items and decays old ones")
    func frecencyStoreDecayAndPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("frecency-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("frecency.json")

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        var currentNow = baseDate
        let store = FrecencyStore(fileURL: fileURL, dateProvider: { currentNow })

        store.recordUse(commandID: "cmd.old")
        store.recordUse(commandID: "cmd.old")

        // Advance 14 days (2 half-lives)
        currentNow = baseDate.addingTimeInterval(14 * 24 * 60 * 60)
        store.recordUse(commandID: "cmd.fresh")
        store.recordUse(commandID: "cmd.fresh")

        let freshBoost = store.boost(for: "cmd.fresh", at: currentNow)
        let oldBoost = store.boost(for: "cmd.old", at: currentNow)
        #expect(freshBoost > oldBoost * 3.5)

        // Verify persistence reload
        let reloaded = FrecencyStore(fileURL: fileURL, dateProvider: { currentNow })
        #expect(reloaded.entry(for: "cmd.fresh")?.useCount == 2)
        #expect(reloaded.entry(for: "cmd.old")?.useCount == 2)
    }

    // MARK: - NavigationController

    @Test("NavigationController pushes, deduplicates, pops, and resets cleanly")
    func navigationStackBehavior() {
        let nav = NavigationController(initialRoute: .root)
        #expect(nav.current == .root)
        #expect(!nav.canPop)

        nav.push(.clipboardHistory)
        nav.push(.clipboardHistory) // deduplicated
        #expect(nav.stack.count == 2)
        #expect(nav.canPop)

        nav.push(.settings)
        #expect(nav.current == .settings)

        #expect(nav.pop() == true)
        #expect(nav.current == .clipboardHistory)

        nav.reset(to: .root)
        #expect(nav.stack == [.root])
        #expect(nav.pop() == false)
    }

    // MARK: - CommandRegistry

    @Test("CommandRegistry aggregates enabled providers and respects frecency & toggles")
    func commandRegistryAggregationAndToggles() async {
        let store = FrecencyStore(fileURL: nil)
        let defaults = makeEphemeralDefaults()
        let registry = CommandRegistry(frecencyStore: store, userDefaults: defaults)

        let itemA = CommandItem(
            id: "a",
            providerID: "p1",
            sectionTitle: "Apps",
            title: "Alpha",
            icon: .sfSymbol("a.circle"),
            score: 500,
            primaryAction: CommandAction(id: "a.go", title: "Go", icon: "play") { .dismiss }
        )
        let itemB = CommandItem(
            id: "b",
            providerID: "p1",
            sectionTitle: "Apps",
            title: "Beta",
            icon: .sfSymbol("b.circle"),
            score: 500,
            primaryAction: CommandAction(id: "b.go", title: "Go", icon: "play") { .dismiss }
        )

        registry.register(StubProvider(id: "p1", displayName: "P1", priority: 50, items: [itemA, itemB]))
        registry.register(CalculatorProvider())

        // Record use of Beta so frecency promotes it over Alpha
        registry.recordExecution(of: itemB)
        registry.recordExecution(of: itemB)

        let sections = await registry.searchNow(query: "2 + 2")
        #expect(sections.first?.title == "Calculator")
        #expect(sections.first?.items.first?.title == "4")

        let appSection = sections.first { $0.title == "Apps" }
        #expect(appSection?.items.first?.id == "b")

        // Disabling provider hides its results
        registry.setProvider("p1", enabled: false)
        let afterDisable = await registry.searchNow(query: "2 + 2")
        #expect(afterDisable.contains { $0.title == "Apps" } == false)
    }

    // MARK: - CalculatorProvider

    @Test("Calculator evaluates math, percentages, units, and bases safely")
    func calculatorEvaluations() {
        #expect(CalculatorProvider.evaluate("2 + 3 * 4")?.formattedResult == "14")
        #expect(CalculatorProvider.evaluate("(2 + 3) * 4")?.formattedResult == "20")
        #expect(CalculatorProvider.evaluate("2 ^ 10")?.formattedResult == "1024")
        #expect(CalculatorProvider.evaluate("sqrt(144)")?.formattedResult == "12")
        #expect(CalculatorProvider.evaluate("15% of 240")?.formattedResult == "36")
        #expect(CalculatorProvider.evaluate("200 - 20%")?.formattedResult == "160")
        #expect(CalculatorProvider.evaluate("32 f to c")?.formattedResult == "0 °C")
        #expect(CalculatorProvider.evaluate("100 c in f")?.formattedResult == "212 °F")
        #expect(CalculatorProvider.evaluate("1000 m to km")?.formattedResult == "1 km")
        #expect(CalculatorProvider.evaluate("255 to hex")?.formattedResult == "0xFF")
        #expect(CalculatorProvider.evaluate("0xff")?.formattedResult == "255")

        // Safety checks: invalid math or plain words must return nil cleanly
        #expect(CalculatorProvider.evaluate("10 / 0") == nil)
        #expect(CalculatorProvider.evaluate("safari") == nil)
        #expect(CalculatorProvider.evaluate("12345") == nil)
        #expect(CalculatorProvider.evaluate("((2 + )") == nil)
    }

    // MARK: - WindowLayoutPreset

    @Test("WindowLayoutPreset computes accurate Accessibility frames")
    func windowLayoutGeometry() {
        // 1920x1080 display with 30px menu bar (visibleFrame maxY = 1050, minY = 0)
        let visible = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        let primaryHeight: CGFloat = 1080

        let left = WindowLayoutPreset.leftHalf.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight)
        #expect(left == CGRect(x: 0, y: 30, width: 960, height: 1050))

        let right = WindowLayoutPreset.rightHalf.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight)
        #expect(right == CGRect(x: 960, y: 30, width: 960, height: 1050))

        let maxFrame = WindowLayoutPreset.maximize.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight)
        #expect(maxFrame == CGRect(x: 0, y: 30, width: 1920, height: 1050))

        // Quarters
        let topLeft = WindowLayoutPreset.topLeftQuarter.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight)
        #expect(topLeft == CGRect(x: 0, y: 30, width: 960, height: 525))

        let bottomRight = WindowLayoutPreset.bottomRightQuarter.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight)
        #expect(bottomRight == CGRect(x: 960, y: 555, width: 960, height: 525))

        // Thirds + Gap
        let leftThirdGap = WindowLayoutPreset.leftThird.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight, gap: 10)
        #expect(leftThirdGap.origin.x == 10)
        #expect(leftThirdGap.origin.y == 40)
        #expect(leftThirdGap.height == 1030)

        let centerThird = WindowLayoutPreset.centerThird.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight)
        #expect(centerThird == CGRect(x: 640, y: 30, width: 640, height: 1050))

        // Make Larger & Make Smaller
        let start = CGRect(x: 300, y: 200, width: 800, height: 600)
        let larger = WindowLayoutPreset.makeLarger.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight, currentAXFrame: start)
        let smaller = WindowLayoutPreset.makeSmaller.targetAXFrame(visibleFrame: visible, primaryScreenHeight: primaryHeight, currentAXFrame: start)
        #expect(larger.width > start.width && larger.height > start.height)
        #expect(smaller.width < start.width && smaller.height < start.height)

        // All Carbon HotKey IDs are unique
        let hotKeyIDs = WindowLayoutPreset.allCases.compactMap { $0.hotKeySpec?.id }
        #expect(Set(hotKeyIDs).count == hotKeyIDs.count)
        #expect(hotKeyIDs.count == WindowLayoutPreset.allCases.count)

        // WindowManagerService persists gap and global shortcut toggles
        let defaults = makeEphemeralDefaults()
        let service = WindowManagerService(userDefaults: defaults)
        #expect(service.globalShortcutsEnabled == true)
        service.setGlobalShortcutsEnabled(false)
        service.setWindowGap(10)
        let reloaded = WindowManagerService(userDefaults: defaults)
        #expect(reloaded.globalShortcutsEnabled == false)
        #expect(reloaded.windowGap == 10)
    }

    // MARK: - ScriptCommandProvider

    @Test("ScriptCommandProvider parses metadata and executes executable scripts")
    func scriptCommandDiscoveryAndExecution() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("scripts-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let execScript = tempDir.appendingPathComponent("greet.sh")
        let scriptBody = """
        #!/usr/bin/env bash
        # @raycast.title Greet Tester
        # @claippy.description Prints a greeting
        # @claippy.mode compact
        # @claippy.icon hand.wave
        # @claippy.keywords hello, test
        echo "hello-from-script"
        """
        try scriptBody.write(to: execScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execScript.path)

        // Non-executable file should be skipped
        let ignoredFile = tempDir.appendingPathComponent("notes.txt")
        try "not executable".write(to: ignoredFile, atomically: true, encoding: .utf8)

        let discovered = ScriptCommandProvider.discoverScripts(in: tempDir)
        #expect(discovered.count == 1)
        #expect(discovered[0].title == "Greet Tester")
        #expect(discovered[0].subtitle == "Prints a greeting")
        #expect(discovered[0].mode == .compact)
        #expect(discovered[0].iconName == "hand.wave")
        #expect(discovered[0].keywords == ["hello", "test"])

        let runResult = await ScriptCommandProvider.runScript(at: execScript)
        #expect(runResult.exitCode == 0)
        #expect(runResult.stdout == "hello-from-script")
    }

    // MARK: - ClipboardCommandProvider

    @Test("ClipboardCommandProvider exposes commands and masks inline secret matches")
    func clipboardCommandProviderMasksSecrets() async throws {
        let pasteboard = StubPasteboardClient()
        let manager = ClipboardManager(
            pasteboard: pasteboard,
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeEphemeralDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )

        let fakeOpenAIKey = "sk-proj-abcdefghijklmnopqrstuvwxyz1234567890"
        pasteboard.currentContent = .text(fakeOpenAIKey)
        pasteboard.changeCount += 1
        manager.checkClipboard()

        let provider = ClipboardCommandProvider(clipboardManager: manager)

        let emptyResults = await provider.results(for: "")
        #expect(emptyResults.contains { $0.id == "cmd.clipboard.history" })
        #expect(emptyResults.contains { $0.id == "cmd.vault.open" })

        let secretResults = await provider.results(for: "api key")
        let clipItem = try #require(secretResults.first { $0.sectionTitle == "Clipboard" })
        #expect(!clipItem.title.contains("abcdefghijklmnopqrstuvwxyz"))
        #expect(clipItem.secondaryActions.contains { $0.title == "Paste Redacted" })
    }
}
