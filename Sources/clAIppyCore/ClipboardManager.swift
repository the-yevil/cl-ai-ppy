import AppKit
import Combine
import Foundation

public struct SourceAppInfo: Equatable, Sendable {
    public let name: String?
    public let bundleID: String?

    public init(name: String?, bundleID: String?) {
        self.name = name
        self.bundleID = bundleID
    }
}

public struct IgnoredAppEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let bundleID: String
    public let displayName: String

    public var id: String { bundleID }

    public init(bundleID: String, displayName: String) {
        self.bundleID = bundleID
        self.displayName = displayName
    }

    public static let recommendedPresets: [IgnoredAppEntry] = [
        IgnoredAppEntry(bundleID: "com.1password.1password", displayName: "1Password"),
        IgnoredAppEntry(bundleID: "com.apple.keychainaccess", displayName: "Keychain Access"),
        IgnoredAppEntry(bundleID: "com.apple.Passwords", displayName: "Passwords"),
        IgnoredAppEntry(bundleID: "com.bitwarden.desktop", displayName: "Bitwarden"),
        IgnoredAppEntry(bundleID: "org.keepassxc.keepassxc", displayName: "KeePassXC")
    ]
}

@MainActor
public final class ClipboardManager: ObservableObject {
    public static let defaultImageRetention: RetentionPeriod = .sevenDays
    public static let defaultItemRetention: RetentionPeriod = .thirtyDays

    private static let autoExpireSecretsKey = "com.claippy.autoExpireSecrets"
    private static let autoVaultSecretsKey = "com.claippy.autoVaultSecrets"
    private static let ignoredAppsKey = "com.claippy.ignoredApps"
    private static let persistHistoryKey = "com.claippy.persistHistory"
    private static let imageRetentionDaysKey = "com.claippy.imageRetentionDays"
    private static let itemRetentionDaysKey = "com.claippy.itemRetentionDays"

    @Published public private(set) var history: [ClipboardItem] = []
    @Published public private(set) var isQueueModeEnabled: Bool = false
    @Published public private(set) var queue: [ClipboardItem] = []
    @Published public private(set) var autoExpireSecrets: Bool
    @Published public private(set) var autoVaultSecrets: Bool
    @Published public private(set) var ignoredApps: [IgnoredAppEntry] = []
    @Published public private(set) var persistHistory: Bool
    @Published public private(set) var imageRetention: RetentionPeriod
    @Published public private(set) var itemRetention: RetentionPeriod

    /// Optional handler invoked when a secret is detected and `autoVaultSecrets` is enabled.
    /// Returns the Keychain Vault name under which the secret was stored.
    public var onSecretDetected: (@MainActor (_ text: String, _ secretInfo: SecretInfo, _ sourceAppName: String?) -> String?)?

    /// Optional handler invoked whenever a clipboard item is recorded (for semantic/MCP indexing).
    public var onItemRecorded: (@MainActor (_ item: ClipboardItem) -> Void)?

    public let maxHistory: Int
    public let maxImages: Int
    public let secretExpirationInterval: TimeInterval

    private let pasteboard: PasteboardClient
    private let historyStore: HistoryStore
    private let userDefaults: UserDefaults
    private let pollInterval: TimeInterval
    private let frontmostAppProvider: @MainActor () -> SourceAppInfo
    private let dateProvider: () -> Date

    private var lastChangeCount: Int
    private var timer: AnyCancellable?

