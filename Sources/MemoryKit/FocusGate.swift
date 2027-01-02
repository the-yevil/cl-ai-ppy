import AppKit
import CoreGraphics
import Foundation

/// Determines when it is safe to show a gentle Tier 1 ambient pill vs staying 100% silent.
/// Never interrupts while the user is actively typing, presenting/fullscreen, in a call, or within cooldown.
@MainActor
public final class FocusGate {
    public static let minimumIdleSecondsForPill: TimeInterval = 10.0

    private static let presentationBundleIDs: Set<String> = [
        "com.apple.iWork.Keynote",
        "com.microsoft.Powerpoint",
    ]

    public var isInActiveMeeting: Bool = false
    public var pausedUntil: Date?
    public private(set) var lastSoftNudgeAt: Date?

    private let idleSecondsProvider: @MainActor () -> TimeInterval
    private let fullscreenCheckProvider: @MainActor () -> Bool

    public init(
        idleSecondsProvider: @escaping @MainActor () -> TimeInterval = FocusGate.systemIdleSeconds,
        fullscreenCheckProvider: @escaping @MainActor () -> Bool = FocusGate.isFrontmostWindowFullscreenOrPresentation
    ) {
        self.idleSecondsProvider = idleSecondsProvider
        self.fullscreenCheckProvider = fullscreenCheckProvider
    }

    public func isPaused(at now: Date = Date()) -> Bool {
        guard let pausedUntil else { return false }
        if pausedUntil <= now {
            self.pausedUntil = nil
            return false
        }
        return true
    }

    public func recordSoftNudgeShown(at now: Date = Date()) {
        lastSoftNudgeAt = now
    }

    public func evaluateTier(
        confidence: Double,
        isUrgentOrExplicit: Bool,
        dueDate: Date?,
        posture: AmbientInterruptionPosture,
        now: Date = Date()
    ) -> InterruptionTier {
        guard posture != .quiet else { return .silent }
        guard !isPaused(at: now) else { return .silent }
        guard !isInActiveMeeting else { return .silent }
        guard confidence >= posture.minimumPillConfidence else { return .silent }

        let dueSoon: Bool = {
            guard let dueDate else { return false }
            let delta = dueDate.timeIntervalSince(now)
            return delta > 0 && delta <= 24 * 3600
        }()

        guard isUrgentOrExplicit || dueSoon else {
            return .silent
        }

        if let last = lastSoftNudgeAt,
           now.timeIntervalSince(last) < posture.pillCooldownSeconds {
            return .silent
        }

        guard idleSecondsProvider() >= Self.minimumIdleSecondsForPill else {
            return .silent
        }

        guard !fullscreenCheckProvider() else {
            return .silent
        }

        return .softAmbientPill
    }

    public static func systemIdleSeconds() -> TimeInterval {
        let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let clickIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return min(keyIdle, clickIdle)
    }

    public static func isFrontmostWindowFullscreenOrPresentation() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        if let bundleID = front.bundleIdentifier, presentationBundleIDs.contains(bundleID) {
            return true
        }
        // Check if any on-screen layer-0 window of the frontmost app covers the full display (including menu bar)
        guard let screen = NSScreen.main else { return false }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in infoList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid == front.processIdentifier,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            if rect.width >= screen.frame.width && rect.height >= screen.frame.height {
                return true
            }
        }
        return false
    }
}
