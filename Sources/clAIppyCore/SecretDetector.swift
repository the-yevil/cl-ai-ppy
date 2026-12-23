import Foundation

public enum SecretKind: String, Equatable, Hashable, Sendable {
    case apiKey = "API Key"
    case jwt = "JWT"
    case privateKey = "Private Key"
    case authHeader = "Auth Token"
    case envSecret = "Secret"
}

public struct SecretInfo: Equatable, Hashable, Sendable {
    public let kindLabel: String
    public let matchCount: Int
    public let redactedText: String
    public let expiresAt: Date?
    public let vaultedName: String?

    public init(
        kindLabel: String,
        matchCount: Int,
        redactedText: String,
        expiresAt: Date?,
        vaultedName: String? = nil
    ) {
        self.kindLabel = kindLabel
        self.matchCount = matchCount
        self.redactedText = redactedText
        self.expiresAt = expiresAt
        self.vaultedName = vaultedName
    }

    public func keepingIndefinitely() -> SecretInfo {
        SecretInfo(
            kindLabel: kindLabel,
            matchCount: matchCount,
            redactedText: redactedText,
            expiresAt: nil,
            vaultedName: vaultedName
        )
    }

    public func withVaultedName(_ name: String?) -> SecretInfo {
        SecretInfo(
            kindLabel: kindLabel,
            matchCount: matchCount,
            redactedText: redactedText,
            expiresAt: expiresAt,
            vaultedName: name
        )
    }

    public func isExpired(at date: Date) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= date
    }

    public func remainingSeconds(at date: Date) -> Int? {
        guard let expiresAt else { return nil }
        return max(0, Int(ceil(expiresAt.timeIntervalSince(date))))
    }
}

public enum SecretDetector {
    private struct PatternRule {
        let kind: SecretKind
        let regex: NSRegularExpression
        /// Capture group index containing the secret value to redact (0 = whole match).
        let secretGroup: Int
        /// Optional prefix length inside the secret value to preserve (e.g., "sk-").
        let keepPrefix: Int
        let replacementOverride: String?
    }

    private struct RawMatch {
        let kind: SecretKind
        let range: NSRange
        let replacement: String
    }

    private static let rules: [PatternRule] = {
        func compile(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
            // Patterns are compile-time verified constants.
            try! NSRegularExpression(pattern: pattern, options: options)
        }

        return [
            // Private key PEM blocks
            PatternRule(
                kind: .privateKey,
                regex: compile("-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"),
                secretGroup: 0,
                keepPrefix: 0,
                replacementOverride: "[REDACTED PRIVATE KEY]"
            ),
            // JSON Web Tokens (header.payload.signature)
            PatternRule(
                kind: .jwt,
                regex: compile("\\beyJ[A-Za-z0-9_-]{10,}\\.eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\b"),
                secretGroup: 0,
                keepPrefix: 0,
                replacementOverride: nil
            ),
            // Authorization: Bearer / Basic <token>
            PatternRule(
                kind: .authHeader,
                regex: compile("(?i)\\b(?:Bearer|Basic)\\s+([A-Za-z0-9._~+/=-]{16,})"),
                secretGroup: 1,
                keepPrefix: 0,
                replacementOverride: nil
            ),
            // OpenAI / Anthropic / OpenRouter / Stripe secret keys
            PatternRule(
                kind: .apiKey,
                regex: compile("\\b(?:sk-(?:proj-|ant-|or-v1-)?|sk_(?:live|test)_|rk_(?:live|test)_)[A-Za-z0-9_-]{16,}\\b"),
                secretGroup: 0,
                keepPrefix: 3,
                replacementOverride: nil
            ),
            // Groq / xAI / Perplexity / Replicate LLM API keys
            PatternRule(
                kind: .apiKey,
                regex: compile("\\b(?:gsk_|xai-|pplx-|r8_)[A-Za-z0-9_-]{20,}\\b"),
                secretGroup: 0,
                keepPrefix: 4,
                replacementOverride: nil
            ),
            // GitHub personal access tokens
            PatternRule(
                kind: .apiKey,
                regex: compile("\\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\\b"),
                secretGroup: 0,
                keepPrefix: 4,
                replacementOverride: nil
            ),
            // AWS Access Key IDs
            PatternRule(
                kind: .apiKey,
                regex: compile("\\b(?:AKIA|ASIA)[0-9A-Z]{16}\\b"),
                secretGroup: 0,
                keepPrefix: 4,
                replacementOverride: nil
            ),
            // Google API Keys
            PatternRule(
                kind: .apiKey,
                regex: compile("\\bAIza[0-9A-Za-z_-]{35}\\b"),
                secretGroup: 0,
                keepPrefix: 4,
                replacementOverride: nil
            ),
            // Slack tokens
            PatternRule(
                kind: .apiKey,
                regex: compile("\\bxox[baprs]-[0-9A-Za-z-]{10,}\\b"),
                secretGroup: 0,
                keepPrefix: 5,
                replacementOverride: nil
            ),
            // HuggingFace tokens
            PatternRule(
                kind: .apiKey,
                regex: compile("\\bhf_[A-Za-z0-9]{20,}\\b"),
                secretGroup: 0,
                keepPrefix: 3,
                replacementOverride: nil
            ),
            // .env / config assignments like API_KEY=..., DB_PASSWORD: "..."
            PatternRule(
                kind: .envSecret,
                regex: compile("(?im)\\b[A-Z0-9_]*(?:SECRET|TOKEN|API_KEY|APIKEY|PASSWORD|PASSWD|PRIVATE_KEY|ACCESS_KEY|AUTH_KEY)[A-Z0-9_]*\\s*[=:]\\s*['\"]?([^\\s'\"\\r\\n,;]{8,})['\"]?"),
                secretGroup: 1,
                keepPrefix: 0,
                replacementOverride: nil
            )
        ]
    }()

