import Foundation

public enum AmbientSignalSource: String, Codable, Equatable, Sendable, CaseIterable {
    case clipboard
    case captureOCR
    case typing
    case voiceDesk
    case meeting

    public var displayName: String {
        switch self {
        case .clipboard: return "Clipboard"
        case .captureOCR: return "Screenshot / GIF"
        case .typing: return "Typed Context"
        case .voiceDesk: return "Desk Voice"
        case .meeting: return "Meeting Audio"
        }
    }

    public var memoryKind: MemoryDocumentKind {
        switch self {
        case .clipboard: return .clipboard
        case .captureOCR: return .screenshot
        case .typing: return .ambientTyping
        case .voiceDesk: return .voiceNote
        case .meeting: return .ambientMeeting
        }
    }
}

/// Ephemeral RAM-only ambient signal candidate (never persisted raw to disk).
public struct AmbientSignal: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let source: AmbientSignalSource
    public let text: String
    public let trailingContext: [String]
    public let appName: String?
    public let bundleID: String?
    public let windowTitle: String?
    public let capturedAt: Date

    public init(
        id: UUID = UUID(),
        source: AmbientSignalSource,
        text: String,
        trailingContext: [String] = [],
        appName: String? = nil,
        bundleID: String? = nil,
        windowTitle: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.source = source
        self.text = text
        self.trailingContext = trailingContext
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.capturedAt = capturedAt
    }
}

public enum AmbientInterruptionPosture: String, Codable, CaseIterable, Identifiable, Sendable {
    case quiet
    case balanced
    case proactive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .quiet: return "Quiet (Inbox Only)"
        case .balanced: return "Balanced"
        case .proactive: return "Proactive"
        }
    }

    public var subtitle: String {
        switch self {
        case .quiet:
            return "Zero commitment popups — interrupts only on actual deadlines & meeting wrap-ups"
        case .balanced:
            return "Soft non-activating pill for high-confidence commitments when idle (15m cooldown)"
        case .proactive:
            return "Soft pill for likely commitments when idle (5m cooldown)"
        }
    }

    public var minimumPillConfidence: Double {
        switch self {
        case .quiet: return 1.01 // never fires Tier 1 pills
        case .balanced: return 0.85
        case .proactive: return 0.72
        }
    }

    public var pillCooldownSeconds: TimeInterval {
        switch self {
        case .quiet: return .greatestFiniteMagnitude
        case .balanced: return 15 * 60
        case .proactive: return 5 * 60
        }
    }
}

public enum AmbientVoiceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case meetingAutoDetect
    case armedDeskWakePhrase
    case armedDeskFull

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .meetingAutoDetect: return "Meeting Auto-Detect"
        case .armedDeskWakePhrase: return "Desk Mic (Wake Phrase)"
        case .armedDeskFull: return "Desk Mic (Full Commitments)"
        }
    }

    public var subtitle: String {
        switch self {
        case .off:
            return "Microphone disabled for background listening"
        case .meetingAutoDetect:
            return "Zero idle mic / no orange dot — detects active calls and captures action items"
        case .armedDeskWakePhrase:
            return "Listens on built-in mic for 'Note to self…', 'Remind me…', 'Action item…'"
        case .armedDeskFull:
            return "VAD-gated built-in mic catches natural spoken commitments"
        }
    }
}

public struct AmbientConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var workspaceSignalsEnabled: Bool
    public var typingEnabled: Bool
    public var voiceMode: AmbientVoiceMode
    public var autoEngageOnMeeting: Bool
    public var interruptionPosture: AmbientInterruptionPosture
    public var dailyDigestEnabled: Bool
    public var dailyDigestHour: Int
    public var batchIntervalSeconds: TimeInterval
    public var allowlistedBundleIDs: [String]
    public var blocklistedBundleIDs: [String]

    public static let defaultAllowlistedBundleIDs: [String] = [
        "com.tinyspeck.slackmacgap",     // Slack
        "com.apple.mail",                // Apple Mail
        "com.apple.MobileSMS",           // Messages
        "com.apple.Notes",               // Apple Notes
        "com.hnc.Discord",               // Discord
        "notion.id",                     // Notion
        "com.linear",                    // Linear
        "com.microsoft.teams2",          // Teams
        "com.apple.Safari",              // Safari
        "com.google.Chrome",             // Chrome
        "company.thebrowser.Browser",    // Arc
        "md.obsidian",                   // Obsidian
    ]

    public static let defaultBlocklistedBundleIDs: [String] = [
        "com.1password.1password",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
    ]

    public init(
        isEnabled: Bool = true,
        workspaceSignalsEnabled: Bool = true,
        typingEnabled: Bool = true,
        voiceMode: AmbientVoiceMode = .meetingAutoDetect,
        autoEngageOnMeeting: Bool = false,
        interruptionPosture: AmbientInterruptionPosture = .balanced,
        dailyDigestEnabled: Bool = true,
        dailyDigestHour: Int = 17,
        batchIntervalSeconds: TimeInterval = 120,
        allowlistedBundleIDs: [String] = AmbientConfig.defaultAllowlistedBundleIDs,
        blocklistedBundleIDs: [String] = AmbientConfig.defaultBlocklistedBundleIDs
    ) {
        self.isEnabled = isEnabled
        self.workspaceSignalsEnabled = workspaceSignalsEnabled
        self.typingEnabled = typingEnabled
        self.voiceMode = voiceMode
        self.autoEngageOnMeeting = autoEngageOnMeeting
        self.interruptionPosture = interruptionPosture
        self.dailyDigestEnabled = dailyDigestEnabled
        self.dailyDigestHour = max(0, min(23, dailyDigestHour))
        self.batchIntervalSeconds = max(15, batchIntervalSeconds)
        self.allowlistedBundleIDs = allowlistedBundleIDs
        self.blocklistedBundleIDs = blocklistedBundleIDs
    }
}

public enum InterruptionTier: String, Equatable, Sendable {
    case silent
    case softAmbientPill
    case deadlineNotification
    case meetingDigest
}

public struct AmbientNudgePayload: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case suggestedTodo(TodoItem)
        case suggestedCompletion(TodoItem)
        case meetingDetected(appName: String)
        case meetingDigest(digest: AmbientDigestSummary)
    }

    public let id: UUID
    public let kind: Kind
    public let title: String
    public let subtitle: String
    public let autoDismissSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        kind: Kind,
        title: String,
        subtitle: String,
        autoDismissSeconds: TimeInterval = 7.5
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.autoDismissSeconds = autoDismissSeconds
    }
}

public struct AmbientDigestSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: String // "meeting", "daily", "manual"
    public let title: String
    public let summary: String
    public let actionItemIDs: [UUID]
    public let waitingOnCount: Int
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: String,
        title: String,
        summary: String,
        actionItemIDs: [UUID],
        waitingOnCount: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.actionItemIDs = actionItemIDs
        self.waitingOnCount = waitingOnCount
        self.createdAt = createdAt
    }
}
