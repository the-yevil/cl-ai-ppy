import CoreGraphics
import Darwin
import Foundation
@preconcurrency import Vision

public protocol OCRRecognizing: Sendable {
    func recognizeText(in cgImage: CGImage) async -> String
    func classifyImage(_ cgImage: CGImage) async -> [String]
}

public extension OCRRecognizing {
    func classifyImage(_ cgImage: CGImage) async -> [String] {
        []
    }
}

/// On-device Apple Vision OCR + visual scene classification + semantic auto-tagging for screenshots & GIFs.
public final class VisionOCRService: OCRRecognizing, Sendable {
    private static let ignoredVisualLabels: Set<String> = [
        "structure", "rectangle", "material", "pattern", "snapshot",
        "screenshot", "display", "monitor", "screen", "electronics",
        "technology", "computer", "machine", "device", "interior"
    ]

    public init() {}

    public func recognizeText(in cgImage: CGImage) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                    continuation.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    continuation.resume(returning: "")
                }
            }
        }
    }

    /// Runs on-device Vision `VNClassifyImageRequest` to extract semantic visual tags without cloud calls.
    public func classifyImage(_ cgImage: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let request = VNClassifyImageRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let labels = observations
                        .filter { $0.confidence >= 0.32 }
                        .prefix(8)
                        .map {
                            $0.identifier
                                .lowercased()
                                .replacingOccurrences(of: "_", with: "-")
                                .replacingOccurrences(of: " ", with: "-")
                        }
                        .filter { !$0.isEmpty && !Self.ignoredVisualLabels.contains($0) }
                    continuation.resume(returning: Array(labels.prefix(4)))
                } catch {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    /// Generates lightweight semantic tags from OCR text and source app without network calls.
    public static func autoSuggestTags(from ocrText: String, sourceAppName: String?) -> [String] {
        autoSuggestTags(
            from: ocrText,
            sourceAppName: sourceAppName,
            kind: .screenshot,
            visualLabels: [],
            createdAt: Date(),
            createdByClaippy: true
        )
    }

    /// Full auto-tagging pipeline for screenshots and GIFs created through cl(AI)ppy.
    /// Always tags media kind (`screenshot`/`gif`), origin (`claippy`), creation date (`yyyy-MM-dd`),
    /// source app, OCR-derived semantic categories, and on-device Vision visual classifications.
    public static func autoSuggestTags(
        from ocrText: String,
        sourceAppName: String?,
        kind: CaptureMediaKind,
        visualLabels: [String] = [],
        createdAt: Date = Date(),
        createdByClaippy: Bool = true
    ) -> [String] {
        var tags: [String] = []
        let lower = ocrText.lowercased()

        // 1. Guaranteed baseline tags: media type, origin, and creation date
        tags.append(kind == .gif ? "gif" : "screenshot")
        if createdByClaippy {
            tags.append("claippy")
        }
        tags.append(CapturedAsset.dateTagString(for: createdAt))

        // 2. Source app tag
        if let app = sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            let normalizedApp = normalizeTag(app)
            if !normalizedApp.isEmpty {
                tags.append(normalizedApp)
            }
        }

        // 3. Semantic OCR keyword rules
        let rules: [(tag: String, needles: [String])] = [
            ("error", ["error:", "exception", "fatal error", "traceback", "stack trace", "panic:", "failed with", "crash"]),
            ("code", ["func ", "class ", "struct ", "import ", "const ", "return ", "def ", "async ", "=>", "public ", "private "]),
            ("terminal", ["zsh", "bash", "exit code", "$ ", "git ", "npm ", "swift ", "cargo ", "brew ", "docker "]),
            ("git", ["commit ", "pull request", "merge ", "branch", "diff --git", "github.com"]),
            ("url", ["https://", "http://", "localhost:"]),
            ("json", ["\":", "{\n", "[\n", "\"status\"", "\"data\""]),
            ("sql", ["select ", "insert into", "update ", "delete from", "where ", "join "]),
            ("api", ["authorization:", "bearer ", "application/json", "http/1.1", "200 ok", "404 ", "500 ", "endpoint"]),
            ("finance", ["invoice", "receipt", "total", "subtotal", "usd", "$", "billing", "payment"]),
            ("meeting", ["zoom", "google meet", "calendar", "agenda", "action items", "attendees"]),
            ("chat", ["slack", "discord", "messages", "replied", "thread", "direct message"]),
            ("email", ["subject:", "inbox", "reply all", "unsubscribe", "sent from"]),
            ("design", ["figma", "padding", "opacity", "color", "font", "border-radius", "px"]),
            ("settings", ["preferences", "privacy & security", "system settings", "permissions"]),
            ("docs", ["documentation", "readme", "changelog", "guide", "overview"]),
        ]

        for rule in rules {
            if rule.needles.contains(where: { lower.contains($0) }) {
                tags.append(rule.tag)
            }
        }

        // 4. Visual scene tags from Apple Vision VNClassifyImageRequest
        for label in visualLabels {
            let normalized = normalizeTag(label)
            if !normalized.isEmpty && !ignoredVisualLabels.contains(normalized) {
                tags.append(normalized)
            }
        }

        // Preserve order while deduplicating, capped at 12 concise tags
        var seen: Set<String> = []
        return Array(tags.filter { seen.insert($0).inserted }.prefix(12))
    }

    /// Produces a readable default label from OCR text or timestamp.
    public static func suggestDefaultLabel(
        from ocrText: String,
        sourceAppName: String?,
        kind: CaptureMediaKind,
        date: Date = Date()
    ) -> String {
        let firstLine = ocrText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.count >= 4 }

        if let firstLine {
            let truncated = firstLine.count > 56 ? String(firstLine.prefix(56)) + "…" : firstLine
            return truncated
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, HH:mm"
        let prefix = kind == .gif ? "GIF" : "Screenshot"
        if let app = sourceAppName, !app.isEmpty {
            return "\(prefix) (\(app)) · \(formatter.string(from: date))"
        }
        return "\(prefix) · \(formatter.string(from: date))"
    }

    private static func normalizeTag(_ raw: String) -> String {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "_", with: "-")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return cleaned.unicodeScalars
            .filter { allowed.contains($0) }
            .map(String.init)
            .joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

