import Foundation
import LauncherCore

public struct CommitmentEvaluation: Equatable, Sendable {
    public let passesGate: Bool
    public let isExplicitHighPriority: Bool
    public let looksLikeCompletion: Bool
    public let inferredOwner: TodoOwner
    public let detectedDueDate: Date?
    public let detectedDueHint: String?
    public let score: Double

    public init(
        passesGate: Bool,
        isExplicitHighPriority: Bool = false,
        looksLikeCompletion: Bool = false,
        inferredOwner: TodoOwner = .me,
        detectedDueDate: Date? = nil,
        detectedDueHint: String? = nil,
        score: Double = 0
    ) {
        self.passesGate = passesGate
        self.isExplicitHighPriority = isExplicitHighPriority
        self.looksLikeCompletion = looksLikeCompletion
        self.inferredOwner = inferredOwner
        self.detectedDueDate = detectedDueDate
        self.detectedDueHint = detectedDueHint
        self.score = score
    }

    public static let rejected = CommitmentEvaluation(passesGate: false)
}

/// Sub-millisecond Stage 1 pre-filter + workplace deadline normalizer (`EOD`, `EOW`, `tonight`, `in 20m`,
/// plus Apple `NSDataDetector`). Drops ~95% of idle chatter and 100% of detected secrets before any LLM runs.
public enum CommitmentGate {
    private static let explicitCues: [String] = [
        "remind me", "remember to", "don't forget", "dont forget",
        "note to self", "action item", "todo:", "to-do:", "task:",
        "follow up", "follow-up",
    ]

    private static let firstPersonCommitments: [String] = [
        "i'll ", "i will ", "let me ", "i need to ", "we need to ", "need to ",
        "i have to ", "gotta ", "i should ", "we should ", "make sure to ",
        "i can send", "i'll send", "i'll check", "i'll fix", "i'll review",
        "i'll patch", "i'll ping", "i'll update", "on my list", "will send ",
    ]

    private static let waitingOnCues: [String] = [
        "waiting on ", "waiting for ", "can you send", "could you send",
        "can you review", "could you review", "please send ", "please share ",
        "he'll send", "she'll send", "they'll send", "he will ", "she will ",
        "they will ", "promised to ", "owes me ", "blocked on ",
    ]

    private static let completionCues: [String] = [
        "just sent ", "just merged ", "just fixed ", "just shipped ",
        "just finished ", "all done with ", "completed ", "pushed the fix",
        "marked as done", "wrapped up ",
    ]

    private static let imperativeStarts: [String] = [
        "send ", "email ", "call ", "ping ", "reply ", "fix ", "review ",
        "schedule ", "book ", "buy ", "pay ", "submit ", "deploy ", "prepare ",
    ]

    private static let inOffsetRegex = try! NSRegularExpression(
        pattern: #"\bin\s+(\d{1,3})\s*(m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|day|days)\b"#,
        options: .caseInsensitive
    )

    private static let eodRegex = try! NSRegularExpression(
        pattern: #"\b(?:by\s+)?(?:eod|end of (?:the )?day|cob|close of business)\b"#,
        options: .caseInsensitive
    )

    private static let eowRegex = try! NSRegularExpression(
        pattern: #"\b(?:by\s+)?(?:eow|end of (?:the )?week)\b"#,
        options: .caseInsensitive
    )

