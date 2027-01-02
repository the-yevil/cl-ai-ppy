import CaptureKit
import Foundation
import LauncherCore

/// Orchestrates cl(AI)ppy's 100% local, privacy-first Always-On Quiet Assistant:
/// Sensors (Workspace, Typing AX, Voice/Meetings) -> Stage 1 Commitment & Secret Gate ->
/// Stage 2 Batched Local LLM Synthesis -> Vector Dedup -> Focus-Aware Interruption Engine.
@MainActor
public final class AmbientAssistantCoordinator: ObservableObject {
    private static let configStorageKey = "com.claippy.ambient.config.v1"
    private static let maxPendingCandidates = 25
    private static let candidateTTLSeconds: TimeInterval = 5 * 60

    @Published public private(set) var config: AmbientConfig
    @Published public private(set) var pendingCandidateCount: Int = 0
    @Published public private(set) var activeNudge: AmbientNudgePayload?
    @Published public private(set) var recentDigests: [AmbientDigestSummary] = []
    @Published public private(set) var isSynthesizing: Bool = false
    @Published public private(set) var droppedNoiseCount: Int = 0
    @Published public private(set) var blockedSecretCount: Int = 0
    @Published public private(set) var pausedUntil: Date?

    public let memoryManager: MemoryManager
    public let typingObserver: AmbientTypingObserver
    public let voiceListener: AmbientVoiceListener
    public let focusGate: FocusGate

    public var onPresentNudge: (@MainActor (AmbientNudgePayload) -> Void)?
    public var onDismissNudge: (@MainActor () -> Void)?

    private let secretFilter: (any AmbientSecretFiltering)?
    private let windowContextProvider: (any ActiveWindowContextProviding)?
    private let notificationDeliverer: (any NotificationDelivering)?
    private let userDefaults: UserDefaults

    // RAM-only candidate queue (wiped immediately upon batch synthesis or pause/stop)
    private var pendingCandidates: [(signal: AmbientSignal, eval: CommitmentEvaluation)] = []
    private var meetingAddedTodoIDs: [UUID] = []
    private var batchTimer: Timer?
    private var dailyDigestTimer: Timer?
    private var urgentCoalesceTask: Task<Void, Never>?
    private var autoDismissNudgeTask: Task<Void, Never>?
    private var lastDailyDigestDateTag: String?

    public init(
        memoryManager: MemoryManager,
        typingObserver: AmbientTypingObserver? = nil,
        voiceListener: AmbientVoiceListener? = nil,
        focusGate: FocusGate? = nil,
        secretFilter: (any AmbientSecretFiltering)? = nil,
        windowContextProvider: (any ActiveWindowContextProviding)? = nil,
        notificationDeliverer: (any NotificationDelivering)? = nil,
        userDefaults: UserDefaults = .standard,
        autoStartSensors: Bool = true
    ) {
        self.memoryManager = memoryManager
        self.typingObserver = typingObserver ?? AmbientTypingObserver()
        self.voiceListener = voiceListener ?? AmbientVoiceListener()
        self.focusGate = focusGate ?? FocusGate()
        self.secretFilter = secretFilter
        self.windowContextProvider = windowContextProvider
        self.notificationDeliverer = notificationDeliverer
        self.userDefaults = userDefaults

        if let data = userDefaults.data(forKey: Self.configStorageKey),
           let decoded = try? JSONDecoder().decode(AmbientConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = AmbientConfig()
        }

        wireCallbacks()
        if autoStartSensors {
            applyConfigState()
        }
    }

    public var isPaused: Bool {
        focusGate.isPaused()
    }

    public var totalEphemeralItemsInRAM: Int {
        pendingCandidates.count + typingObserver.ephemeralBufferItemCount
    }

    // MARK: - Configuration & Pause Controls

    public func updateConfig(_ updated: AmbientConfig) {
        config = updated
        if let data = try? JSONEncoder().encode(updated) {
            userDefaults.set(data, forKey: Self.configStorageKey)
        }
        applyConfigState()
    }

    public func pause(for seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        pausedUntil = until
        focusGate.pausedUntil = until
        clearAllEphemeralRAM()
        typingObserver.stop()
        voiceListener.setMuted(true)
        dismissActiveNudge()
    }

    public func resumeFromPause() {
        pausedUntil = nil
        focusGate.pausedUntil = nil
        voiceListener.setMuted(false)
        applyConfigState()
    }

    public func clearAllEphemeralRAM() {
        urgentCoalesceTask?.cancel()
        urgentCoalesceTask = nil
        pendingCandidates.removeAll()
        pendingCandidateCount = 0
        typingObserver.clearEphemeralBuffers()
    }

