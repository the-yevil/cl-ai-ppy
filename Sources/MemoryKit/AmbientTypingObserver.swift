import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// Allowlist-first, event-driven Accessibility compose-field observer.
/// - Never logs raw keystrokes or writes raw text to disk.
/// - Hard-skips password fields (`IsSecureEventInputEnabled()` & `AXSecureTextField`) and blocklisted apps.
/// - Sets `AXManualAccessibility = true` on allowlisted Electron/Chromium apps so compose areas are readable.
/// - Retains `lastNonEmptyDraft` in RAM so pressing Enter/Send (which clears Slack/Messages to "") flushes the sent draft.
@MainActor
public final class AmbientTypingObserver: ObservableObject {
    private struct ContextEntry {
        let text: String
        let timestamp: Date
    }

    private static let pauseFlushNanoseconds: UInt64 = 2_600_000_000 // 2.6s typing pause
    private static let contextTTLSeconds: TimeInterval = 90
    private static let maxContextEntriesPerApp = 3
    private static let maxDraftLength = 1600

    private static let allowedTextRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
        "AXWebArea",
    ]

    @Published public private(set) var isObserving: Bool = false
    @Published public private(set) var activeObservedAppName: String?

    public var onSignal: (@MainActor (AmbientSignal) -> Void)?

    private var workspaceObserver: NSObjectProtocol?
    private var axObserver: AXObserver?
    private var observedPID: pid_t = 0
    private var observedAppName: String?
    private var observedBundleID: String?
    private var manualAXEnabledPIDs: Set<pid_t> = []

    // Ephemeral RAM-only buffers (wiped on pause/stop/app-quit)
    private var lastNonEmptyDraft: String = ""
    private var lastFlushedDraft: String = ""
    private var debounceFlushTask: Task<Void, Never>?
    private var trailingContextByBundle: [String: [ContextEntry]] = [:]

    private var allowlistedBundles: Set<String> = Set(AmbientConfig.defaultAllowlistedBundleIDs.map { $0.lowercased() })
    private var blocklistedBundles: Set<String> = Set(AmbientConfig.defaultBlocklistedBundleIDs.map { $0.lowercased() })

    public init() {}

    public var ephemeralBufferItemCount: Int {
        let draftCount = lastNonEmptyDraft.isEmpty ? 0 : 1
        let ringCount = trailingContextByBundle.values.reduce(0) { $0 + $1.count }
        return draftCount + ringCount
    }

    public func updatePolicy(allowlistedBundleIDs: [String], blocklistedBundleIDs: [String]) {
        allowlistedBundles = Set(allowlistedBundleIDs.map { $0.lowercased() })
        blocklistedBundles = Set(blocklistedBundleIDs.map { $0.lowercased() })
        if isObserving {
            attachToFrontmostAppIfEligible()
        }
    }

    public func start() {
        guard !isObserving else { return }
        guard AXIsProcessTrusted() else { return }
        isObserving = true

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppSwitch()
            }
        }

        attachToFrontmostAppIfEligible()
    }

    public func stop() {
        isObserving = false
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        detachAXObserver()
        clearEphemeralBuffers()
    }

    public func clearEphemeralBuffers() {
        debounceFlushTask?.cancel()
        debounceFlushTask = nil
        lastNonEmptyDraft = ""
        lastFlushedDraft = ""
        trailingContextByBundle.removeAll()
    }

    // MARK: - App & AXObserver Lifecycle

    private func handleAppSwitch() {
        flushPendingDraftIfNeeded()
        attachToFrontmostAppIfEligible()
    }

    private func attachToFrontmostAppIfEligible() {
        detachAXObserver()

        guard isObserving, AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return }
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundleID = front.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier else {
            return
        }

        let lowerBundle = bundleID.lowercased()
        guard !blocklistedBundles.contains(lowerBundle),
              allowlistedBundles.contains(lowerBundle) else {
            return
        }

        let pid = front.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)

        // Enable Chromium / Electron AX tree without triggering VoiceOver layout shifts.
        if manualAXEnabledPIDs.insert(pid).inserted {
            AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }

        var createdObserver: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let notifName = notification as String
            let observer = Unmanaged<AmbientTypingObserver>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                observer.handleAXNotification(notifName)
            }
        }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard AXObserverCreate(pid, callback, &createdObserver) == .success,
              let obs = createdObserver else {
            return
        }

        AXObserverAddNotification(obs, axApp, kAXFocusedUIElementChangedNotification as CFString, refcon)
        AXObserverAddNotification(obs, axApp, kAXValueChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)

        axObserver = obs
        observedPID = pid
        observedAppName = front.localizedName
        observedBundleID = bundleID
        activeObservedAppName = front.localizedName
    }

    private func detachAXObserver() {
        if let obs = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
            axObserver = nil
        }
        observedPID = 0
        observedAppName = nil
        observedBundleID = nil
        activeObservedAppName = nil
        lastNonEmptyDraft = ""
        lastFlushedDraft = ""
        debounceFlushTask?.cancel()
        debounceFlushTask = nil
    }

    private func handleAXNotification(_ notification: String) {
        guard isObserving, observedPID > 0 else { return }

        // Hard skip whenever macOS Secure Event Input is active (password fields / sudo / 1Password).
        if IsSecureEventInputEnabled() {
            lastNonEmptyDraft = ""
            lastFlushedDraft = ""
            return
        }

        if notification == (kAXFocusedUIElementChangedNotification as String) {
            flushPendingDraftIfNeeded()
        }

        let axApp = AXUIElementCreateApplication(observedPID)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let rawFocused = focusedRef else {
            return
        }
        let element = rawFocused as! AXUIElement

        // Verify role is a safe non-secure text control
        let role = Self.stringAttribute(kAXRoleAttribute as CFString, on: element) ?? ""
        let subrole = Self.stringAttribute(kAXSubroleAttribute as CFString, on: element) ?? ""
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            lastNonEmptyDraft = ""
            lastFlushedDraft = ""
            return
        }
        guard Self.allowedTextRoles.contains(role) else { return }

        guard let currentValue = Self.stringAttribute(kAXValueAttribute as CFString, on: element) else {
            return
        }

        let trimmed = currentValue.trimmingCharacters(in: .whitespacesAndNewlines)

        // Case 1: Compose box suddenly cleared to empty after user typed >= 8 chars -> user pressed Enter/Send!
        if trimmed.isEmpty && lastNonEmptyDraft.count >= 8 {
            flushPendingDraftIfNeeded()
            lastNonEmptyDraft = ""
            lastFlushedDraft = ""
            return
        }

        guard !trimmed.isEmpty else { return }
        lastNonEmptyDraft = String(trimmed.suffix(Self.maxDraftLength))

        // Schedule idle-pause flush (2.6s after last keystroke)
        debounceFlushTask?.cancel()
        debounceFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.pauseFlushNanoseconds)
            guard !Task.isCancelled else { return }
            self?.flushPendingDraftIfNeeded()
        }
    }

    /// Public entry point usable both by live AX events and deterministic unit tests.
    public func ingestComposeSnapshot(
        _ currentText: String,
        appName: String?,
        bundleID: String?,
        windowTitle: String?,
        isSecureInput: Bool = false
    ) {
        if isSecureInput {
            lastNonEmptyDraft = ""
            lastFlushedDraft = ""
            return
        }
        if let bundle = bundleID?.lowercased() {
            if blocklistedBundles.contains(bundle) || !allowlistedBundles.contains(bundle) {
                return
            }
        }

        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && lastNonEmptyDraft.count >= 8 {
            observedAppName = appName
            observedBundleID = bundleID
            flushPendingDraftIfNeeded(explicitWindowTitle: windowTitle)
            lastNonEmptyDraft = ""
            lastFlushedDraft = ""
            return
        }

        guard !trimmed.isEmpty else { return }
        observedAppName = appName
        observedBundleID = bundleID
        lastNonEmptyDraft = String(trimmed.suffix(Self.maxDraftLength))
    }

    public func flushPendingDraftIfNeeded(explicitWindowTitle: String? = nil) {
        let draft = lastNonEmptyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft.count >= 8, draft != lastFlushedDraft else { return }

        // Compute only the newly written delta when extending an existing draft
        let delta: String
        if !lastFlushedDraft.isEmpty, draft.hasPrefix(lastFlushedDraft) {
            delta = String(draft.dropFirst(lastFlushedDraft.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            delta = draft
        }
        lastFlushedDraft = draft
        guard delta.count >= 6 else { return }

        let now = Date()
        let bundleKey = (observedBundleID ?? "unknown").lowercased()
        pruneContextRing(now: now)
        let priorContext = (trailingContextByBundle[bundleKey] ?? []).map(\.text)

        // Append current line to 90s / 3-entry RAM ring buffer
        var updatedRing = trailingContextByBundle[bundleKey] ?? []
        updatedRing.append(ContextEntry(text: String(delta.prefix(260)), timestamp: now))
        if updatedRing.count > Self.maxContextEntriesPerApp {
            updatedRing.removeFirst(updatedRing.count - Self.maxContextEntriesPerApp)
        }
        trailingContextByBundle[bundleKey] = updatedRing

        let winTitle = explicitWindowTitle ?? (observedPID > 0 ? Self.focusedWindowTitle(pid: observedPID) : nil)
        let signal = AmbientSignal(
            source: .typing,
            text: delta,
            trailingContext: priorContext,
            appName: observedAppName,
            bundleID: observedBundleID,
            windowTitle: winTitle,
            capturedAt: now
        )
        onSignal?(signal)
    }

    private func pruneContextRing(now: Date) {
        for (key, entries) in trailingContextByBundle {
            let fresh = entries.filter { now.timeIntervalSince($0.timestamp) <= Self.contextTTLSeconds }
            if fresh.isEmpty {
                trailingContextByBundle.removeValue(forKey: key)
            } else {
                trailingContextByBundle[key] = fresh
            }
        }
    }

    private static func stringAttribute(_ attr: CFString, on element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &ref) == .success,
              let str = ref as? String else {
            return nil
        }
        return str
    }

    private static func focusedWindowTitle(pid: pid_t) -> String? {
        let axApp = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let win = winRef else {
            return nil
        }
        return stringAttribute(kAXTitleAttribute as CFString, on: (win as! AXUIElement))
    }
}
