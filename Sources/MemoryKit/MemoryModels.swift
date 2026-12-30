import Foundation

public enum MemoryDocumentKind: String, Codable, Equatable, Sendable, CaseIterable {
    case screenshot
    case gif
    case thought
    case voiceNote
    case clipboard

    public var displayName: String {
        switch self {
        case .screenshot: return "Screenshot"
        case .gif: return "GIF"
        case .thought: return "Thought"
        case .voiceNote: return "Voice Note"
        case .clipboard: return "Clipboard"
        }
    }

    public var iconName: String {
        switch self {
        case .screenshot: return "camera.viewfinder"
        case .gif: return "record.circle"
        case .thought: return "brain.head.profile"
        case .voiceNote: return "waveform"
        case .clipboard: return "doc.on.clipboard"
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

public struct TodoItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var notes: String?
    public var status: TodoStatus
    public var dueHint: String?
    public let sourceKind: MemoryDocumentKind
    public let sourceExcerpt: String?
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
        sourceKind: MemoryDocumentKind = .thought,
        sourceExcerpt: String? = nil,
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
        self.sourceKind = sourceKind
        self.sourceExcerpt = sourceExcerpt
        self.tags = tags
        self.reminderIdentifier = reminderIdentifier
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