/// Applies macOS Finder tags and Spotlight creation comments to captured PNG/GIF files.
public enum CaptureFileMetadata {
    private static let finderCommentAttr = "com.apple.metadata:kMDItemFinderComment"

    public static func apply(
        to fileURL: URL,
        tags: [String],
        createdAt: Date,
        kind: CaptureMediaKind,
        sourceAppName: String?,
        createdByClaippy: Bool = true
    ) {
        let cleanTags = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if !cleanTags.isEmpty {
            let nsURL = fileURL as NSURL
            try? nsURL.setResourceValue(cleanTags, forKey: .tagNamesKey)
        }

        // Write creation timestamp & tags to Finder Comment xattr so Spotlight & Finder Get Info display it.
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let kindLabel = kind == .gif ? "GIF" : "Screenshot"
        let origin = createdByClaippy ? "cl(AI)ppy" : "macOS"
        var comment = "Created with \(origin) (\(kindLabel)) on \(formatter.string(from: createdAt))"
        if let sourceAppName, !sourceAppName.isEmpty {
            comment += " from \(sourceAppName)"
        }
        if !cleanTags.isEmpty {
            comment += " · " + cleanTags.map { "#\($0)" }.joined(separator: " ")
        }

        if let plistData = try? PropertyListSerialization.data(
            fromPropertyList: comment,
            format: .binary,
            options: 0
        ) {
            plistData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                _ = setxattr(fileURL.path, finderCommentAttr, base, plistData.count, 0, 0)
            }
        }
    }

    public static func readFinderTags(at fileURL: URL) -> [String] {
        var value: AnyObject?
        try? (fileURL as NSURL).getResourceValue(&value, forKey: .tagNamesKey)
        return (value as? [String]) ?? []
    }
}
