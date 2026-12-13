import Foundation

public enum DiffMode: String, CaseIterable, Sendable {
    case auto = "Auto"
    case words = "Words"
    case lines = "Lines"
}

public enum DiffSegmentKind: Equatable, Hashable, Sendable {
    case unchanged
    case added
    case removed
}

public struct DiffSegment: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let kind: DiffSegmentKind
    public let text: String

    public init(id: Int, kind: DiffSegmentKind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

public struct DiffResult: Equatable, Sendable {
    public let resolvedMode: DiffMode
    public let segments: [DiffSegment]
    public let addedCount: Int
    public let removedCount: Int

    public var isIdentical: Bool {
        addedCount == 0 && removedCount == 0
    }

    public var unifiedText: String {
        switch resolvedMode {
        case .lines:
            return segments.map { segment in
                switch segment.kind {
                case .unchanged: return "  \(segment.text)"
                case .added: return "+ \(segment.text)"
                case .removed: return "- \(segment.text)"
                }
            }.joined(separator: "\n")
        case .words, .auto:
            return segments.map { segment in
                switch segment.kind {
                case .unchanged: return segment.text
                case .added: return "{+\(segment.text)+}"
                case .removed: return "[-\(segment.text)-]"
                }
            }.joined()
        }
    }
}

public enum ClipboardDiff {
    /// Maximum tokens per side before falling back to line-level or prefix/suffix diffing
    /// so diffing large clipboard blobs remains instant.
    private static let maxDPSize = 400

    public static func diff(older: String, newer: String, mode: DiffMode = .auto) -> DiffResult {
        let effectiveMode: DiffMode
        switch mode {
        case .auto:
            let isMultiline = older.contains("\n") || newer.contains("\n")
            effectiveMode = isMultiline ? .lines : .words
        case .words:
            effectiveMode = .words
        case .lines:
            effectiveMode = .lines
        }

        if older == newer {
            if older.isEmpty {
                return DiffResult(resolvedMode: effectiveMode, segments: [], addedCount: 0, removedCount: 0)
            }
            let segments: [DiffSegment]
            if effectiveMode == .lines {
                segments = splitLines(older).enumerated().map { DiffSegment(id: $0.offset, kind: .unchanged, text: $0.element) }
            } else {
                segments = [DiffSegment(id: 0, kind: .unchanged, text: older)]
            }
            return DiffResult(resolvedMode: effectiveMode, segments: segments, addedCount: 0, removedCount: 0)
        }

        let oldTokens = tokenize(older, mode: effectiveMode)
        let newTokens = tokenize(newer, mode: effectiveMode)

        let rawOps = computeDiff(oldTokens: oldTokens, newTokens: newTokens)
        let merged = mergeAdjacent(rawOps, mode: effectiveMode)

        var added = 0
        var removed = 0
        for segment in merged {
            switch segment.kind {
            case .added:
                if effectiveMode == .lines || !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    added += 1
                }
            case .removed:
                if effectiveMode == .lines || !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    removed += 1
                }
            case .unchanged:
                break
            }
        }

        return DiffResult(
            resolvedMode: effectiveMode,
            segments: merged,
            addedCount: added,
            removedCount: removed
        )
    }

    private static func splitLines(_ text: String) -> [String] {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
    }

    private static func tokenize(_ text: String, mode: DiffMode) -> [String] {
        switch mode {
        case .lines:
            return splitLines(text)
        case .words, .auto:
            return tokenizeWords(text)
        }
    }

    /// Splits text into word, punctuation, and whitespace tokens so inline diffs stay crisp
    /// for URLs, JSON keys, code snippets, and prose.
    private static func tokenizeWords(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        enum CharClass { case word, space, symbol }
        var currentClass: CharClass?

        func classify(_ ch: Character) -> CharClass {
            if ch.isWhitespace { return .space }
            if ch.isLetter || ch.isNumber || ch == "_" { return .word }
            return .symbol
        }

        for ch in text {
            let cls = classify(ch)
            if cls == .symbol {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                tokens.append(String(ch))
                currentClass = nil
            } else if currentClass == cls {
                current.append(ch)
            } else {
                if !current.isEmpty {
                    tokens.append(current)
                }
                current = String(ch)
                currentClass = cls
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func computeDiff(
        oldTokens: [String],
        newTokens: [String]
    ) -> [(DiffSegmentKind, String)] {
        // Trim common prefix and suffix first (fast path + shrinks DP problem dramatically).
        var prefix = 0
        let minCount = min(oldTokens.count, newTokens.count)
        while prefix < minCount && oldTokens[prefix] == newTokens[prefix] {
            prefix += 1
        }

        var suffix = 0
        while suffix < (minCount - prefix)
                && oldTokens[oldTokens.count - 1 - suffix] == newTokens[newTokens.count - 1 - suffix] {
            suffix += 1
        }

        var result: [(DiffSegmentKind, String)] = []
        for i in 0..<prefix {
            result.append((.unchanged, oldTokens[i]))
        }

        let oldMid = Array(oldTokens[prefix..<(oldTokens.count - suffix)])
        let newMid = Array(newTokens[prefix..<(newTokens.count - suffix)])

        if !oldMid.isEmpty || !newMid.isEmpty {
            if oldMid.count <= maxDPSize && newMid.count <= maxDPSize {
                result.append(contentsOf: lcsDiff(oldMid, newMid))
            } else {
                // Graceful O(N) fallback for huge payloads.
                for token in oldMid { result.append((.removed, token)) }
                for token in newMid { result.append((.added, token)) }
            }
        }

        for i in (oldTokens.count - suffix)..<oldTokens.count {
            result.append((.unchanged, oldTokens[i]))
        }

        return result
    }

    private static func lcsDiff(_ a: [String], _ b: [String]) -> [(DiffSegmentKind, String)] {
        let m = a.count
        let n = b.count
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)

        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }

        var ops: [(DiffSegmentKind, String)] = []
        var i = 0
        var j = 0
        while i < m && j < n {
            if a[i] == b[j] {
                ops.append((.unchanged, a[i]))
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                ops.append((.removed, a[i]))
                i += 1
            } else {
                ops.append((.added, b[j]))
                j += 1
            }
        }
        while i < m {
            ops.append((.removed, a[i]))
            i += 1
        }
        while j < n {
            ops.append((.added, b[j]))
            j += 1
        }

        return ops
    }

    private static func mergeAdjacent(
        _ ops: [(DiffSegmentKind, String)],
        mode: DiffMode
    ) -> [DiffSegment] {
        // For line mode, keep each line as its own DiffSegment so UI renders line-by-line cleanly.
        if mode == .lines {
            return ops.enumerated().map { idx, op in
                DiffSegment(id: idx, kind: op.0, text: op.1)
            }
        }

        // For word mode, coalesce consecutive tokens of the same kind into contiguous runs.
        var merged: [DiffSegment] = []
        for (kind, text) in ops {
            if let last = merged.last, last.kind == kind {
                merged[merged.count - 1] = DiffSegment(
                    id: last.id,
                    kind: kind,
                    text: last.text + text
                )
            } else {
                merged.append(DiffSegment(id: merged.count, kind: kind, text: text))
            }
        }
        return merged
    }
}
