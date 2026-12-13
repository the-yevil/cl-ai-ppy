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
    private static let autoExpireSecretsKey = "com.claippy.autoExpireSecrets"
    private static let ignoredAppsKey = "com.claippy.ignoredApps"

    @Published public private(set) var history: [ClipboardItem] = []
    @Published public private(set) var isQueueModeEnabled: Bool = false
    @Published public private(set) var queue: [ClipboardItem] = []
    @Published public private(set) var autoExpireSecrets: Bool
    @Published public private(set) var ignoredApps: [IgnoredAppEntry] = []

    public let maxHistory: Int
    public let maxImages: Int
    public let secretExpirationInterval: TimeInterval

    private let pasteboard: PasteboardClient
    private let userDefaults: UserDefaults
    private let pollInterval: TimeInterval
    private let frontmostAppProvider: @MainActor () -> SourceAppInfo
    private let dateProvider: () -> Date

    private var lastChangeCount: Int
    private var timer: AnyCancellable?

    public init(
        pasteboard: PasteboardClient = SystemPasteboardClient(),
        userDefaults: UserDefaults = .standard,
        maxHistory: Int = 50,
        maxImages: Int = 15,
        secretExpirationInterval: TimeInterval = 60,
        pollInterval: TimeInterval = 0.5,
        captureInitialItem: Bool = true,
        startImmediately: Bool = true,
        frontmostAppProvider: @escaping @MainActor () -> SourceAppInfo = ClipboardManager.defaultFrontmostApp,
        dateProvider: @escaping () -> Date = Date.init
    ) {
        self.pasteboard = pasteboard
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

        if let data = userDefaults.data(forKey: Self.ignoredAppsKey),
           let decoded = try? JSONDecoder().decode([IgnoredAppEntry].self, from: data) {
            self.ignoredApps = decoded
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
        purgeExpiredSecrets()

        let currentChangeCount = pasteboard.changeCount
        guard currentChangeCount != lastChangeCount else { return }
        lastChangeCount = currentChangeCount
        captureCurrentPasteboardIfEligible()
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
            history.removeAll { item in
                item.sourceAppBundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
                    || item.sourceAppName?.caseInsensitiveCompare(displayName) == .orderedSame
            }
            queue.removeAll { item in
                item.sourceAppBundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
                    || item.sourceAppName?.caseInsensitiveCompare(displayName) == .orderedSame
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

    public func purgeExpiredSecrets() {
        let now = dateProvider()
        let hasExpired = history.contains { $0.secretInfo?.isExpired(at: now) == true }
            || queue.contains { $0.secretInfo?.isExpired(at: now) == true }
        guard hasExpired else { return }

        history.removeAll { $0.secretInfo?.isExpired(at: now) == true }
        queue.removeAll { $0.secretInfo?.isExpired(at: now) == true }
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
        }
    }

    public func copyRawText(_ text: String) {
        pasteboard.writeContent(.text(text))
        lastChangeCount = pasteboard.changeCount
    }

    public func remove(_ item: ClipboardItem) {
        history.removeAll { $0.id == item.id }
        queue.removeAll { $0.id == item.id }
    }

    public func clearHistory() {
        history.removeAll()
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
        purgeExpiredSecrets()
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
            secretInfo = SecretDetector.analyze(string, expirationDate: expiration)
            pipeAnalysis = secretInfo == nil ? ClipboardTransformer.analyze(string) : nil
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
