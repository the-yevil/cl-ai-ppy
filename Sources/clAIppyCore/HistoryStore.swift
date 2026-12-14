import Foundation

public enum RetentionPeriod: Int, CaseIterable, Identifiable, Sendable {
    case oneDay = 1
    case threeDays = 3
    case sevenDays = 7
    case fourteenDays = 14
    case thirtyDays = 30
    case ninetyDays = 90
    case forever = 0

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .oneDay: return "1 Day"
        case .threeDays: return "3 Days"
        case .sevenDays: return "7 Days"
        case .fourteenDays: return "14 Days"
        case .thirtyDays: return "30 Days"
        case .ninetyDays: return "90 Days"
        case .forever: return "Forever"
        }
    }

    public var timeInterval: TimeInterval? {
        guard rawValue > 0 else { return nil }
        return TimeInterval(rawValue) * 24 * 60 * 60
    }
}

public protocol HistoryStore: AnyObject {
    func load() -> [ClipboardItem]
    func save(_ items: [ClipboardItem])
    func clear()
    func diskUsageBytes() -> Int64
}

/// Persists non-secret clipboard history to `~/Library/Application Support/clAIppy/history/`.
/// Detected secrets are intentionally excluded from disk serialization.
public final class FileHistoryStore: HistoryStore {
    private enum StoredContent: Codable {
        case text(String)
        case files([String])
        case image(filename: String, pixelWidth: Int, pixelHeight: Int, sha256Hex: String)
    }

    private struct StoredItem: Codable {
        let id: UUID
        let copiedAt: Date
        let sourceAppName: String?
        let sourceAppBundleID: String?
        let content: StoredContent
    }

    private let directoryURL: URL
    private let indexURL: URL
    private let imagesDirectoryURL: URL

    public init(directoryURL: URL = FileHistoryStore.defaultDirectoryURL()) {
        self.directoryURL = directoryURL
        self.indexURL = directoryURL.appendingPathComponent("index.json")
        self.imagesDirectoryURL = directoryURL.appendingPathComponent("images", isDirectory: true)
    }

    public static func defaultDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("clAIppy", isDirectory: true)
            .appendingPathComponent("history", isDirectory: true)
    }

    public func load() -> [ClipboardItem] {
        guard let data = try? Data(contentsOf: indexURL),
              let storedItems = try? JSONDecoder().decode([StoredItem].self, from: data) else {
            return []
        }

        return storedItems.compactMap { stored -> ClipboardItem? in
            let content: ClipboardContent
            let pipeAnalysis: ClipboardPipeAnalysis?

            switch stored.content {
            case .text(let string):
                content = .text(string)
                pipeAnalysis = ClipboardTransformer.analyze(string)
            case .files(let paths):
                let urls = paths.map { URL(fileURLWithPath: $0) }
                guard !urls.isEmpty else { return nil }
                content = .files(urls)
                pipeAnalysis = nil
            case .image(let filename, let width, let height, _):
                let imgURL = imagesDirectoryURL.appendingPathComponent(filename)
                guard let pngData = try? Data(contentsOf: imgURL) else { return nil }
                content = .image(ImagePayload(pngData: pngData, pixelWidth: width, pixelHeight: height))
                pipeAnalysis = nil
            }

            return ClipboardItem(
                id: stored.id,
                content: content,
                copiedAt: stored.copiedAt,
                sourceAppName: stored.sourceAppName,
                sourceAppBundleID: stored.sourceAppBundleID,
                secretInfo: nil,
                pipeAnalysis: pipeAnalysis
            )
        }
    }

    public func save(_ items: [ClipboardItem]) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
            try fm.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: imagesDirectoryURL.path)

            var activeImageFilenames = Set<String>()
            var storedItems: [StoredItem] = []

            for item in items {
                // Never persist detected secrets to plain-text disk storage.
                guard !item.isSecret else { continue }

                let storedContent: StoredContent
                switch item.content {
                case .text(let string):
                    storedContent = .text(string)
                case .files(let urls):
                    storedContent = .files(urls.map(\.path))
                case .image(let payload):
                    let filename = "\(payload.sha256Hex).png"
                    activeImageFilenames.insert(filename)
                    let imgURL = imagesDirectoryURL.appendingPathComponent(filename)
                    if !fm.fileExists(atPath: imgURL.path) {
                        try payload.pngData.write(to: imgURL, options: .atomic)
                        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: imgURL.path)
                    }
                    storedContent = .image(
                        filename: filename,
                        pixelWidth: payload.pixelWidth,
                        pixelHeight: payload.pixelHeight,
                        sha256Hex: payload.sha256Hex
                    )
                }

                storedItems.append(
                    StoredItem(
                        id: item.id,
                        copiedAt: item.copiedAt,
                        sourceAppName: item.sourceAppName,
                        sourceAppBundleID: item.sourceAppBundleID,
                        content: storedContent
                    )
                )
            }

            let encoded = try JSONEncoder().encode(storedItems)
            try encoded.write(to: indexURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)

            // Garbage-collect orphaned image files.
            if let existingFiles = try? fm.contentsOfDirectory(atPath: imagesDirectoryURL.path) {
                for file in existingFiles where !activeImageFilenames.contains(file) {
                    try? fm.removeItem(at: imagesDirectoryURL.appendingPathComponent(file))
                }
            }
        } catch {
            // Non-fatal: in-memory history continues functioning even if disk write fails.
        }
    }

    public func clear() {
        let fm = FileManager.default
        try? fm.removeItem(at: indexURL)
        if let existingFiles = try? fm.contentsOfDirectory(atPath: imagesDirectoryURL.path) {
            for file in existingFiles {
                try? fm.removeItem(at: imagesDirectoryURL.appendingPathComponent(file))
            }
        }
    }

    public func diskUsageBytes() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0

        if let attrs = try? fm.attributesOfItem(atPath: indexURL.path),
           let size = attrs[.size] as? Int64 {
            total += size
        }

        if let files = try? fm.contentsOfDirectory(atPath: imagesDirectoryURL.path) {
            for file in files {
                let path = imagesDirectoryURL.appendingPathComponent(file).path
                if let attrs = try? fm.attributesOfItem(atPath: path),
                   let size = attrs[.size] as? Int64 {
                    total += size
                }
            }
        }
        return total
    }
}

/// Deterministic in-memory HistoryStore for unit tests.
public final class InMemoryHistoryStore: HistoryStore {
    public private(set) var storedItems: [ClipboardItem] = []

    public init(initialItems: [ClipboardItem] = []) {
        self.storedItems = initialItems
    }

    public func load() -> [ClipboardItem] {
        storedItems
    }

    public func save(_ items: [ClipboardItem]) {
        storedItems = items.filter { !$0.isSecret }
    }

    public func clear() {
        storedItems = []
    }

    public func diskUsageBytes() -> Int64 {
        0
    }
}