    public func stopAll() {
        batchTimer?.invalidate()
        batchTimer = nil
        dailyDigestTimer?.invalidate()
        dailyDigestTimer = nil
        clearAllEphemeralRAM()
        typingObserver.stop()
        voiceListener.stopAll()
    }

    // MARK: - Signal Ingestion (Stage 1 Gate)

    public func ingestClipboardText(_ text: String, sourceApp: String?, bundleID: String?) {
        guard config.isEnabled, config.workspaceSignalsEnabled, !isPaused else { return }
        let ctx = windowContextProvider?.currentWindowContext()
        let signal = AmbientSignal(
            source: .clipboard,
            text: text,
            appName: sourceApp ?? ctx?.appName,
            bundleID: bundleID ?? ctx?.bundleIdentifier,
            windowTitle: ctx?.windowTitle
        )
        ingest(signal)
    }

    public func ingestCapturedAsset(_ asset: CapturedAsset) {
        guard config.isEnabled, config.workspaceSignalsEnabled, !isPaused else { return }
        guard !asset.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let signal = AmbientSignal(
            source: .captureOCR,
            text: asset.ocrText,
            trailingContext: [asset.label],
            appName: asset.sourceAppName,
            windowTitle: asset.label,
            capturedAt: asset.createdAt
        )
        ingest(signal)
    }

    @discardableResult
    public func ingest(_ signal: AmbientSignal, referenceDate: Date = Date()) -> Bool {
        guard config.isEnabled, !focusGate.isPaused(at: referenceDate) else { return false }

        if let bundle = signal.bundleID?.lowercased(),
           config.blocklistedBundleIDs.contains(where: { $0.lowercased() == bundle }) {
            return false
        }

        if secretFilter?.containsSecret(signal.text) == true {
            blockedSecretCount += 1
            return false
        }

        let eval = CommitmentGate.evaluate(
            signal.text,
            secretFilter: secretFilter,
            referenceDate: referenceDate
        )
        guard eval.passesGate else {
            droppedNoiseCount += 1
            return false
        }

        // Prune expired RAM candidates before appending
        pendingCandidates.removeAll { referenceDate.timeIntervalSince($0.signal.capturedAt) > Self.candidateTTLSeconds }
        pendingCandidates.append((signal, eval))
        if pendingCandidates.count > Self.maxPendingCandidates {
            pendingCandidates.removeFirst(pendingCandidates.count - Self.maxPendingCandidates)
        }
        pendingCandidateCount = pendingCandidates.count

        // High-priority explicit reminders ("remind me...", wake phrase) synthesize quickly after 1.5s coalesce
        if eval.isExplicitHighPriority {
            urgentCoalesceTask?.cancel()
            urgentCoalesceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { return }
                await self?.flushAndSynthesizeNow()
            }
        }

