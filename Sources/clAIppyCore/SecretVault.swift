import Foundation
import Security

public struct VaultSecretSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let name: String
    public let maskedPreview: String
    public let note: String?
    public let updatedAt: Date

    public var id: String { name }

    public init(name: String, maskedPreview: String, note: String?, updatedAt: Date) {
        self.name = name
        self.maskedPreview = maskedPreview
        self.note = note
        self.updatedAt = updatedAt
    }
}

public struct VaultSecretEntry: Codable, Equatable, Sendable {
    public let name: String
    public let value: String
    public let note: String?
    public let updatedAt: Date

    public init(name: String, value: String, note: String?, updatedAt: Date) {
        self.name = name
        self.value = value
        self.note = note
        self.updatedAt = updatedAt
    }

    public var summary: VaultSecretSummary {
        VaultSecretSummary(
            name: name,
            maskedPreview: SecretVaultManager.maskValue(value),
            note: note,
            updatedAt: updatedAt
        )
    }
}

public enum SecretVaultError: LocalizedError, Equatable, Sendable {
    case invalidName
    case emptyValue
    case keychainFailure(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .invalidName:
            return "Secret name must not be empty."
        case .emptyValue:
            return "Secret value must not be empty."
        case .keychainFailure(let status):
            return "Keychain error (OSStatus \(status))."
        }
    }
}

public protocol SecretVaultStore: AnyObject {
    func loadAllEntries() throws -> [VaultSecretEntry]
    func loadEntry(named name: String) throws -> VaultSecretEntry?
    func saveEntry(_ entry: VaultSecretEntry) throws
    func deleteEntry(named name: String) throws
}

/// macOS Keychain-backed secret storage (`kSecClassGenericPassword`).
public final class KeychainSecretVaultStore: SecretVaultStore {
    private struct StoredPayload: Codable {
        let value: String
        let note: String?
        let updatedAt: Date
    }

    private let service: String

    public init(service: String = "com.yevvinogradov.claippy.vault") {
        self.service = service
    }

    public func loadAllEntries() throws -> [VaultSecretEntry] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess else {
            throw SecretVaultError.keychainFailure(status)
        }

        guard let items = result as? [[String: Any]] else {
            return []
        }

        return items.compactMap { decodeEntry(from: $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func loadEntry(named name: String) throws -> VaultSecretEntry? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecretVaultError.keychainFailure(status)
        }
        guard let item = result as? [String: Any] else {
            return nil
        }
        return decodeEntry(from: item)
    }

    public func saveEntry(_ entry: VaultSecretEntry) throws {
        let payload = StoredPayload(value: entry.value, note: entry.note, updatedAt: entry.updatedAt)
        let data = try JSONEncoder().encode(payload)

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: entry.name
        ]

        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrLabel as String: entry.note ?? entry.name
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw SecretVaultError.keychainFailure(updateStatus)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrLabel as String] = entry.note ?? entry.name
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw SecretVaultError.keychainFailure(addStatus)
        }
    }

    public func deleteEntry(named name: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretVaultError.keychainFailure(status)
        }
    }

    private func decodeEntry(from attrs: [String: Any]) -> VaultSecretEntry? {
        guard let name = attrs[kSecAttrAccount as String] as? String,
              let data = attrs[kSecValueData as String] as? Data else {
            return nil
        }

        if let payload = try? JSONDecoder().decode(StoredPayload.self, from: data) {
            return VaultSecretEntry(
                name: name,
                value: payload.value,
                note: payload.note,
                updatedAt: payload.updatedAt
            )
        }

        // Backward-compatible fallback if stored as raw UTF-8 string
        if let rawValue = String(data: data, encoding: .utf8) {
            return VaultSecretEntry(
                name: name,
                value: rawValue,
                note: nil,
                updatedAt: (attrs[kSecAttrModificationDate as String] as? Date) ?? Date()
            )
        }

        return nil
    }
}

/// Deterministic in-memory store for unit tests.
public final class InMemorySecretVaultStore: SecretVaultStore {
    private var entries: [String: VaultSecretEntry] = [:]

    public init() {}

    public func loadAllEntries() throws -> [VaultSecretEntry] {
        entries.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func loadEntry(named name: String) throws -> VaultSecretEntry? {
        entries[name]
    }

    public func saveEntry(_ entry: VaultSecretEntry) throws {
        entries[entry.name] = entry
    }

    public func deleteEntry(named name: String) throws {
        entries.removeValue(forKey: name)
    }
}

@MainActor
public final class SecretVaultManager: ObservableObject {
    @Published public private(set) var secrets: [VaultSecretSummary] = []
    @Published public private(set) var lastError: String?

    private let store: SecretVaultStore
    private let dateProvider: () -> Date

    public init(
        store: SecretVaultStore = KeychainSecretVaultStore(),
        dateProvider: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.dateProvider = dateProvider
        refresh()
    }

