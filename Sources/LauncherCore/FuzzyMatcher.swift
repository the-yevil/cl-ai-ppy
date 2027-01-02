import Foundation

public struct FuzzyMatchResult: Equatable, Sendable {
    public let score: Double
    public let matchedOffsets: [Int]

    public init(score: Double, matchedOffsets: [Int]) {
        self.score = score
        self.matchedOffsets = matchedOffsets
    }
}

/// Deterministic, fast fuzzy subsequence matcher with prefix, word-boundary, camelCase,
/// and contiguous-run bonuses.
public enum FuzzyMatcher {
    public static func match(query: String, against target: String) -> FuzzyMatchResult? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            return FuzzyMatchResult(score: 0, matchedOffsets: [])
        }
        guard !target.isEmpty else { return nil }

        let queryChars = foldedCharacters(trimmedQuery)
        let rawTargetChars = Array(target)
        let targetChars = rawTargetChars.map(foldCharacter)

        guard queryChars.count <= targetChars.count else { return nil }

        // Exact folded match
        if queryChars == targetChars {
            return FuzzyMatchResult(score: 1000, matchedOffsets: Array(0..<targetChars.count))
        }

        // Exact prefix match
        if targetChars.starts(with: queryChars) {
            let compactness = max(0, 40.0 - Double(targetChars.count - queryChars.count) * 1.5)
            return FuzzyMatchResult(
                score: 850 + compactness,
                matchedOffsets: Array(0..<queryChars.count)
            )
        }

        // Contiguous substring match
        if let subRange = findContiguousSubsequence(queryChars, in: targetChars) {
            let boundaryBonus: Double = isWordBoundary(at: subRange.lowerBound, in: rawTargetChars) ? 140 : 0
            let positionPenalty = Double(subRange.lowerBound) * 2.0
            let lengthPenalty = Double(targetChars.count - queryChars.count) * 0.75
            let score = 620 + boundaryBonus - positionPenalty - lengthPenalty
            return FuzzyMatchResult(
                score: max(1, score),
                matchedOffsets: Array(subRange)
            )
        }

        // Greedy boundary-preferring subsequence match
        var offsets: [Int] = []
        offsets.reserveCapacity(queryChars.count)

        var searchStart = 0
        for qChar in queryChars {
            var chosenIndex: Int?
            var fallbackIndex: Int?

            for idx in searchStart..<targetChars.count {
                if targetChars[idx] == qChar {
                    if fallbackIndex == nil {
                        fallbackIndex = idx
                    }
                    if isWordBoundary(at: idx, in: rawTargetChars)
                        || (offsets.last.map { $0 + 1 == idx } ?? false)
                    {
                        chosenIndex = idx
                        break
                    }
                }
            }

            guard let matchIndex = chosenIndex ?? fallbackIndex else {
                return nil
            }
            offsets.append(matchIndex)
            searchStart = matchIndex + 1
        }

        var score: Double = 260
        for (i, offset) in offsets.enumerated() {
            if offset == 0 {
                score += 45
            } else if isWordBoundary(at: offset, in: rawTargetChars) {
                score += 36
            }
            if i > 0 {
                let gap = offset - offsets[i - 1] - 1
                if gap == 0 {
                    score += 28
                } else {
                    score -= min(24, Double(gap) * 2.2)
                }
            }
        }

        score -= Double(offsets.first ?? 0) * 1.5
        score -= Double(targetChars.count - queryChars.count) * 0.8

        return FuzzyMatchResult(score: max(1, score), matchedOffsets: offsets)
    }

    /// Evaluates title, subtitle, and keywords and returns the strongest match.
    public static func bestScore(
        query: String,
        title: String,
        subtitle: String? = nil,
        keywords: [String] = []
    ) -> (score: Double, titleOffsets: [Int])? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (0, [])
        }

        var best: (score: Double, titleOffsets: [Int])?

        if let titleMatch = match(query: trimmed, against: title) {
            best = (titleMatch.score, titleMatch.matchedOffsets)
        }

        if let subtitle, let subMatch = match(query: trimmed, against: subtitle) {
            let weighted = subMatch.score * 0.65
            if best == nil || weighted > best!.score {
                best = (weighted, [])
            }
        }

        for keyword in keywords {
            if let kwMatch = match(query: trimmed, against: keyword) {
                let weighted = kwMatch.score * 0.78
                if best == nil || weighted > best!.score {
                    best = (weighted, [])
                }
            }
        }

        // Also support multi-token space-separated queries matching across title + keywords.
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.count >= 2 {
            let haystack = ([title, subtitle ?? ""] + keywords).joined(separator: " ")
            var tokenScoreSum: Double = 0
            var allMatched = true
            var combinedTitleOffsets: [Int] = []

            for token in tokens {
                if let m = match(query: token, against: title) {
                    tokenScoreSum += m.score
                    combinedTitleOffsets.append(contentsOf: m.matchedOffsets)
                } else if let m = match(query: token, against: haystack) {
                    tokenScoreSum += m.score * 0.72
                } else {
                    allMatched = false
                    break
                }
            }

            if allMatched {
                let avg = tokenScoreSum / Double(tokens.count)
                let uniqueOffsets = Array(Set(combinedTitleOffsets)).sorted()
                if best == nil || avg > best!.score {
                    best = (avg, uniqueOffsets)
                }
            }
        }

        return best
    }

    // MARK: - Helpers

    private static func foldedCharacters(_ text: String) -> [Character] {
        Array(text).map(foldCharacter)
    }

    private static func foldCharacter(_ ch: Character) -> Character {
        let folded = String(ch).folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .current
        )
        return folded.first ?? ch
    }

    private static func findContiguousSubsequence(
        _ needle: [Character],
        in haystack: [Character]
    ) -> Range<Int>? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        let lastStart = haystack.count - needle.count
        for start in 0...lastStart {
            var matched = true
            for offset in 0..<needle.count where haystack[start + offset] != needle[offset] {
                matched = false
                break
            }
            if matched {
                return start..<(start + needle.count)
            }
        }
        return nil
    }

    private static func isWordBoundary(at index: Int, in chars: [Character]) -> Bool {
        if index == 0 { return true }
        let prev = chars[index - 1]
        let curr = chars[index]
        if prev.isWhitespace || prev == "-" || prev == "_" || prev == "." || prev == "/" || prev == "(" {
            return true
        }
        if prev.isLowercase && curr.isUppercase {
            return true
        }
        return false
    }
}
