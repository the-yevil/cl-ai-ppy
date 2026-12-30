import Foundation

public struct FrecencyEntry: Codable, Equatable, Sendable {
    public var useCount: Int
    public var lastUsedAt: Date

    public init(useCount: Int, lastUsedAt: Date) {
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
    }
}

/// Tracks command usage frequency and recency so habitual items float to the top.
@MainActor
public final class FrecencyStore {
    private static let halfLifeSeconds: TimeInterval = 7 * 24 * 60 * 60 // 7 days

    private var entries: [String: FrecencyEntry] = [:]
    private let fileURL: URL?
    private let dateProvider: () -> Date

    public init(
        fileURL: URL? = FrecencyStore.defaultFileURL(),
        dateProvider: @escaping () -> Date = Date.init
    ) {
        self.fileURL = fileURL
        self.dateProvider = dateProvider
        load()
    }

    public static func defaultFileURL() -> URL? {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return nil
        }
        return appSupport
            .appendingPathComponent("clAIppy", isDirectory: true)
            .appendingPathComponent("frecency.json")
    }

    public func recordUse(commandID: String) {
        let now = dateProvider()
        var entry = entries[commandID] ?? FrecencyEntry(useCount: 0, lastUsedAt: now)
        entry.useCount += 1
        entry.lastUsedAt = now
        entries[commandID] = entry
        save()
    }

    public func entry(for commandID: String) -> FrecencyEntry? {
        entries[commandID]
    }

    /// Returns a bounded score boost in [0, 180] based on usage frequency and exponential recency decay.
    public func boost(for commandID: String, at referenceDate: Date? = nil) -> Double {
        guard let entry = entries[commandID], entry.useCount > 0 else { return 0 }
        let now = referenceDate ?? dateProvider()
        let age = max(0, now.timeIntervalSince(entry.lastUsedAt))
        let decay = pow(0.5, age / Self.halfLifeSeconds)
        let freqFactor = log2(Double(entry.useCount) + 1.0)
        return min(180.0, freqFactor * decay * 48.0)
    }

    public func reset() {
        entries.removeAll()
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    // MARK: - Persistence

    private func load() {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([String: FrecencyEntry].self, from: data) {
            entries = decoded
        }
    }

    private func save() {
        guard let fileURL else { return }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
