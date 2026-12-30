import CoreGraphics
import Foundation
import Vision

public protocol OCRRecognizing: Sendable {
    func recognizeText(in cgImage: CGImage) async -> String
}

/// On-device Apple Vision OCR + lightweight heuristic auto-tagging for screenshots.
public final class VisionOCRService: OCRRecognizing, Sendable {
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

    /// Generates lightweight semantic tags from OCR text and source app without network calls.
    public static func autoSuggestTags(from ocrText: String, sourceAppName: String?) -> [String] {
        var tags: [String] = []
        let lower = ocrText.lowercased()

        if let app = sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            tags.append(app.lowercased().replacingOccurrences(of: " ", with: "-"))
        }

        let rules: [(tag: String, needles: [String])] = [
            ("error", ["error:", "exception", "fatal error", "traceback", "stack trace", "panic:", "failed with"]),
            ("code", ["func ", "class ", "struct ", "import ", "const ", "return ", "def ", "async ", "=>"]),
            ("terminal", ["zsh", "bash", "exit code", "$ ", "git ", "npm ", "swift ", "cargo "]),
            ("url", ["https://", "http://", "localhost:"]),
            ("json", ["\":", "{\n", "[\n"]),
            ("finance", ["invoice", "receipt", "total", "subtotal", "usd", "$"]),
            ("meeting", ["zoom", "google meet", "calendar", "agenda", "action items"]),
            ("design", ["figma", "padding", "opacity", "color", "font"]),
        ]

        for rule in rules {
            if rule.needles.contains(where: { lower.contains($0) }) {
                tags.append(rule.tag)
            }
        }

        // Preserve order while deduplicating
        var seen: Set<String> = []
        return tags.filter { seen.insert($0).inserted }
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
}
