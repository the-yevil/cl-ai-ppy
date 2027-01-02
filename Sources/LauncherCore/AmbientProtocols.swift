import Foundation

public struct ActiveWindowContext: Equatable, Sendable {
    public let appName: String?
    public let bundleIdentifier: String?
    public let windowTitle: String?

    public init(
        appName: String? = nil,
        bundleIdentifier: String? = nil,
        windowTitle: String? = nil
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
    }
}

/// Decoupled secret check injected into MemoryKit so ambient buffers drop credentials
/// before any local LLM or database touches them.
public protocol AmbientSecretFiltering: Sendable {
    func containsSecret(_ text: String) -> Bool
}

public protocol ActiveWindowContextProviding: Sendable {
    @MainActor
    func currentWindowContext() -> ActiveWindowContext
}

public enum AmbientDeadlineAction: String, Sendable {
    case complete
    case snooze15m
    case snooze1h
    case snoozeTomorrow
}

/// Abstracts native UNUserNotificationCenter behind a safe protocol so unbundled test runs
/// and ad-hoc builds degrade gracefully without crashing.
@MainActor
public protocol NotificationDelivering: AnyObject {
    var onDeadlineAction: (@MainActor (UUID, AmbientDeadlineAction) -> Void)? { get set }
    func scheduleDeadlineNotification(id: UUID, title: String, subtitle: String?, dueDate: Date)
    func cancelDeadlineNotification(id: UUID)
}
