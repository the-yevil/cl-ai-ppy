import AppKit
import Foundation
import LauncherCore

public struct DiscoveredApp: Equatable, Sendable {
    public let name: String
    public let path: String
    public let bundleIdentifier: String?
    public let keywords: [String]

    public init(name: String, path: String, bundleIdentifier: String?, keywords: [String] = []) {
        self.name = name
        self.path = path
        self.bundleIdentifier = bundleIdentifier
        self.keywords = keywords
    }
}

private actor AppIndexCache {
    private var cachedApps: [DiscoveredApp] = []
    private var lastIndexedAt: Date?
    private let cacheTTL: TimeInterval = 30
    private let searchDirectories: [URL]

    init(searchDirectories: [URL]) {
        self.searchDirectories = searchDirectories
    }

    func apps(forceRefresh: Bool = false) -> [DiscoveredApp] {
        let now = Date()
        if !forceRefresh,
           let lastIndexedAt,
           !cachedApps.isEmpty,
           now.timeIntervalSince(lastIndexedAt) < cacheTTL {
            return cachedApps
        }

        let scanned = Self.scanApplications(in: searchDirectories)
        cachedApps = scanned
        lastIndexedAt = now
        return scanned
    }

    private static func scanApplications(in directories: [URL]) -> [DiscoveredApp] {
        let fm = FileManager.default
        var seenPaths: Set<String> = []
        var apps: [DiscoveredApp] = []

        func registerApp(at url: URL) {
            let standardized = url.standardizedFileURL.path
            guard !seenPaths.contains(standardized) else { return }
            seenPaths.insert(standardized)

            let rawName = url.deletingPathExtension().lastPathComponent
            let bundle = Bundle(url: url)
            let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? rawName
            let cleanName = displayName.isEmpty ? rawName : displayName
            let bundleID = bundle?.bundleIdentifier

            var keywords: [String] = []
            if rawName.caseInsensitiveCompare(cleanName) != .orderedSame {
                keywords.append(rawName)
            }
            if let bundleID {
                keywords.append(bundleID)
            }

            apps.append(
                DiscoveredApp(
                    name: cleanName,
                    path: standardized,
                    bundleIdentifier: bundleID,
                    keywords: keywords
                )
            )
        }

        for dir in directories {
            guard fm.fileExists(atPath: dir.path) else { continue }
            if dir.pathExtension.lowercased() == "app" {
                registerApp(at: dir)
                continue
            }

            guard let contents = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in contents {
                if item.pathExtension.lowercased() == "app" {
                    registerApp(at: item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    // One level deeper for subfolders like /Applications/Utilities or Setapp
                    if let subItems = try? fm.contentsOfDirectory(
                        at: item,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles]
                    ) {
                        for sub in subItems where sub.pathExtension.lowercased() == "app" {
                            registerApp(at: sub)
                        }
                    }
                }
            }
        }

        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Indexes installed macOS applications for instant fuzzy launch, Finder reveal, and quit actions.
public final class AppLauncherProvider: CommandProvider, @unchecked Sendable {
    public static let providerID = "utilities.apps"

    public let id: String = AppLauncherProvider.providerID
    public let displayName: String = "Applications"
    public let icon: CommandIcon = .sfSymbol("square.grid.2x2")
    public let priority: Int = 70

    private let cache: AppIndexCache

    public init(searchDirectories: [URL]? = nil) {
        let dirs = searchDirectories ?? Self.defaultSearchDirectories()
        self.cache = AppIndexCache(searchDirectories: dirs)
    }

    public static func defaultSearchDirectories() -> [URL] {
        var dirs: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true),
        ]
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
        dirs.append(userApps)
        return dirs
    }

    public func warmUp() async {
        _ = await cache.apps(forceRefresh: true)
    }

    public func results(for query: String) async -> [CommandItem] {
        let apps = await cache.apps()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // When query is empty, return a compact set of apps so frecency can float favorites up.
        if trimmed.isEmpty {
            return apps.prefix(12).map { app in
                makeCommandItem(for: app, score: 20, matchedOffsets: [])
            }
        }

        var matched: [CommandItem] = []
        for app in apps {
            guard let best = FuzzyMatcher.bestScore(
                query: trimmed,
                title: app.name,
                subtitle: nil,
                keywords: app.keywords
            ) else { continue }

            matched.append(
                makeCommandItem(
                    for: app,
                    score: best.score,
                    matchedOffsets: best.titleOffsets
                )
            )
        }

        return matched
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            .prefix(12)
            .map { $0 }
    }

    private func makeCommandItem(
        for app: DiscoveredApp,
        score: Double,
        matchedOffsets: [Int]
    ) -> CommandItem {
        let appURL = URL(fileURLWithPath: app.path)
        let bundleID = app.bundleIdentifier
        let appPath = app.path
        let appName = app.name

        let openAction = CommandAction(
            id: "app.open.\(appPath)",
            title: "Open \(appName)",
            icon: "arrow.up.forward.app",
            shortcutDisplay: "↵"
        ) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
                return .dismiss
            } catch {
                return .error("Could not open \(appName): \(error.localizedDescription)")
            }
        }

        var secondary: [CommandAction] = [
            CommandAction(
                id: "app.reveal.\(appPath)",
                title: "Reveal in Finder",
                icon: "folder",
                shortcutDisplay: "⌘↵"
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([appURL])
                return .dismiss
            },
            CommandAction(
                id: "app.copypath.\(appPath)",
                title: "Copy App Path",
                icon: "doc.on.doc"
            ) {
                .copyOnly(appPath, toast: "Copied path")
            },
        ]

        if let bundleID {
            secondary.append(
                CommandAction(
                    id: "app.quit.\(appPath)",
                    title: "Quit \(appName)",
                    icon: "xmark.circle"
                ) {
                    let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    guard !running.isEmpty else {
                        return .keepOpen(toast: "\(appName) is not running")
                    }
                    for instance in running {
                        instance.terminate()
                    }
                    return .keepOpen(toast: "Quit \(appName)")
                }
            )
            secondary.append(
                CommandAction(
                    id: "app.forcequit.\(appPath)",
                    title: "Force Quit \(appName)",
                    icon: "exclamationmark.octagon",
                    isDestructive: true
                ) {
                    let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    guard !running.isEmpty else {
                        return .keepOpen(toast: "\(appName) is not running")
                    }
                    for instance in running {
                        instance.forceTerminate()
                    }
                    return .keepOpen(toast: "Force quit \(appName)")
                }
            )
        }

        let parentFolder = appURL.deletingLastPathComponent().path
        return CommandItem(
            id: "app.\(appPath)",
            providerID: id,
            sectionTitle: "Applications",
            title: appName,
            subtitle: parentFolder,
            keywords: app.keywords,
            icon: .appBundle(path: appPath),
            badge: "App",
            score: score,
            matchedTitleOffsets: matchedOffsets,
            preview: .keyValue(
                title: appName,
                subtitle: "macOS Application",
                pairs: [
                    PreviewKeyValue(label: "Location", value: appPath),
                    PreviewKeyValue(label: "Bundle ID", value: bundleID ?? "—"),
                ]
            ),
            primaryAction: openAction,
            secondaryActions: secondary
        )
    }
}