    public init(
        pasteboard: PasteboardClient = SystemPasteboardClient(),
        historyStore: HistoryStore = FileHistoryStore(),
        userDefaults: UserDefaults = .standard,
        maxHistory: Int = 200,
        maxImages: Int = 50,
        secretExpirationInterval: TimeInterval = 60,
        pollInterval: TimeInterval = 0.5,
        captureInitialItem: Bool = true,
        startImmediately: Bool = true,
        frontmostAppProvider: @escaping @MainActor () -> SourceAppInfo = ClipboardManager.defaultFrontmostApp,
        dateProvider: @escaping () -> Date = Date.init
    ) {
        self.pasteboard = pasteboard
        self.historyStore = historyStore
        self.userDefaults = userDefaults
        self.maxHistory = max(1, maxHistory)
        self.maxImages = max(0, maxImages)
        self.secretExpirationInterval = max(5, secretExpirationInterval)
        self.pollInterval = pollInterval
        self.frontmostAppProvider = frontmostAppProvider
        self.dateProvider = dateProvider
        self.lastChangeCount = pasteboard.changeCount

        if userDefaults.object(forKey: Self.autoExpireSecretsKey) == nil {
            self.autoExpireSecrets = true
        } else {
            self.autoExpireSecrets = userDefaults.bool(forKey: Self.autoExpireSecretsKey)
        }

        if userDefaults.object(forKey: Self.autoVaultSecretsKey) == nil {
            self.autoVaultSecrets = true
        } else {
            self.autoVaultSecrets = userDefaults.bool(forKey: Self.autoVaultSecretsKey)
        }

        if userDefaults.object(forKey: Self.persistHistoryKey) == nil {
            self.persistHistory = true
        } else {
            self.persistHistory = userDefaults.bool(forKey: Self.persistHistoryKey)
        }

        if let storedImgDays = userDefaults.object(forKey: Self.imageRetentionDaysKey) as? Int,
           let parsed = RetentionPeriod(rawValue: storedImgDays) {
            self.imageRetention = parsed
        } else {
            self.imageRetention = Self.defaultImageRetention
        }

        if let storedItemDays = userDefaults.object(forKey: Self.itemRetentionDaysKey) as? Int,
           let parsed = RetentionPeriod(rawValue: storedItemDays) {
            self.itemRetention = parsed
        } else {
            self.itemRetention = Self.defaultItemRetention
        }

        if let data = userDefaults.data(forKey: Self.ignoredAppsKey),
           let decoded = try? JSONDecoder().decode([IgnoredAppEntry].self, from: data) {
            self.ignoredApps = decoded
        }

        if self.persistHistory {
            self.history = historyStore.load()
            let removed = purgeExpiredItemsInternal()
            enforceLimits()
            if removed {
                persistHistoryIfNeeded()
            }
        }

        if captureInitialItem {
            captureCurrentPasteboardIfEligible()
        }

        if startImmediately {
            startMonitoring()
        }
    }

    // MARK: - Monitoring

    public func startMonitoring() {
        guard timer == nil else { return }
        let tolerance = min(0.2, pollInterval * 0.3)
        timer = Timer.publish(every: pollInterval, tolerance: tolerance, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.checkClipboard()
            }
    }

    public func stopMonitoring() {
        timer?.cancel()
        timer = nil
    }

    public func checkClipboard() {
        purgeExpiredItems()

        let currentChangeCount = pasteboard.changeCount
        guard currentChangeCount != lastChangeCount else { return }
        lastChangeCount = currentChangeCount
        captureCurrentPasteboardIfEligible()
    }

    // MARK: - Retention & Persistence Settings

    public var historyDiskUsageString: String {
        let bytes = historyStore.diskUsageBytes()
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    public func setPersistHistory(_ enabled: Bool) {
        persistHistory = enabled
        userDefaults.set(enabled, forKey: Self.persistHistoryKey)
        if enabled {
            persistHistoryIfNeeded()
        } else {
            historyStore.clear()
        }
    }

    public func setImageRetention(_ period: RetentionPeriod) {
        imageRetention = period
        userDefaults.set(period.rawValue, forKey: Self.imageRetentionDaysKey)
        purgeExpiredItems()
    }

    public func setItemRetention(_ period: RetentionPeriod) {
        itemRetention = period
        userDefaults.set(period.rawValue, forKey: Self.itemRetentionDaysKey)
        purgeExpiredItems()
    }

    public func purgeExpiredItems() {
        if purgeExpiredItemsInternal() {
            persistHistoryIfNeeded()
        }
    }

    @discardableResult
    private func purgeExpiredItemsInternal() -> Bool {
        let now = dateProvider()

        let shouldDrop: (ClipboardItem) -> Bool = { [imageRetention, itemRetention] item in
            if item.secretInfo?.isExpired(at: now) == true {
                return true
            }
            let age = now.timeIntervalSince(item.copiedAt)
            if item.content.isImage {
                if let maxAge = imageRetention.timeInterval, age >= maxAge {
                    return true
                }
            } else {
                if let maxAge = itemRetention.timeInterval, age >= maxAge {
                    return true
                }
            }
            return false
        }

        let hasExpired = history.contains(where: shouldDrop) || queue.contains(where: shouldDrop)
        guard hasExpired else { return false }

        history.removeAll(where: shouldDrop)
        queue.removeAll(where: shouldDrop)
        return true
    }

    private func persistHistoryIfNeeded() {
        guard persistHistory else { return }
        historyStore.save(history)
    }

    // MARK: - Source-App Ignore List & Filtering

    public var sourceAppNames: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for item in history {
            if let name = item.sourceAppName, !name.isEmpty, seen.insert(name).inserted {
                ordered.append(name)
            }
        }
        return ordered
    }

