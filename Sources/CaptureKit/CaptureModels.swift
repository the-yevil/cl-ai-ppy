import CoreGraphics
import Foundation

public enum CaptureMediaKind: String, Codable, Equatable, Sendable {
    case screenshot
    case gif
}

public struct CapturedAsset: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: CaptureMediaKind
    public let filePath: String
    public var label: String
    public var tags: [String]
    public var ocrText: String
    public let sourceAppName: String?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let frameCount: Int?
    public let durationSeconds: Double?
    public let createdAt: Date
    public let createdByClaippy: Bool

    public init(
        id: UUID = UUID(),
        kind: CaptureMediaKind,
        filePath: String,
        label: String,
        tags: [String] = [],
        ocrText: String = "",
        sourceAppName: String? = nil,
        pixelWidth: Int,
        pixelHeight: Int,
        frameCount: Int? = nil,
        durationSeconds: Double? = nil,
        createdAt: Date = Date(),
        createdByClaippy: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.filePath = filePath
        self.label = label
        self.tags = tags
        self.ocrText = ocrText
        self.sourceAppName = sourceAppName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frameCount = frameCount
        self.durationSeconds = durationSeconds
        self.createdAt = createdAt
        self.createdByClaippy = createdByClaippy
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, filePath, label, tags, ocrText, sourceAppName
        case pixelWidth, pixelHeight, frameCount, durationSeconds, createdAt, createdByClaippy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(CaptureMediaKind.self, forKey: .kind)
        filePath = try container.decode(String.self, forKey: .filePath)
        label = try container.decode(String.self, forKey: .label)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        ocrText = try container.decodeIfPresent(String.self, forKey: .ocrText) ?? ""
        sourceAppName = try container.decodeIfPresent(String.self, forKey: .sourceAppName)
        pixelWidth = try container.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try container.decode(Int.self, forKey: .pixelHeight)
        frameCount = try container.decodeIfPresent(Int.self, forKey: .frameCount)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        createdByClaippy = try container.decodeIfPresent(Bool.self, forKey: .createdByClaippy) ?? true
    }

    public var dimensionsText: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    public var createdDateTag: String {
        Self.dateTagString(for: createdAt)
    }

    public var formattedCreatedAt: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: createdAt)
    }

    public var shortCreatedAt: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, HH:mm"
        return formatter.string(from: createdAt)
    }

    public var relativeCreatedAt: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: createdAt, relativeTo: Date())
    }

    public static func dateTagString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public static func filenameTimestamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter.string(from: date)
    }

    public var searchableText: String {
        var parts: [String] = [label, createdDateTag]
        if createdByClaippy {
            parts.append("claippy")
        }
        if !tags.isEmpty {
            parts.append(tags.joined(separator: " "))
        }
        if !ocrText.isEmpty {
            parts.append(ocrText)
        }
        if let sourceAppName, !sourceAppName.isEmpty {
            parts.append(sourceAppName)
        }
        return parts.joined(separator: "\n")
    }
}

public struct GIFRecordingConfig: Equatable, Sendable {
    public let fps: Int
    public let maxDurationSeconds: TimeInterval
    public let maxDimension: CGFloat
    public let loopCount: Int

    public init(
        fps: Int = 12,
        maxDurationSeconds: TimeInterval = 30,
        maxDimension: CGFloat = 1280,
        loopCount: Int = 0
    ) {
        self.fps = max(1, min(fps, 30))
        self.maxDurationSeconds = max(1, maxDurationSeconds)
        self.maxDimension = max(160, maxDimension)
        self.loopCount = max(0, loopCount)
    }
}

public enum CaptureError: LocalizedError, Sendable {
    case cancelled
    case screenRecordingPermissionDenied
    case noDisplayFound
    case captureFailed(String)
    case encodingFailed(String)
    case noFramesRecorded

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Capture cancelled."
        case .screenRecordingPermissionDenied:
            return "Screen Recording permission is required. Enable cl(AI)ppy in System Settings → Privacy & Security → Screen Recording."
        case .noDisplayFound:
            return "No active display found for capture."
        case .captureFailed(let reason):
            return "Capture failed: \(reason)"
        case .encodingFailed(let reason):
            return "Encoding failed: \(reason)"
        case .noFramesRecorded:
            return "No video frames were recorded."
        }
    }
}
