import Foundation

public struct ClipboardContextMetadata: Equatable, Sendable {
    public let contentKinds: [String]
    public let detectedURLs: [String]
    public let lineCount: Int
    public let charCount: Int

    public init(
        contentKinds: [String],
        detectedURLs: [String],
        lineCount: Int,
        charCount: Int
    ) {
        self.contentKinds = contentKinds
        self.detectedURLs = detectedURLs
        self.lineCount = lineCount
        self.charCount = charCount
    }
}

/// Classifies clipboard items and ranks relevance so AI agents consuming cl(AI)ppy via MCP
/// receive high-signal structured clipboard context instead of raw unranked history.
public enum ClipboardContextAnalyzer {
    private static let urlRegex = try? NSRegularExpression(
        pattern: #"https?://[^\s<>\"'`\)\]]+"#,
        options: [.caseInsensitive]
    )
    private static let emailRegex = try? NSRegularExpression(
        pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#,
        options: [.caseInsensitive]
    )

    public static func analyze(_ item: ClipboardItem) -> ClipboardContextMetadata {
        switch item.content {
        case .image:
            return ClipboardContextMetadata(
                contentKinds: ["image"],
                detectedURLs: [],
                lineCount: 0,
                charCount: 0
            )

        case .files(let urls):
            var kinds = ["files"]
            let exts = Set(urls.map { $0.pathExtension.lowercased() }.filter { !$0.isEmpty })
            if exts.contains("gif") { kinds.append("gif") }
            if exts.contains("png") || exts.contains("jpg") || exts.contains("jpeg") || exts.contains("webp") {
                kinds.append("screenshot")
            }
            if exts.contains("swift") || exts.contains("ts") || exts.contains("py") || exts.contains("rs") || exts.contains("go") {
                kinds.append("code")
            }
            return ClipboardContextMetadata(
                contentKinds: kinds,
                detectedURLs: [],
                lineCount: urls.count,
                charCount: urls.map(\.path.count).reduce(0, +)
            )

        case .text(let rawText):
            let text = item.secretInfo?.redactedText ?? rawText
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            let lineCount = max(1, text.components(separatedBy: .newlines).count)
            let charCount = text.count

            var kinds: [String] = []
            if item.isSecret {
                kinds.append("secret")
            }

            let urls = extractURLs(from: item.isSecret ? "" : trimmed)
            if !urls.isEmpty {
                kinds.append("url")
            }

            if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
                if let data = trimmed.data(using: .utf8),
                   (try? JSONSerialization.jsonObject(with: data)) != nil {
                    kinds.append("json")
                }
            }

            let errorNeedles = ["error:", "exception", "traceback", "stack trace", "fatal error", "panic:", "econnrefused", "failed with"]
            if errorNeedles.contains(where: { lower.contains($0) }) {
                kinds.append("error")
            }

            let codeNeedles = ["func ", "class ", "struct ", "import ", "const ", "let ", "return ", "def ", "async ", "=>", "public ", "private "]
            if codeNeedles.contains(where: { lower.contains($0) }) {
                kinds.append("code")
            }

            let terminalNeedles = ["git ", "swift ", "npm ", "cargo ", "docker ", "curl ", "kubectl ", "brew ", "ssh ", "$ "]
            if terminalNeedles.contains(where: { lower.contains($0) }) {
                kinds.append("terminal")
            }

            if trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") {
                let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
                if !firstLine.contains(" ") || firstLine.contains("/Users/") || firstLine.contains("/Applications/") {
                    kinds.append("file_path")
                }
            }

            if !item.isSecret,
               let regex = emailRegex,
               regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil {
                kinds.append("email")
            }

            if item.detectedColor != nil {
                kinds.append("color")
            }

            if trimmed.contains("```") || trimmed.hasPrefix("# ") || trimmed.contains("\n## ") {
                kinds.append("markdown")
            }

            if kinds.isEmpty {
                kinds.append("plain_text")
            }

            return ClipboardContextMetadata(
                contentKinds: kinds,
                detectedURLs: urls,
                lineCount: lineCount,
                charCount: charCount
            )
        }
    }

    public static func extractURLs(from text: String, limit: Int = 5) -> [String] {
        guard !text.isEmpty, let regex = urlRegex else { return [] }
        let nsRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: nsRange)
        var seen: Set<String> = []
        var result: [String] = []
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            let url = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
            if seen.insert(url).inserted {
                result.append(url)
                if result.count >= limit { break }
            }
        }
        return result
    }

    /// Computes a normalized [0, 1+] relevance score combining optional semantic score,
    /// lexical token overlap, metadata kind match, and recency decay.
    public static func relevanceScore(
        for item: ClipboardItem,
        metadata: ClipboardContextMetadata,
        query: String,
        semanticScore: Double?,
        now: Date = Date()
    ) -> Double {
        let ageMinutes = max(0, now.timeIntervalSince(item.copiedAt) / 60.0)
        // Smooth recency factor: 1.0 right now, ~0.5 at 60m, ~0.14 at 6h
        let recency = 1.0 / (1.0 + ageMinutes / 60.0)

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            return recency
        }

        let lowerQuery = trimmedQuery.lowercased()
        let queryTokens = lowerQuery
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }

        var haystackParts: [String] = metadata.contentKinds
        if let app = item.sourceAppName { haystackParts.append(app.lowercased()) }
        if let secretKind = item.secretInfo?.kindLabel { haystackParts.append(secretKind.lowercased()) }
        switch item.content {
        case .text(let s):
            haystackParts.append((item.secretInfo?.redactedText ?? s).lowercased())
        case .files(let urls):
            haystackParts.append(contentsOf: urls.map { $0.path.lowercased() })
        case .image(let payload):
            haystackParts.append("image \(payload.formattedDimensions)".lowercased())
        }
        let haystack = haystackParts.joined(separator: " ")

        var lexicalScore = 0.0
        if haystack.contains(lowerQuery) {
            lexicalScore = 1.0
        } else if !queryTokens.isEmpty {
            let hits = queryTokens.filter { haystack.contains($0) }.count
            lexicalScore = Double(hits) / Double(queryTokens.count)
        }

        let semantic = semanticScore ?? 0.0
        guard lexicalScore > 0 || semantic > 0.15 else {
            return 0.0
        }

        return min(1.5, lexicalScore * 0.60 + semantic * 0.45 + recency * 0.25)
    }
}