    public func refresh() {
        do {
            let entries = try store.loadAllEntries()
            secrets = entries.map(\.summary)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func get(name: String) throws -> VaultSecretEntry? {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        return try store.loadEntry(named: normalized)
    }

    @discardableResult
    public func set(name: String, value: String, note: String? = nil) throws -> VaultSecretSummary {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw SecretVaultError.invalidName
        }
        guard !value.isEmpty else {
            throw SecretVaultError.emptyValue
        }

        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = VaultSecretEntry(
            name: normalizedName,
            value: value,
            note: trimmedNote?.isEmpty == true ? nil : trimmedNote,
            updatedAt: dateProvider()
        )
        try store.saveEntry(entry)
        refresh()
        return entry.summary
    }

    public func delete(name: String) throws {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else { return }
        try store.deleteEntry(named: normalizedName)
        refresh()
    }

    /// Automatically stores a detected LLM/API key in the encrypted Keychain Vault so it is
    /// immediately available via MCP and local programs. Deduplicates by value and avoids
    /// overwriting existing keys with different values.
    @discardableResult
    public func autoSaveDetectedSecret(from text: String, sourceAppName: String? = nil) -> String? {
        let draft = Self.suggestDraft(from: text)
        let baseName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = draft.value
        guard !baseName.isEmpty, !value.isEmpty else { return nil }

        // If the exact secret value is already stored, reuse its existing Vault name.
        if let allEntries = try? store.loadAllEntries(),
           let existing = allEntries.first(where: { $0.value == value }) {
            return existing.name
        }

        // Choose a non-colliding name if baseName already holds a different key.
        var candidateName = baseName
        var suffix = 2
        while (try? store.loadEntry(named: candidateName)) != nil {
            candidateName = "\(baseName)_\(suffix)"
            suffix += 1
        }

        let note = sourceAppName.map { "Auto-vaulted from \($0)" } ?? "Auto-vaulted from clipboard"
        do {
            _ = try set(name: candidateName, value: value, note: note)
            return candidateName
        } catch {
            return nil
        }
    }

    nonisolated public static func maskValue(_ value: String) -> String {
        if let analyzed = SecretDetector.analyze(value) {
            return ClipboardContent.sanitizeSingleLinePreview(analyzed.redactedText, maxLength: 40)
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 8 {
            return "••••\(trimmed.suffix(4))"
        }
        return "••••"
    }

    /// Suggests a convenient `(name, value)` pair when saving a clipboard snippet to the Vault.
    nonisolated public static func suggestDraft(from text: String) -> (name: String, value: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // If the snippet is a single KEY=VALUE line, extract both cleanly.
        if !trimmed.contains("\n"),
           let eqIndex = trimmed.firstIndex(of: "=") {
            let rawKey = trimmed[..<eqIndex].trimmingCharacters(in: .whitespaces)
            var rawVal = trimmed[trimmed.index(after: eqIndex)...].trimmingCharacters(in: .whitespaces)
            if (rawVal.hasPrefix("\"") && rawVal.hasSuffix("\""))
                || (rawVal.hasPrefix("'") && rawVal.hasSuffix("'")),
               rawVal.count >= 2 {
                rawVal = String(rawVal.dropFirst().dropLast())
            }
            if !rawKey.isEmpty, !rawVal.isEmpty,
               rawKey.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
                return (name: rawKey, value: rawVal)
            }
        }

        if trimmed.hasPrefix("sk-ant-") { return ("ANTHROPIC_API_KEY", trimmed) }
        if trimmed.hasPrefix("sk-or-") { return ("OPENROUTER_API_KEY", trimmed) }
        if trimmed.hasPrefix("sk_live_") || trimmed.hasPrefix("sk_test_") { return ("STRIPE_SECRET_KEY", trimmed) }
        if trimmed.hasPrefix("sk-") { return ("OPENAI_API_KEY", trimmed) }
        if trimmed.hasPrefix("gsk_") { return ("GROQ_API_KEY", trimmed) }
        if trimmed.hasPrefix("xai-") { return ("XAI_API_KEY", trimmed) }
        if trimmed.hasPrefix("pplx-") { return ("PERPLEXITY_API_KEY", trimmed) }
        if trimmed.hasPrefix("r8_") { return ("REPLICATE_API_TOKEN", trimmed) }
        if trimmed.hasPrefix("ghp_") || trimmed.hasPrefix("github_pat_") { return ("GITHUB_TOKEN", trimmed) }
        if trimmed.hasPrefix("AKIA") || trimmed.hasPrefix("ASIA") { return ("AWS_ACCESS_KEY_ID", trimmed) }
        if trimmed.hasPrefix("AIza") { return ("GOOGLE_API_KEY", trimmed) }
        if trimmed.hasPrefix("xox") { return ("SLACK_TOKEN", trimmed) }
        if trimmed.hasPrefix("hf_") { return ("HF_TOKEN", trimmed) }
        if trimmed.hasPrefix("eyJ") { return ("AUTH_JWT", trimmed) }

        return ("API_SECRET", trimmed)
    }
}
