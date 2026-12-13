import Foundation

public enum StitchSeparator: String, CaseIterable, Identifiable, Sendable {
    case newline = "Newlines"
    case blankLine = "Blank Line"
    case markdownBullets = "Bullets"
    case comma = "Commas"
    case codeBlock = "Code Block"

    public var id: String { rawValue }
}

public enum ClipboardStitcher {
    public static func stitch(_ items: [ClipboardItem], separator: StitchSeparator) -> String {
        let texts = items.compactMap { extractText(from: $0) }
        guard !texts.isEmpty else { return "" }

        switch separator {
        case .newline:
            return texts.joined(separator: "\n")
        case .blankLine:
            return texts.joined(separator: "\n\n")
        case .markdownBullets:
            return texts
                .map { "- \($0.trimmingCharacters(in: .whitespacesAndNewlines))" }
                .joined(separator: "\n")
        case .comma:
            return texts
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .joined(separator: ", ")
        case .codeBlock:
            return "```\n\(texts.joined(separator: "\n"))\n```"
        }
    }

    private static func extractText(from item: ClipboardItem) -> String? {
        switch item.content {
        case .text(let string):
            return string
        case .files(let urls):
            guard !urls.isEmpty else { return nil }
            return urls.map(\.path).joined(separator: "\n")
        case .image(let payload):
            return "[Image \(payload.formattedDimensions)]"
        }
    }
}
