import Foundation

public enum MemoryDocumentKind: String, Codable, Equatable, Sendable, CaseIterable {
    case screenshot
    case gif
    case thought
    case voiceNote
    case clipboard
    case ambientTyping
    case ambientMeeting

    public var displayName: String {
        switch self {
        case .screenshot: return "Screenshot"
        case .gif: return "GIF"
        case .thought: return "Thought"
        case .voiceNote: return "Voice Note"
        case .clipboard: return "Clipboard"
        case .ambientTyping: return "Ambient Context"
        case .ambientMeeting: return "Meeting Digest"
        }
    }

    public var iconName: String {
        switch self {
        case .screenshot: return "camera.viewfinder"
        case .gif: return "record.circle"
        case .thought: return "brain.head.profile"
        case .voiceNote: return "waveform"
        case .clipboard: return "doc.on.clipboard"
        case .ambientTyping: return "keyboard"
        case .ambientMeeting: return "person.2.wave.2"
        }
    }
}

public struct MemoryDocument: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: MemoryDocumentKind
    public var title: String
    public var body: String
    public var tags: [String]
    public let filePath: String?
    public let sourceApp: String?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: MemoryDocumentKind,
        title: String,
        body: String,
        tags: [String] = [],
        filePath: String? = nil,
        sourceApp: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.tags = tags
        self.filePath = filePath
        self.sourceApp = sourceApp
        self.createdAt = createdAt
    }

    public var combinedText: String {
        var parts = [title]
        if !tags.isEmpty {
            parts.append(tags.joined(separator: " "))
        }
        if !body.isEmpty {
            parts.append(body)
        }
        if let sourceApp, !sourceApp.isEmpty {
            parts.append(sourceApp)
        }
        return parts.joined(separator: "\n")
    }
}

public struct MemorySearchHit: Identifiable, Equatable, Sendable {
    public var id: String { document.id }
    public let document: MemoryDocument
    public let score: Double
    public let lexicalScore: Double
    public let semanticScore: Double

    public init(
        document: MemoryDocument,
        score: Double,
        lexicalScore: Double,
        semanticScore: Double
    ) {
        self.document = document
        self.score = score
        self.lexicalScore = lexicalScore
        self.semanticScore = semanticScore
    }
}

public enum TodoStatus: String, Codable, Equatable, Sendable, CaseIterable {
    case suggested
    case active
    case completed
    case dismissed
}

public enum TodoOwner: String, Codable, Equatable, Sendable, CaseIterable {
    case me
    case waitingOn

    public var displayLabel: String {
        switch self {
        case .me: return "Mine"
        case .waitingOn: return "Waiting On"
        }
    }
}

public struct TodoItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var notes: String?
    public var status: TodoStatus
    public var dueHint: String?
    public var dueDate: Date?
    public var owner: TodoOwner
    public var confidence: Double?
    public let sourceKind: MemoryDocumentKind
    public let sourceExcerpt: String?
    public var sourceApp: String?
    public var suggestedComplete: Bool
    public var tags: [String]
    public var reminderIdentifier: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        notes: String? = nil,
        status: TodoStatus = .suggested,
        dueHint: String? = nil,
        dueDate: Date? = nil,
        owner: TodoOwner = .me,
        confidence: Double? = nil,
        sourceKind: MemoryDocumentKind = .thought,
        sourceExcerpt: String? = nil,
        sourceApp: String? = nil,
        suggestedComplete: Bool = false,
        tags: [String] = [],
        reminderIdentifier: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.status = status
        self.dueHint = dueHint
        self.dueDate = dueDate
        self.owner = owner
        self.confidence = confidence
        self.sourceKind = sourceKind
        self.sourceExcerpt = sourceExcerpt
        self.sourceApp = sourceApp
        self.suggestedComplete = suggestedComplete
        self.tags = tags
        self.reminderIdentifier = reminderIdentifier
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, notes, status, dueHint, dueDate, owner, confidence
        case sourceKind, sourceExcerpt, sourceApp, suggestedComplete
        case tags, reminderIdentifier, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        status = try c.decodeIfPresent(TodoStatus.self, forKey: .status) ?? .suggested
        dueHint = try c.decodeIfPresent(String.self, forKey: .dueHint)
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        owner = try c.decodeIfPresent(TodoOwner.self, forKey: .owner) ?? .me
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        sourceKind = try c.decodeIfPresent(MemoryDocumentKind.self, forKey: .sourceKind) ?? .thought
        sourceExcerpt = try c.decodeIfPresent(String.self, forKey: .sourceExcerpt)
        sourceApp = try c.decodeIfPresent(String.self, forKey: .sourceApp)
        suggestedComplete = try c.decodeIfPresent(Bool.self, forKey: .suggestedComplete) ?? false
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        reminderIdentifier = try c.decodeIfPresent(String.self, forKey: .reminderIdentifier)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}
