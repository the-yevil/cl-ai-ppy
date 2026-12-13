import CryptoKit
import Foundation

public struct ImagePayload: Equatable, Hashable, Sendable {
    public let pngData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sha256Hex: String

    public init(pngData: Data, pixelWidth: Int, pixelHeight: Int) {
        self.pngData = pngData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sha256Hex = SHA256.hash(data: pngData)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public var formattedDimensions: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    public var formattedByteSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(pngData.count), countStyle: .file)
    }

    public static func == (lhs: ImagePayload, rhs: ImagePayload) -> Bool {
        lhs.sha256Hex == rhs.sha256Hex
            && lhs.pixelWidth == rhs.pixelWidth
            && lhs.pixelHeight == rhs.pixelHeight
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(sha256Hex)
        hasher.combine(pixelWidth)
        hasher.combine(pixelHeight)
    }
}

public enum ClipboardContent: Equatable, Hashable, Sendable {
    case text(String)
    case image(ImagePayload)
    case files([URL])

    public var deduplicationKey: String {
        switch self {
        case .text(let string):
            return "text:\(string)"
        case .image(let payload):
            return "image:\(payload.sha256Hex)"
        case .files(let urls):
            let normalized = urls
                .map { $0.standardizedFileURL.path }
                .joined(separator: "\n")
            return "files:\(normalized)"
        }
    }

    public var previewTitle: String {
        switch self {
        case .text(let string):
            return Self.sanitizeSingleLinePreview(string)
        case .image(let payload):
            return "Image (\(payload.formattedDimensions))"
        case .files(let urls):
            guard let first = urls.first else { return "Files" }
            if urls.count == 1 {
                return first.lastPathComponent
            }
            return "\(first.lastPathComponent) + \(urls.count - 1) more"
        }
    }

    public var detailSummary: String {
        switch self {
        case .text(let string):
            let lineCount = string.components(separatedBy: .newlines).count
            let charCount = string.count
            if lineCount > 1 {
                return "\(lineCount) lines · \(charCount) chars"
            }
            return "\(charCount) \(charCount == 1 ? "char" : "chars")"
        case .image(let payload):
            return payload.formattedByteSize
        case .files(let urls):
            guard let first = urls.first else { return "" }
            let parentPath = (first.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            if urls.count == 1 {
                return parentPath
            }
            return "\(urls.count) items · \(parentPath)"
        }
    }

    public var isImage: Bool {
        if case .image = self { return true }
        return false
    }

    public var textValue: String? {
        if case .text(let string) = self { return string }
        return nil
    }

    public static func sanitizeSingleLinePreview(_ text: String, maxLength: Int = 120) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard maxLength > 0 else { return "" }
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLength)) + "…"
    }
}

public struct ClipboardItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let content: ClipboardContent
    public let copiedAt: Date
    public let sourceAppName: String?
    public let sourceAppBundleID: String?
    public let secretInfo: SecretInfo?
    public let pipeAnalysis: ClipboardPipeAnalysis?

    public init(
        id: UUID = UUID(),
        content: ClipboardContent,
        copiedAt: Date = Date(),
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil,
        secretInfo: SecretInfo? = nil,
        pipeAnalysis: ClipboardPipeAnalysis? = nil
    ) {
        self.id = id
        self.content = content
        self.copiedAt = copiedAt
        self.sourceAppName = sourceAppName
        self.sourceAppBundleID = sourceAppBundleID
        self.secretInfo = secretInfo
        self.pipeAnalysis = pipeAnalysis
    }

    public var isSecret: Bool {
        secretInfo != nil
    }

    public var detectedColor: DetectedColor? {
        pipeAnalysis?.detectedColor
    }

    public var transformOptions: [ClipboardTransformOption] {
        pipeAnalysis?.options ?? []
    }

    /// Safe display title for the history list: masks detected secrets automatically.
    public var safePreviewTitle: String {
        if let secretInfo {
            return ClipboardContent.sanitizeSingleLinePreview(secretInfo.redactedText)
        }
        return content.previewTitle
    }

    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        if let appName = sourceAppName,
           appName.localizedCaseInsensitiveContains(trimmed) {
            return true
        }

        if let secretInfo,
           secretInfo.kindLabel.localizedCaseInsensitiveContains(trimmed)
            || "secret".localizedCaseInsensitiveContains(trimmed) {
            return true
        }

        switch content {
        case .text(let string):
            return string.localizedCaseInsensitiveContains(trimmed)
        case .image(let payload):
            let searchable = "image \(payload.formattedDimensions) \(payload.formattedByteSize)"
            return searchable.localizedCaseInsensitiveContains(trimmed)
        case .files(let urls):
            return urls.contains { url in
                url.lastPathComponent.localizedCaseInsensitiveContains(trimmed)
                    || url.path.localizedCaseInsensitiveContains(trimmed)
            }
        }
    }
}