    public static func analyze(
        _ text: String,
        expirationDate: Date? = nil
    ) -> SecretInfo? {
        guard !text.isEmpty else { return nil }

        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var collected: [RawMatch] = []

        for rule in rules {
            let matches = rule.regex.matches(in: text, options: [], range: fullRange)
            for match in matches {
                guard rule.secretGroup < match.numberOfRanges else { continue }
                let targetRange = match.range(at: rule.secretGroup)
                guard targetRange.location != NSNotFound, targetRange.length > 0 else { continue }

                // Skip overlaps with higher-priority matches already collected.
                let overlaps = collected.contains { existing in
                    NSIntersectionRange(existing.range, targetRange).length > 0
                }
                guard !overlaps else { continue }

                let rawSecret = nsText.substring(with: targetRange)
                // Avoid re-flagging already redacted tokens.
                guard !rawSecret.contains("••••") && !rawSecret.contains("[REDACTED") else { continue }

                let replacement = rule.replacementOverride ?? maskSecret(rawSecret, keepPrefix: rule.keepPrefix)
                collected.append(RawMatch(kind: rule.kind, range: targetRange, replacement: replacement))
            }
        }

        guard !collected.isEmpty else { return nil }

        // Apply replacements from back to front so NSRanges remain valid.
        let mutable = NSMutableString(string: text)
        for item in collected.sorted(by: { $0.range.location > $1.range.location }) {
            mutable.replaceCharacters(in: item.range, with: item.replacement)
        }

        let uniqueKinds = Set(collected.map(\.kind))
        let kindLabel: String
        if collected.count == 1, let only = collected.first {
            kindLabel = only.kind.rawValue
        } else if uniqueKinds.count == 1, let onlyKind = uniqueKinds.first {
            kindLabel = "\(collected.count) \(onlyKind.rawValue)s"
        } else {
            kindLabel = "\(collected.count) Secrets"
        }

        return SecretInfo(
            kindLabel: kindLabel,
            matchCount: collected.count,
            redactedText: mutable as String,
            expiresAt: expirationDate
        )
    }

    private static func maskSecret(_ secret: String, keepPrefix: Int) -> String {
        let suffixCount = secret.count >= 8 ? 4 : 0
        let prefix = keepPrefix > 0 && secret.count > keepPrefix + suffixCount
            ? String(secret.prefix(keepPrefix))
            : ""
        let suffix = suffixCount > 0 ? String(secret.suffix(suffixCount)) : ""
        return "\(prefix)••••\(suffix)"
    }
}
