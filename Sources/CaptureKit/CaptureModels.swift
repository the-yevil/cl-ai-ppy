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
        createdAt: Date = Date()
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
    }

    public var dimensionsText: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    public var searchableText: String {
        var parts: [String] = [label]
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