    public func isAppIgnored(_ appInfo: SourceAppInfo) -> Bool {
        if let bundleID = appInfo.bundleID,
           ignoredApps.contains(where: { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) {
            return true
        }
        if let name = appInfo.name,
           ignoredApps.contains(where: { $0.displayName.caseInsensitiveCompare(name) == .orderedSame }) {
            return true
        }
        return false
    }

    public func ignoreApp(bundleID: String, displayName: String, removeExisting: Bool = true) {
        let entry = IgnoredAppEntry(bundleID: bundleID, displayName: displayName)
        if !ignoredApps.contains(where: { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) {
            ignoredApps.append(entry)
            ignoredApps.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            persistIgnoredApps()
        }

        if removeExisting {
            let beforeCount = history.count
            history.removeAll { item in
                item.sourceAppBundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
                    || item.sourceAppName?.caseInsensitiveCompare(displayName) == .orderedSame
            }
            queue.removeAll { item in
                item.sourceAppBundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
                    || item.sourceAppName?.caseInsensitiveCompare(displayName) == .orderedSame
            }
            if history.count != beforeCount {
                persistHistoryIfNeeded()
            }
        }
    }

    public func unignoreApp(bundleID: String) {
        ignoredApps.removeAll { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
        persistIgnoredApps()
    }

    private func persistIgnoredApps() {
        if let data = try? JSONEncoder().encode(ignoredApps) {
            userDefaults.set(data, forKey: Self.ignoredAppsKey)
        }
    }

    // MARK: - Secret Shield

    public func setAutoExpireSecrets(_ enabled: Bool) {
        autoExpireSecrets = enabled
        userDefaults.set(enabled, forKey: Self.autoExpireSecretsKey)
    }

    public func setAutoVaultSecrets(_ enabled: Bool) {
        autoVaultSecrets = enabled
        userDefaults.set(enabled, forKey: Self.autoVaultSecretsKey)
    }

    public func purgeExpiredSecrets() {
        purgeExpiredItems()
    }

    public func keepSecret(_ item: ClipboardItem) {
        guard let secretInfo = item.secretInfo else { return }
        let updated = ClipboardItem(
            id: item.id,
            content: item.content,
            copiedAt: item.copiedAt,
            sourceAppName: item.sourceAppName,
            sourceAppBundleID: item.sourceAppBundleID,
            secretInfo: secretInfo.keepingIndefinitely(),
            pipeAnalysis: item.pipeAnalysis
        )
        if let index = history.firstIndex(where: { $0.id == item.id }) {
            history[index] = updated
        }
        if let qIndex = queue.firstIndex(where: { $0.id == item.id }) {
            queue[qIndex] = updated
        }
    }

    public func copyRedactedToClipboard(_ item: ClipboardItem) {
        guard let redacted = item.secretInfo?.redactedText else {
            copyToClipboard(item)
            return
        }
        pasteboard.writeContent(.text(redacted))
        lastChangeCount = pasteboard.changeCount
    }

    // MARK: - Copy & History Management

    public func copyToClipboard(_ item: ClipboardItem) {
        pasteboard.writeContent(item.content)
        lastChangeCount = pasteboard.changeCount

        if let index = history.firstIndex(where: { $0.id == item.id }) {
            let existing = history.remove(at: index)
            let promoted = ClipboardItem(
                id: existing.id,
                content: existing.content,
                copiedAt: dateProvider(),
                sourceAppName: existing.sourceAppName,
                sourceAppBundleID: existing.sourceAppBundleID,
                secretInfo: existing.secretInfo,
                pipeAnalysis: existing.pipeAnalysis
            )
            history.insert(promoted, at: 0)
            persistHistoryIfNeeded()
        }
    }

    public func copyRawText(_ text: String) {
        pasteboard.writeContent(.text(text))
        lastChangeCount = pasteboard.changeCount
    }

    public func remove(_ item: ClipboardItem) {
        history.removeAll { $0.id == item.id }
        queue.removeAll { $0.id == item.id }
        persistHistoryIfNeeded()
    }

    public func clearHistory() {
        history.removeAll()
        historyStore.clear()
    }

    public func filteredHistory(
        matching query: String,
        appFilter: String? = nil
    ) -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return history.filter { item in
            if let appFilter, !appFilter.isEmpty {
                guard item.sourceAppName == appFilter else { return false }
            }
            guard !trimmed.isEmpty else { return true }
            return item.matches(query: trimmed)
        }
    }

    // MARK: - Copy-Queue (FIFO Batch Mode)

    public func setQueueMode(_ enabled: Bool) {
        isQueueModeEnabled = enabled
    }

    public func toggleQueueMode() {
        isQueueModeEnabled.toggle()
    }

    public func enqueue(_ item: ClipboardItem) {
        queue.append(item)
    }

    public func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        queue.remove(at: index)
    }

    public func clearQueue() {
        queue.removeAll()
    }

    /// Pops the first item in FIFO order, writes it to the system pasteboard without re-enqueueing,
    /// and returns the popped item (or `nil` if the queue is empty).
    @discardableResult
    public func popNextFromQueue() -> ClipboardItem? {
        purgeExpiredItems()
        guard !queue.isEmpty else { return nil }

        let nextItem = queue.removeFirst()
        pasteboard.writeContent(nextItem.content)
        lastChangeCount = pasteboard.changeCount
        return nextItem
    }

    // MARK: - Diff Helpers

    /// Returns the two most recent text entries as `(older, newer)` for one-click diffing.
    public func latestTwoTextItems() -> (older: ClipboardItem, newer: ClipboardItem)? {
        let textItems = history.filter { $0.content.textValue != nil }
        guard textItems.count >= 2 else { return nil }
        return (older: textItems[1], newer: textItems[0])
    }

    // MARK: - Private Capture

    private func captureCurrentPasteboardIfEligible() {
        guard !pasteboard.isSensitiveOrTransient() else { return }

        let appInfo = frontmostAppProvider()
        guard !isAppIgnored(appInfo) else { return }

        guard let content = pasteboard.readContent() else { return }

        if content.isImage && maxImages == 0 {
            return
        }

        let recorded = record(content: content, sourceApp: appInfo)

        if isQueueModeEnabled {
            queue.append(recorded)
        }
    }

    @discardableResult
    private func record(content: ClipboardContent, sourceApp: SourceAppInfo) -> ClipboardItem {
        let now = dateProvider()
        let key = content.deduplicationKey
        let existing = history.first { $0.content.deduplicationKey == key }
        history.removeAll { $0.content.deduplicationKey == key }

        let secretInfo: SecretInfo?
        let pipeAnalysis: ClipboardPipeAnalysis?

        if case .text(let string) = content {
            let expiration = autoExpireSecrets ? now.addingTimeInterval(secretExpirationInterval) : nil
            if var detected = SecretDetector.analyze(string, expirationDate: expiration) {
                if autoVaultSecrets, let handler = onSecretDetected {
                    let vaultedName = handler(string, detected, sourceApp.name)
                    detected = detected.withVaultedName(vaultedName)
                }
                secretInfo = detected
                pipeAnalysis = nil
            } else {
                secretInfo = nil
                pipeAnalysis = ClipboardTransformer.analyze(string)
            }
        } else {
            secretInfo = nil
            pipeAnalysis = nil
        }

        let item = ClipboardItem(
            id: existing?.id ?? UUID(),
            content: content,
            copiedAt: now,
            sourceAppName: sourceApp.name ?? existing?.sourceAppName,
            sourceAppBundleID: sourceApp.bundleID ?? existing?.sourceAppBundleID,
            secretInfo: secretInfo,
            pipeAnalysis: pipeAnalysis
        )
        history.insert(item, at: 0)

        enforceLimits()
        persistHistoryIfNeeded()
        onItemRecorded?(item)
        return item
    }

    private func enforceLimits() {
        if history.count > maxHistory {
            history.removeLast(history.count - maxHistory)
        }

        var seenImages = 0
        history.removeAll { item in
            guard item.content.isImage else { return false }
            seenImages += 1
            return seenImages > maxImages
        }
    }

    public static func defaultFrontmostApp() -> SourceAppInfo {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return SourceAppInfo(name: nil, bundleID: nil)
        }
        return SourceAppInfo(
            name: app.localizedName,
            bundleID: app.bundleIdentifier
        )
    }
}