    private static let relativeNamedRegexes: [(regex: NSRegularExpression, dayOffset: Int, hour: Int, minute: Int)] = [
        (try! NSRegularExpression(pattern: #"\btonight\b|\bthis evening\b"#, options: .caseInsensitive), 0, 20, 0),
        (try! NSRegularExpression(pattern: #"\bthis afternoon\b"#, options: .caseInsensitive), 0, 15, 0),
        (try! NSRegularExpression(pattern: #"\btomorrow morning\b"#, options: .caseInsensitive), 1, 9, 0),
        (try! NSRegularExpression(pattern: #"\btomorrow afternoon\b"#, options: .caseInsensitive), 1, 14, 0),
        (try! NSRegularExpression(pattern: #"\btomorrow (?:evening|night)\b"#, options: .caseInsensitive), 1, 19, 0),
        (try! NSRegularExpression(pattern: #"\btomorrow\b"#, options: .caseInsensitive), 1, 9, 30),
    ]

    public static func evaluate(
        _ rawText: String,
        secretFilter: (any AmbientSecretFiltering)? = nil,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> CommitmentEvaluation {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6, trimmed.count <= 4000 else {
            return .rejected
        }

        // Hard privacy drop: never let credentials/tokens pass Stage 1.
        if secretFilter?.containsSecret(trimmed) == true {
            return .rejected
        }

        let lower = trimmed.lowercased()

        let hasExplicit = explicitCues.contains { lower.contains($0) }
        let hasFirstPerson = firstPersonCommitments.contains { lower.contains($0) }
        let hasWaitingOn = waitingOnCues.contains { lower.contains($0) }
        let hasCompletion = completionCues.contains { lower.contains($0) }
        let hasImperativeStart = imperativeStarts.contains { lower.hasPrefix($0) }
        let parsedDue = parseDeadline(in: trimmed, referenceDate: referenceDate, calendar: calendar)

        var score = 0.0
        if hasExplicit { score += 0.65 }
        if hasFirstPerson { score += 0.45 }
        if hasWaitingOn { score += 0.45 }
        if hasCompletion { score += 0.45 }
        if hasImperativeStart { score += 0.35 }
        if parsedDue != nil { score += 0.35 }

        // Require at least an action/commitment/completion cue (a bare date with zero action words doesn't pass).
        let hasActionSignal = hasExplicit || hasFirstPerson || hasWaitingOn || hasCompletion || hasImperativeStart
        guard hasActionSignal, score >= 0.35 else {
            return .rejected
        }

        let owner: TodoOwner = (hasWaitingOn && !hasFirstPerson && !hasExplicit) ? .waitingOn : .me

        return CommitmentEvaluation(
            passesGate: true,
            isExplicitHighPriority: hasExplicit,
            looksLikeCompletion: hasCompletion,
            inferredOwner: owner,
            detectedDueDate: parsedDue?.date,
            detectedDueHint: parsedDue?.hint,
            score: min(1.0, score)
        )
    }

    /// Parses workplace shorthand (`EOD`, `EOW`, `tonight`, `in 20m`) first, then falls back to `NSDataDetector`.
    public static func parseDeadline(
        in text: String,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (date: Date, hint: String)? {
        let nsRange = NSRange(text.startIndex..., in: text)

        // 1. "in X minutes/hours/days"
        if let m = inOffsetRegex.firstMatch(in: text, range: nsRange),
           let numRange = Range(m.range(at: 1), in: text),
           let unitRange = Range(m.range(at: 2), in: text),
           let fullRange = Range(m.range(at: 0), in: text),
           let value = Int(text[numRange]), value > 0 {
            let unit = text[unitRange].lowercased()
            let seconds: TimeInterval
            if unit.hasPrefix("m") {
                seconds = TimeInterval(value * 60)
            } else if unit.hasPrefix("h") {
                seconds = TimeInterval(value * 3600)
            } else {
                seconds = TimeInterval(value * 86400)
            }
            return (referenceDate.addingTimeInterval(seconds), String(text[fullRange]))
        }

        // 2. "by EOD" / "end of day" / "COB" -> 17:00 today (or tomorrow if already past 17:00)
        if let m = eodRegex.firstMatch(in: text, range: nsRange),
           let fullRange = Range(m.range(at: 0), in: text) {
            var target = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: referenceDate) ?? referenceDate
            if target <= referenceDate {
                target = calendar.date(byAdding: .day, value: 1, to: target) ?? target
            }
            return (target, String(text[fullRange]))
        }

        // 3. "by EOW" / "end of week" -> upcoming Friday 17:00
        if let m = eowRegex.firstMatch(in: text, range: nsRange),
           let fullRange = Range(m.range(at: 0), in: text) {
            let weekday = calendar.component(.weekday, from: referenceDate) // 1 = Sun ... 6 = Fri
            var daysUntilFriday = (6 - weekday + 7) % 7
            var target = calendar.date(byAdding: .day, value: daysUntilFriday, to: referenceDate) ?? referenceDate
            target = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: target) ?? target
            if target <= referenceDate {
                daysUntilFriday = 7
                target = calendar.date(byAdding: .day, value: daysUntilFriday, to: target) ?? target
            }
            return (target, String(text[fullRange]))
        }

        // 4. Apple NSDataDetector for explicit times/dates ("tomorrow at 3pm", "next Tuesday", "Jan 15 at 2:00pm")
        // Checked before generic "tomorrow" so "tomorrow at 3pm" preserves 15:00 instead of defaulting to 09:30!
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            let matches = detector.matches(in: text, options: [], range: nsRange)
            for match in matches {
                if let date = match.date,
                   date > referenceDate.addingTimeInterval(-300),
                   let matchedRange = Range(match.range, in: text) {
                    let matchedPhrase = String(text[matchedRange])
                    // If user only wrote bare "tomorrow" without an explicit time, let our named rule pick a clean 9:30am
                    if matchedPhrase.lowercased().trimmingCharacters(in: .whitespaces) == "tomorrow" {
                        break
                    }
                    return (date, matchedPhrase)
                }
            }
        }

        // 5. Named relative phrases ("tonight", "this afternoon", "tomorrow morning", bare "tomorrow")
        for rule in relativeNamedRegexes {
            if let m = rule.regex.firstMatch(in: text, range: nsRange),
               let fullRange = Range(m.range(at: 0), in: text) {
                let shifted = calendar.date(byAdding: .day, value: rule.dayOffset, to: referenceDate) ?? referenceDate
                var target = calendar.date(bySettingHour: rule.hour, minute: rule.minute, second: 0, of: shifted) ?? shifted
                if rule.dayOffset == 0 && target <= referenceDate {
                    target = referenceDate.addingTimeInterval(3600)
                }
                return (target, String(text[fullRange]))
            }
        }

        return nil
    }

    public static func stripWakePhrase(_ text: String) -> (matched: Bool, stripped: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let wakePrefixes = [
            "hey claippy", "ok claippy", "claippy",
            "note to self", "remind me to", "remind me",
            "action item", "new todo", "add todo",
        ]
        for prefix in wakePrefixes {
            if let range = lower.range(of: prefix) {
                let afterIndex = trimmed.index(trimmed.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.upperBound))
                let remainder = trimmed[afterIndex...]
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",:-")))
                if !remainder.isEmpty {
                    return (true, remainder)
                }
            }
        }
        return (false, trimmed)
    }
}
