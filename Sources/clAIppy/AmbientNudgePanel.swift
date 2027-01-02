import AppKit
import clAIppyCore
import Foundation
import LauncherCore
import MemoryKit
import SwiftUI
@preconcurrency import UserNotifications
import UtilitiesKit

/// Bridges clAIppyCore's SecretDetector into MemoryKit's AmbientSecretFiltering protocol.
struct SecretDetectorFilterAdapter: AmbientSecretFiltering {
    func containsSecret(_ text: String) -> Bool {
        SecretDetector.analyze(text) != nil
    }
}

/// Bridges frontmost app & window title into MemoryKit without coupling MemoryKit to UtilitiesKit.
struct ActiveWindowContextAdapter: ActiveWindowContextProviding {
    @MainActor
    func currentWindowContext() -> ActiveWindowContext {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return ActiveWindowContext()
        }
        return ActiveWindowContext(
            appName: front.localizedName,
            bundleIdentifier: front.bundleIdentifier,
            windowTitle: nil
        )
    }
}

/// Safe wrapper around UNUserNotificationCenter that checks for a real `.app` bundle first
/// so `swift test` and CLI invocations never throw bundle exceptions.
@MainActor
final class SystemNotificationDeliverer: NSObject, NotificationDelivering, UNUserNotificationCenterDelegate {
    nonisolated private static let categoryID = "CLAIPPY_AMBIENT_DEADLINE"
    nonisolated private static let actionComplete = "CLAIPPY_COMPLETE"
    nonisolated private static let actionSnooze15m = "CLAIPPY_SNOOZE_15M"
    nonisolated private static let actionSnooze1h = "CLAIPPY_SNOOZE_1H"
    nonisolated private static let actionSnoozeTomorrow = "CLAIPPY_SNOOZE_TOMORROW"

    var onDeadlineAction: (@MainActor (UUID, AmbientDeadlineAction) -> Void)?

    private var isBundledApp: Bool {
        Bundle.main.bundlePath.hasSuffix(".app") && Bundle.main.bundleIdentifier != nil
    }

    private var didConfigureCategories = false

    override init() {
        super.init()
        if isBundledApp {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            registerCategories(on: center)
        }
    }

    func scheduleDeadlineNotification(id: UUID, title: String, subtitle: String?, dueDate: Date) {
        guard isBundledApp else { return }
        let secondsFromNow = dueDate.timeIntervalSinceNow
        guard secondsFromNow > 5 else { return }

        let center = UNUserNotificationCenter.current()
        registerCategories(on: center)

        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            if let subtitle, !subtitle.isEmpty {
                content.body = subtitle
            } else {
                content.body = "Scheduled task reminder from cl(AI)ppy"
            }
            content.sound = .default
            content.categoryIdentifier = Self.categoryID
            content.userInfo = ["todoID": id.uuidString]

            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(5, secondsFromNow),
                repeats: false
            )
            let req = UNNotificationRequest(
                identifier: "claippy.todo.\(id.uuidString)",
                content: content,
                trigger: trigger
            )
            center.add(req)
        }
    }

    func cancelDeadlineNotification(id: UUID) {
        guard isBundledApp else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: ["claippy.todo.\(id.uuidString)"]
        )
    }

    private func registerCategories(on center: UNUserNotificationCenter) {
        guard !didConfigureCategories else { return }
        didConfigureCategories = true

        let complete = UNNotificationAction(identifier: Self.actionComplete, title: "Complete", options: [])
        let s15 = UNNotificationAction(identifier: Self.actionSnooze15m, title: "Snooze 15m", options: [])
        let s1h = UNNotificationAction(identifier: Self.actionSnooze1h, title: "Snooze 1h", options: [])
        let sTom = UNNotificationAction(identifier: Self.actionSnoozeTomorrow, title: "Tomorrow", options: [])

        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [complete, s15, s1h, sTom],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let idStr = response.notification.request.content.userInfo["todoID"] as? String
        let actionID = response.actionIdentifier
        Task { @MainActor [weak self] in
            if let idStr, let uuid = UUID(uuidString: idStr) {
                switch actionID {
                case Self.actionComplete:
                    self?.onDeadlineAction?(uuid, .complete)
                case Self.actionSnooze15m:
                    self?.onDeadlineAction?(uuid, .snooze15m)
                case Self.actionSnooze1h:
                    self?.onDeadlineAction?(uuid, .snooze1h)
                case Self.actionSnoozeTomorrow:
                    self?.onDeadlineAction?(uuid, .snoozeTomorrow)
                default:
                    break
                }
            }
        }
        completionHandler()
    }
}

/// Non-activating Tier 1 floating pill shown calmly below the top-right menu bar.
/// Never steals keyboard focus from the user's active app.
@MainActor
final class AmbientNudgePanelController {
    private var panel: NSPanel?

    func show(
        nudge: AmbientNudgePayload,
        onAccept: @escaping () -> Void,
        onOpenInbox: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        hide()

        let size = NSSize(width: 356, height: 68)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(
            x: visible.maxX - size.width - 14,
            y: visible.maxY - size.height - 10,
            width: size.width,
            height: size.height
        )

        let window = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isFloatingPanel = true
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.75
        effect.layer?.borderColor = NSColor.separatorColor.cgColor

        let bannerView = AmbientNudgeBannerView(
            nudge: nudge,
            onPrimary: {
                switch nudge.kind {
                case .meetingDigest:
                    onOpenInbox()
                default:
                    onAccept()
                }
            },
            onDismiss: onDismiss
        )
        let hosting = NSHostingView(rootView: bannerView)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        effect.addSubview(hosting)

        window.contentView = effect
        window.orderFrontRegardless()
        panel = window
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct AmbientNudgeBannerView: View {
    let nudge: AmbientNudgePayload
    let onPrimary: () -> Void
    let onDismiss: () -> Void

    private var iconName: String {
        switch nudge.kind {
        case .suggestedTodo: return "sparkles"
        case .suggestedCompletion: return "checkmark.circle.fill"
        case .meetingDetected: return "waveform.circle.fill"
        case .meetingDigest: return "person.2.wave.2.fill"
        }
    }

    private var iconColor: Color {
        switch nudge.kind {
        case .suggestedTodo: return .accentColor
        case .suggestedCompletion: return .green
        case .meetingDetected: return .orange
        case .meetingDigest: return .purple
        }
    }

    private var primaryButtonLabel: String {
        switch nudge.kind {
        case .suggestedTodo: return "Save"
        case .suggestedCompletion: return "Done"
        case .meetingDetected: return "Capture"
        case .meetingDigest: return "Review"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(nudge.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(nudge.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(primaryButtonLabel, action: onPrimary)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
