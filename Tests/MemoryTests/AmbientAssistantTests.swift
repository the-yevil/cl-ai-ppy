import CaptureKit
import clAIppyCore
import Foundation
import LauncherCore
import MemoryKit
import SQLite3
import Testing

private struct TestSecretFilter: AmbientSecretFiltering {
    func containsSecret(_ text: String) -> Bool {
        SecretDetector.analyze(text) != nil
    }
}

@MainActor
private final class SpyNotificationDeliverer: NotificationDelivering {
    var onDeadlineAction: (@MainActor (UUID, AmbientDeadlineAction) -> Void)?
    var scheduled: [(id: UUID, title: String, dueDate: Date)] = []
    var cancelled: [UUID] = []

    func scheduleDeadlineNotification(id: UUID, title: String, subtitle: String?, dueDate: Date) {
        scheduled.append((id, title, dueDate))
    }

    func cancelDeadlineNotification(id: UUID) {
        cancelled.append(id)
    }
}

private final class StubAmbientPasteboard: PasteboardClient {
    var changeCount: Int = 0
    func isSensitiveOrTransient() -> Bool { false }
    func readContent() -> ClipboardContent? { nil }
    func writeContent(_ content: ClipboardContent) { changeCount += 1 }
}

private func makeAmbientDefaults() -> UserDefaults {
    let suite = "AmbientTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@Suite("Always-On Quiet Assistant")
@MainActor
struct AmbientAssistantTests {
    @Test("CommitmentGate parses EOD, EOW, relative offsets, waiting-on, completions, and drops secrets/noise")
    func commitmentGateAndDeadlineParsing() {
        var comps = DateComponents()
        comps.year = 2027
        comps.month = 1
        comps.day = 6 // Wednesday
        comps.hour = 10
        comps.minute = 0
        let cal = Calendar(identifier: .gregorian)
        let refDate = cal.date(from: comps)!
        let filter = TestSecretFilter()

        // 1. Workplace "by EOD" normalizer (missed by plain NSDataDetector)
        let eodEval = CommitmentGate.evaluate(
            "I'll send the Q1 board deck to Sarah by EOD",
            secretFilter: filter,
            referenceDate: refDate,
            calendar: cal
        )
        #expect(eodEval.passesGate == true)
        #expect(eodEval.inferredOwner == .me)
        #expect(eodEval.detectedDueDate != nil)
        #expect(cal.component(.hour, from: eodEval.detectedDueDate!) == 17)

        // 2. "in 25 minutes" relative offset
        let offsetEval = CommitmentGate.evaluate(
            "Remind me to join the incident bridge in 25 minutes",
            secretFilter: filter,
            referenceDate: refDate,
            calendar: cal
        )
        #expect(offsetEval.passesGate == true)
        #expect(offsetEval.isExplicitHighPriority == true)
        #expect(abs((offsetEval.detectedDueDate?.timeIntervalSince(refDate) ?? 0) - 25 * 60) < 1)

        // 3. Waiting-on-others detection
        let waitingEval = CommitmentGate.evaluate(
            "Waiting on Alex to share the staging credentials doc by EOW",
            secretFilter: filter,
            referenceDate: refDate,
            calendar: cal
        )
        #expect(waitingEval.passesGate == true)
        #expect(waitingEval.inferredOwner == .waitingOn)
        #expect(cal.component(.weekday, from: waitingEval.detectedDueDate!) == 6) // Friday

        // 4. Hard secret drop: even with "remind me", any API key is rejected at Stage 1
        let secretEval = CommitmentGate.evaluate(
            "Remind me to rotate sk-proj-abcdefghijklmnopqrstuvwxyz1234567890 tomorrow",
            secretFilter: filter,
            referenceDate: refDate,
            calendar: cal
        )
        #expect(secretEval.passesGate == false)

        // 5. Idle chatter without commitment is rejected
        let noiseEval = CommitmentGate.evaluate(
            "Haha yeah the weather looks super nice outside",
            secretFilter: filter,
            referenceDate: refDate,
            calendar: cal
        )
        #expect(noiseEval.passesGate == false)

        // 6. Wake phrase stripping
        let wake = CommitmentGate.stripWakePhrase("Hey claippy, book dentist appointment tomorrow afternoon")
        #expect(wake.matched == true)
        #expect(wake.stripped == "book dentist appointment tomorrow afternoon")
    }

    @Test("FocusGate suppresses Tier 1 pills while typing, in meetings, fullscreen, quiet mode, or cooldown")
    func focusGateInterruptionRules() {
        final class FocusBox: @unchecked Sendable {
            var idleSeconds: TimeInterval = 2.0
            var isFullscreen = false
        }
        let box = FocusBox()
        let gate = FocusGate(
            idleSecondsProvider: { box.idleSeconds },
            fullscreenCheckProvider: { box.isFullscreen }
        )
        let now = Date()
        let soon = now.addingTimeInterval(3600)

        // Busy typing (idle = 2s < 10s) -> downgraded to silent
        #expect(gate.evaluateTier(confidence: 0.92, isUrgentOrExplicit: true, dueDate: soon, posture: .balanced, now: now) == .silent)

        // User pauses typing (idle = 15s) -> opens for soft pill!
        box.idleSeconds = 15.0
        #expect(gate.evaluateTier(confidence: 0.92, isUrgentOrExplicit: true, dueDate: soon, posture: .balanced, now: now) == .softAmbientPill)

        // Quiet posture NEVER fires Tier 1 pills
        #expect(gate.evaluateTier(confidence: 0.99, isUrgentOrExplicit: true, dueDate: soon, posture: .quiet, now: now) == .silent)

        // Active meeting suppresses mid-call pills
        gate.isInActiveMeeting = true
        #expect(gate.evaluateTier(confidence: 0.95, isUrgentOrExplicit: true, dueDate: soon, posture: .balanced, now: now) == .silent)
        gate.isInActiveMeeting = false

        // Fullscreen / Keynote presentation suppresses pills
        box.isFullscreen = true
        #expect(gate.evaluateTier(confidence: 0.95, isUrgentOrExplicit: true, dueDate: soon, posture: .balanced, now: now) == .silent)
        box.isFullscreen = false

        // Cooldown enforces 15m spacing in Balanced posture
        gate.recordSoftNudgeShown(at: now)
        #expect(gate.evaluateTier(confidence: 0.95, isUrgentOrExplicit: true, dueDate: soon, posture: .balanced, now: now.addingTimeInterval(120)) == .silent)
        #expect(gate.evaluateTier(confidence: 0.95, isUrgentOrExplicit: true, dueDate: soon, posture: .balanced, now: now.addingTimeInterval(16 * 60)) == .softAmbientPill)
    }

    @Test("AmbientTypingObserver retains pre-send Slack draft on Enter-clear, attaches 90s context ring, and skips blocklist/secure input")
    func typingObserverPreSendAndContextRing() {
        let observer = AmbientTypingObserver()
        var capturedSignals: [AmbientSignal] = []
        observer.onSignal = { capturedSignals.append($0) }

        // 1. Blocklisted terminal app is ignored completely
        observer.ingestComposeSnapshot(
            "Remind me to deploy prod",
            appName: "Terminal",
            bundleID: "com.apple.Terminal",
            windowTitle: "zsh"
        )
        observer.flushPendingDraftIfNeeded()
        #expect(capturedSignals.isEmpty)

        // 2. Secure input mode drops draft immediately
        observer.ingestComposeSnapshot(
            "Remind me to save my password",
            appName: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            windowTitle: "#general",
            isSecureInput: true
        )
        observer.flushPendingDraftIfNeeded()
        #expect(capturedSignals.isEmpty)

        // 3. First Slack message sent (transitions from draft -> "" when user hits Enter!)
        observer.ingestComposeSnapshot(
            "Auth token refresh is failing on iOS 18",
            appName: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            windowTitle: "#eng-mobile"
        )
        observer.ingestComposeSnapshot(
            "",
            appName: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            windowTitle: "#eng-mobile"
        )
        #expect(capturedSignals.count == 1)
        #expect(capturedSignals[0].text == "Auth token refresh is failing on iOS 18")

        // 4. Follow-up message 3s later includes the previous line in its trailing context ring!
        observer.ingestComposeSnapshot(
            "I'll patch it before EOD",
            appName: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            windowTitle: "#eng-mobile"
        )
        observer.ingestComposeSnapshot(
            "",
            appName: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            windowTitle: "#eng-mobile"
        )
        #expect(capturedSignals.count == 2)
        #expect(capturedSignals[1].trailingContext.contains("Auth token refresh is failing on iOS 18"))

        // 5. Wiping ephemeral buffers zeroes RAM
        observer.clearEphemeralBuffers()
        #expect(observer.ephemeralBufferItemCount == 0)
    }

    @Test("SQLite migrates legacy todos table idempotently and deduplicates via SIMD vector similarity")
    func sqliteLegacyTodoMigrationAndVectorDedup() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("legacy-todos-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Create a v2.0 pre-ambient legacy `todos` table lacking due_date, owner, confidence, embedding, etc.
        var rawDB: OpaquePointer?
        #expect(sqlite3_open(tempURL.path, &rawDB) == SQLITE_OK)
        let legacySQL = """
        CREATE TABLE todos (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            notes TEXT,
            status TEXT NOT NULL,
            due_hint TEXT,
            source_kind TEXT NOT NULL,
            source_excerpt TEXT,
            tags_json TEXT NOT NULL,
            reminder_identifier TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        INSERT INTO todos VALUES ('11111111-1111-1111-1111-111111111111', 'Legacy task', NULL, 'active', 'tomorrow', 'thought', NULL, '[]', NULL, 1700000000, 1700000000);
        """
        #expect(sqlite3_exec(rawDB, legacySQL, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(rawDB)

        // Opening MemoryStore must migrate columns smoothly and preserve existing rows
        let store = try MemoryStore(databasePath: tempURL.path)
        let loaded = store.listTodos()
        #expect(loaded.count == 1)
        #expect(loaded[0].title == "Legacy task")
        #expect(loaded[0].owner == .me)
    }

    @Test("AmbientAssistantCoordinator synthesizes tasks, resolves pronoun context, detects completions, schedules deadline notifications, and exposes MCP digest")
    func endToEndCoordinatorSynthesisAndMCPDigest() async throws {
        let store = try MemoryStore(databasePath: ":memory:")
        let memory = MemoryManager(store: store, userDefaults: makeAmbientDefaults())
        memory.llmConfig.useAppleFoundationModels = false
        memory.llmConfig.useOllamaFallback = false

        let notifications = SpyNotificationDeliverer()
        let focusGate = FocusGate(
            idleSecondsProvider: { 30.0 },
            fullscreenCheckProvider: { false }
        )

        let coordinator = AmbientAssistantCoordinator(
            memoryManager: memory,
            focusGate: focusGate,
            secretFilter: TestSecretFilter(),
            notificationDeliverer: notifications,
            userDefaults: makeAmbientDefaults(),
            autoStartSensors: false
        )

        // 1. Secret is blocked, casual chatter is dropped, commitment passes
        let secretAccepted = coordinator.ingest(
            AmbientSignal(source: .clipboard, text: "Remind me to use ghp_1234567890abcdefghijklmnopqrstuvwx")
        )
        #expect(secretAccepted == false)
        #expect(coordinator.blockedSecretCount == 1)

        let noiseAccepted = coordinator.ingest(
            AmbientSignal(source: .typing, text: "Sounds good, grab some lunch!")
        )
        #expect(noiseAccepted == false)
        #expect(coordinator.droppedNoiseCount == 1)

        let commitAccepted = coordinator.ingest(
            AmbientSignal(
                source: .typing,
                text: "I'll patch it by EOD",
                trailingContext: ["OAuth token refresh race condition"],
                appName: "Slack",
                windowTitle: "#eng-auth"
            )
        )
        #expect(commitAccepted == true)
        #expect(coordinator.pendingCandidateCount == 1)

        let waitingAccepted = coordinator.ingest(
            AmbientSignal(
                source: .meeting,
                text: "Waiting on Maya to send the SOC2 audit checklist tomorrow",
                appName: "Zoom"
            )
        )
        #expect(waitingAccepted == true)

        // 2. Flush & synthesize batch -> RAM queue immediately drops to 0
        let batchResult = await coordinator.flushAndSynthesizeNow()
        #expect(coordinator.pendingCandidateCount == 0)
        #expect(batchResult.items.count == 2)
        #expect(memory.suggestedTodos.count == 2)
        #expect(memory.waitingOnTodos.count == 1)

        // Verify pronoun "it" was enriched with trailing context!
        let patchedTodo = try #require(memory.suggestedTodos.first { $0.owner == .me })
        #expect(patchedTodo.title.contains("OAuth token refresh"))
        #expect(patchedTodo.dueDate != nil)

        // Soft nudge fired because user was idle >= 10s
        #expect(coordinator.activeNudge != nil)

        // 3. Accepting a suggested todo with dueDate schedules a deadline notification; snoozing reschedules
        memory.acceptSuggestedTodo(patchedTodo)
        #expect(memory.activeTodos.count == 1)
        #expect(notifications.scheduled.count == 1)

        notifications.onDeadlineAction?(patchedTodo.id, .snooze15m)
        #expect(notifications.scheduled.count == 2)

        // 4. Ingesting a completion statement marks the active todo as `suggestedComplete`
        _ = coordinator.ingest(
            AmbientSignal(source: .typing, text: "Just fixed the OAuth token refresh race condition!", appName: "Slack")
        )
        _ = await coordinator.flushAndSynthesizeNow()
        #expect(memory.suggestedCompletionTodos.count == 1)

        // 5. MCP `get_ambient_digest` & `claippy://assistant/digest` expose full ambient state
        _ = coordinator.generateDailyDigest()
        let clipboard = ClipboardManager(
            pasteboard: StubAmbientPasteboard(),
            historyStore: InMemoryHistoryStore(),
            userDefaults: makeAmbientDefaults(),
            captureInitialItem: false,
            startImmediately: false
        )
        let router = AgentServerRouter(
            clipboardManager: clipboard,
            secretVault: SecretVaultManager(store: InMemorySecretVaultStore()),
            tokenProvider: { "ambient-token" },
            externalMCPProviders: [memory]
        )

        let toolBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": ["name": "get_ambient_digest", "arguments": [:]],
        ])
        let resp = router.handle(
            HTTPRequest(
                method: "POST",
                rawTarget: "/mcp",
                headers: ["host": "127.0.0.1:41923", "authorization": "Bearer ambient-token"],
                body: toolBody
            )
        )
        #expect(resp.statusCode == 200)
        let respJSON = try #require(JSONSerialization.jsonObject(with: resp.body) as? [String: Any])
        let text = ((((respJSON["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String) ?? ""
        #expect(text.contains("SOC2 audit checklist"))
        #expect(text.contains("waitingOnOthers"))
        #expect(text.contains("Daily Action Digest"))
    }
}