        return true
    }

    // MARK: - Stage 2 Batched Synthesis & Interruption Routing

    @discardableResult
    public func flushAndSynthesizeNow(
        referenceDate: Date = Date()
    ) async -> LocalLLMThoughtExtractor.AmbientSynthesisBatchResult {
        urgentCoalesceTask?.cancel()
        urgentCoalesceTask = nil

        guard !pendingCandidates.isEmpty else {
            return LocalLLMThoughtExtractor.AmbientSynthesisBatchResult(
                summary: "",
                items: [],
                completedTodoIDs: [],
                backendUsed: "Empty"
            )
        }

        // Drain RAM queue immediately so raw text is wiped even while synthesis runs
        let batch = pendingCandidates
        pendingCandidates.removeAll()
        pendingCandidateCount = 0

        isSynthesizing = true
        defer { isSynthesizing = false }

        let openTodos = memoryManager.todos.filter { $0.status == .active || $0.status == .suggested }
        let result = await LocalLLMThoughtExtractor.synthesizeAmbientBatch(
            candidates: batch,
            openTodos: openTodos,
            config: memoryManager.llmConfig,
            referenceDate: referenceDate
        )

        var highestNudgeCandidate: (todo: TodoItem, confidence: Double, isUrgent: Bool)?

        for item in result.items {
            let outcome = memoryManager.upsertAmbientTodo(
                title: item.title,
                owner: item.owner,
                dueDate: item.dueDate,
                dueHint: item.dueHint,
                confidence: item.confidence,
                sourceKind: item.sourceKind,
                sourceExcerpt: item.sourceExcerpt,
                sourceApp: item.sourceApp,
                tags: item.tags
            )
            if focusGate.isInActiveMeeting {
                meetingAddedTodoIDs.append(outcome.todo.id)
            }
            if outcome.isNew {
                if let currentBest = highestNudgeCandidate {
                    if item.confidence > currentBest.confidence {
                        highestNudgeCandidate = (outcome.todo, item.confidence, item.isUrgent)
                    }
                } else {
                    highestNudgeCandidate = (outcome.todo, item.confidence, item.isUrgent)
                }
            }
        }

        // Mark suggested completions (never auto-deletes — asks for 1-click confirmation)
        var newlyCompletedSuggestion: TodoItem?
        for completedID in result.completedTodoIDs {
            if let marked = memoryManager.markSuggestedComplete(todoID: completedID) {
                newlyCompletedSuggestion = marked
            }
        }

        // Evaluate FocusGate for at most ONE calm Tier 1 pill
        if let best = highestNudgeCandidate {
            let tier = focusGate.evaluateTier(
                confidence: best.confidence,
                isUrgentOrExplicit: best.isUrgent,
                dueDate: best.todo.dueDate,
                posture: config.interruptionPosture,
                now: referenceDate
            )
            if tier == .softAmbientPill {
                let dueSuffix = best.todo.dueHint.map { " · \($0)" } ?? ""
                let ownerPrefix = best.todo.owner == .waitingOn ? "Waiting on: " : "Save task: "
                presentNudge(
                    AmbientNudgePayload(
                        kind: .suggestedTodo(best.todo),
                        title: "\(ownerPrefix)\(best.todo.title)",
                        subtitle: "\(best.todo.sourceApp ?? "Ambient Assistant")\(dueSuffix)"
                    ),
                    at: referenceDate
                )
            }
        } else if let comp = newlyCompletedSuggestion {
            let tier = focusGate.evaluateTier(
                confidence: 0.90,
                isUrgentOrExplicit: true,
                dueDate: comp.dueDate,
                posture: config.interruptionPosture,
                now: referenceDate
            )
            if tier == .softAmbientPill {
                presentNudge(
                    AmbientNudgePayload(
                        kind: .suggestedCompletion(comp),
                        title: "Mark done: \(comp.title)?",
                        subtitle: "Looks like you just completed this task"
                    ),
                    at: referenceDate
                )
            }
        }

        return result
    }

    // MARK: - Digests & Nudge Actions

    @discardableResult
    public func generateDailyDigest(now: Date = Date()) -> AmbientDigestSummary {
        let open = memoryManager.todos.filter { $0.status == .suggested || $0.status == .active }
        let waiting = memoryManager.waitingOnTodos
        let summaryText = "\(memoryManager.suggestedTodos.count) suggested · \(memoryManager.activeTodos.count) active · \(waiting.count) waiting on others"
        let digest = AmbientDigestSummary(
            kind: "daily",
            title: "Daily Action Digest",
            summary: summaryText,
            actionItemIDs: open.prefix(15).map(\.id),
            waitingOnCount: waiting.count,
            createdAt: now
        )
        insertDigest(digest)
        return digest
    }

    public func acceptActiveNudge() {
        guard let nudge = activeNudge else { return }
        switch nudge.kind {
        case .suggestedTodo(let todo):
            memoryManager.acceptSuggestedTodo(todo)
        case .suggestedCompletion(let todo):
            memoryManager.toggleComplete(todo)
        case .meetingDetected:
            voiceListener.engageForActiveMeeting()
        case .meetingDigest:
            break
        }
        dismissActiveNudge()
    }

    public func dismissActiveNudge() {
        autoDismissNudgeTask?.cancel()
        autoDismissNudgeTask = nil
        activeNudge = nil
        onDismissNudge?()
    }

    // MARK: - Internal Wiring

    private func wireCallbacks() {
        memoryManager.ambientDigestProvider = { [weak self] in
            self?.recentDigests ?? []
        }

        memoryManager.onTodoAcceptedWithDeadline = { [weak self] todo in
            guard let dueDate = todo.dueDate else { return }
            self?.notificationDeliverer?.scheduleDeadlineNotification(
                id: todo.id,
                title: todo.title,
                subtitle: todo.dueHint ?? todo.sourceApp,
                dueDate: dueDate
            )
        }

        memoryManager.onTodoDeadlineCleared = { [weak self] id in
            self?.notificationDeliverer?.cancelDeadlineNotification(id: id)
        }

        notificationDeliverer?.onDeadlineAction = { [weak self] todoID, action in
            guard let self else { return }
            switch action {
            case .complete:
                if let todo = self.memoryManager.todos.first(where: { $0.id == todoID && $0.status != .completed }) {
                    self.memoryManager.toggleComplete(todo)
                }
            case .snooze15m:
                self.memoryManager.snoozeTodo(id: todoID, seconds: 15 * 60)
            case .snooze1h:
                self.memoryManager.snoozeTodo(id: todoID, seconds: 60 * 60)
            case .snoozeTomorrow:
                self.memoryManager.snoozeTodo(id: todoID, seconds: 24 * 3600)
            }
        }

        typingObserver.onSignal = { [weak self] signal in
            self?.ingest(signal)
        }

        voiceListener.onUtterance = { [weak self] text, isMeeting, appName in
            guard let self else { return }
            let signal = AmbientSignal(
                source: isMeeting ? .meeting : .voiceDesk,
                text: text,
                appName: appName ?? (isMeeting ? "Meeting" : "Desk Mic")
            )
            self.ingest(signal)
        }

        voiceListener.onMeetingDetected = { [weak self] appName in
            guard let self, self.config.isEnabled, !self.isPaused else { return }
            self.focusGate.isInActiveMeeting = true
            self.meetingAddedTodoIDs.removeAll()
            if !self.config.autoEngageOnMeeting {
                self.presentNudge(
                    AmbientNudgePayload(
                        kind: .meetingDetected(appName: appName),
                        title: "\(appName) call detected",
                        subtitle: "Capture spoken action items locally?",
                        autoDismissSeconds: 10
                    )
                )
            }
        }

        voiceListener.onMeetingEnded = { [weak self] appName, durationSeconds in
            guard let self else { return }
            self.focusGate.isInActiveMeeting = false
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.flushAndSynthesizeNow()
                let uniqueIDs = Array(Set(self.meetingAddedTodoIDs))
                self.meetingAddedTodoIDs.removeAll()
                guard durationSeconds >= 30 || !uniqueIDs.isEmpty else { return }
                guard !uniqueIDs.isEmpty else { return }

                let waitingCount = self.memoryManager.todos
                    .filter { uniqueIDs.contains($0.id) && $0.owner == .waitingOn }
                    .count
                let digest = AmbientDigestSummary(
                    kind: "meeting",
                    title: "\(appName) Wrap-Up",
                    summary: "\(uniqueIDs.count) action \(uniqueIDs.count == 1 ? "item" : "items") captured from your \(appName) call",
                    actionItemIDs: uniqueIDs,
                    waitingOnCount: waitingCount
                )
                self.insertDigest(digest)
                self.presentNudge(
                    AmbientNudgePayload(
                        kind: .meetingDigest(digest: digest),
                        title: digest.title,
                        subtitle: digest.summary,
                        autoDismissSeconds: 12
                    )
                )
            }
        }
    }

    private func applyConfigState() {
        batchTimer?.invalidate()
        batchTimer = nil
        dailyDigestTimer?.invalidate()
        dailyDigestTimer = nil

        guard config.isEnabled, !isPaused else {
            typingObserver.stop()
            voiceListener.stopAll()
            clearAllEphemeralRAM()
            return
        }

        typingObserver.updatePolicy(
            allowlistedBundleIDs: config.allowlistedBundleIDs,
            blocklistedBundleIDs: config.blocklistedBundleIDs
        )
        if config.typingEnabled {
            typingObserver.start()
        } else {
            typingObserver.stop()
        }

        voiceListener.configure(
            mode: config.voiceMode,
            autoEngageOnMeeting: config.autoEngageOnMeeting
        )

        batchTimer = Timer.scheduledTimer(withTimeInterval: config.batchIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = await self?.flushAndSynthesizeNow()
            }
        }

        if config.dailyDigestEnabled {
            dailyDigestTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.checkDailyDigestTrigger()
                }
            }
        }
    }

    private func checkDailyDigestTrigger() {
        guard config.isEnabled, config.dailyDigestEnabled, !isPaused else { return }
        let now = Date()
        let cal = Calendar.current
        let hour = cal.component(.hour, from: now)
        guard hour == config.dailyDigestHour else { return }
        let dateTag = CapturedAsset.dateTagString(for: now)
        guard lastDailyDigestDateTag != dateTag else { return }
        lastDailyDigestDateTag = dateTag
        if memoryManager.openTodoCount > 0 {
            _ = generateDailyDigest(now: now)
        }
    }

    private func insertDigest(_ digest: AmbientDigestSummary) {
        recentDigests.insert(digest, at: 0)
        if recentDigests.count > 20 {
            recentDigests.removeLast(recentDigests.count - 20)
        }
    }

    private func presentNudge(_ nudge: AmbientNudgePayload, at now: Date = Date()) {
        focusGate.recordSoftNudgeShown(at: now)
        activeNudge = nudge
        onPresentNudge?(nudge)

        autoDismissNudgeTask?.cancel()
        autoDismissNudgeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(2.0, nudge.autoDismissSeconds) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.activeNudge?.id == nudge.id {
                self?.dismissActiveNudge()
            }
        }
    }
}
