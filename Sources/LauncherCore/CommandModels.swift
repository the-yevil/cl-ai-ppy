import Foundation

public enum CommandIcon: Equatable, Sendable {
    case sfSymbol(String)
    case appBundle(path: String)
    case colorSwatch(red: Double, green: Double, blue: Double, alpha: Double)
    case filePath(String)
}

public enum CommandExecutionResult: Equatable, Sendable {
    case dismiss
    case keepOpen(toast: String?)
    case navigate(PaletteRoute)
    case copyAndPaste(String)
    case copyOnly(String, toast: String?)
    case error(String)
}

public struct PreviewKeyValue: Equatable, Sendable, Identifiable {
    public var id: String { "\(label):\(value)" }
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public enum CommandPreview: Equatable, Sendable {
    case none
    case text(title: String, body: String, monospace: Bool)
    case keyValue(title: String, subtitle: String?, pairs: [PreviewKeyValue])
    case color(
        hex: String,
        rgb: String,
        hsl: String,
        red: Double,
        green: Double,
        blue: Double,
        alpha: Double
    )
}

public struct CommandAction: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let icon: String
    public let shortcutDisplay: String?
    public let isDestructive: Bool
    public let perform: @MainActor @Sendable () async -> CommandExecutionResult

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        icon: String,
        shortcutDisplay: String? = nil,
        isDestructive: Bool = false,
        perform: @escaping @MainActor @Sendable () async -> CommandExecutionResult
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.shortcutDisplay = shortcutDisplay
        self.isDestructive = isDestructive
        self.perform = perform
    }
}

public struct CommandItem: Identifiable, Sendable {
    public let id: String
    public let providerID: String
    public let sectionTitle: String
    public let title: String
    public let subtitle: String?
    public let keywords: [String]
    public let icon: CommandIcon
    public let badge: String?
    public let score: Double
    public let matchedTitleOffsets: [Int]
    public let preview: CommandPreview
    public let primaryAction: CommandAction
    public let secondaryActions: [CommandAction]

    public init(
        id: String,
        providerID: String,
        sectionTitle: String,
        title: String,
        subtitle: String? = nil,
        keywords: [String] = [],
        icon: CommandIcon,
        badge: String? = nil,
        score: Double = 0,
        matchedTitleOffsets: [Int] = [],
        preview: CommandPreview = .none,
        primaryAction: CommandAction,
        secondaryActions: [CommandAction] = []
    ) {
        self.id = id
        self.providerID = providerID
        self.sectionTitle = sectionTitle
        self.title = title
        self.subtitle = subtitle
        self.keywords = keywords
        self.icon = icon
        self.badge = badge
        self.score = score
        self.matchedTitleOffsets = matchedTitleOffsets
        self.preview = preview
        self.primaryAction = primaryAction
        self.secondaryActions = secondaryActions
    }

    public var allActions: [CommandAction] {
        [primaryAction] + secondaryActions
    }

    public func withAdjustedScore(_ newScore: Double) -> CommandItem {
        CommandItem(
            id: id,
            providerID: providerID,
            sectionTitle: sectionTitle,
            title: title,
            subtitle: subtitle,
            keywords: keywords,
            icon: icon,
            badge: badge,
            score: newScore,
            matchedTitleOffsets: matchedTitleOffsets,
            preview: preview,
            primaryAction: primaryAction,
            secondaryActions: secondaryActions
        )
    }
}

public struct CommandSection: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let priority: Int
    public let items: [CommandItem]

    public init(id: String, title: String, priority: Int, items: [CommandItem]) {
        self.id = id
        self.title = title
        self.priority = priority
        self.items = items
    }
}
