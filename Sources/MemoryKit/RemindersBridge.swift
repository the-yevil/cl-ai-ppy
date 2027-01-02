@preconcurrency import EventKit
import Foundation

public enum RemindersBridgeError: LocalizedError, Sendable {
    case permissionDenied
    case noDefaultCalendar
    case saveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Reminders access denied. Grant permission in System Settings → Privacy & Security → Reminders."
        case .noDefaultCalendar:
            return "No default Apple Reminders list was found."
        case .saveFailed(let reason):
            return "Could not save reminder: \(reason)"
        }
    }
}

/// Optional 1-click bridge from cl(AI)ppy's local Todo Inbox into native Apple Reminders.
public final class RemindersBridge: @unchecked Sendable {
    private let eventStore = EKEventStore()

    public init() {}

    public func createReminder(for todo: TodoItem) async throws -> String {
        let granted = try await requestAccess()
        guard granted else {
            throw RemindersBridgeError.permissionDenied
        }

        guard let calendar = eventStore.defaultCalendarForNewReminders() else {
            throw RemindersBridgeError.noDefaultCalendar
        }

        let reminder = EKReminder(eventStore: eventStore)
        reminder.calendar = calendar
        reminder.title = todo.title
        var noteParts: [String] = []
        if let dueHint = todo.dueHint, !dueHint.isEmpty {
            noteParts.append("Due: \(dueHint)")
        }
        if let notes = todo.notes, !notes.isEmpty {
            noteParts.append(notes)
        }
        if !todo.tags.isEmpty {
            noteParts.append("Tags: " + todo.tags.map { "#\($0)" }.joined(separator: " "))
        }
        if !noteParts.isEmpty {
            reminder.notes = noteParts.joined(separator: "\n")
        }

        do {
            try eventStore.save(reminder, commit: true)
            return reminder.calendarItemIdentifier
        } catch {
            throw RemindersBridgeError.saveFailed(error.localizedDescription)
        }
    }

    private func requestAccess() async throws -> Bool {
        if #available(macOS 14.0, *) {
            return try await eventStore.requestFullAccessToReminders()
        } else {
            return try await withCheckedThrowingContinuation { continuation in
                eventStore.requestAccess(to: .reminder) { granted, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: granted)
                    }
                }
            }
        }
    }
}
