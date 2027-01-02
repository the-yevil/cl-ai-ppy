import AppKit
import Foundation
import LauncherCore

public enum ScriptOutputMode: String, Equatable, Sendable {
    case fullOutput
    case compact
    case silent
}

public struct ScriptCommandDescriptor: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let mode: ScriptOutputMode
    public let iconName: String
    public let keywords: [String]
    public let packageName: String?
    public let fileURL: URL

    public init(
        title: String,
        subtitle: String?,
        mode: ScriptOutputMode,
        iconName: String,
        keywords: [String],
        packageName: String?,
        fileURL: URL
    ) {
        self.title = title
        self.subtitle = subtitle
        self.mode = mode
        self.iconName = iconName
        self.keywords = keywords
        self.packageName = packageName
        self.fileURL = fileURL
    }
}

public struct ScriptExecutionOutput: Equatable, Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32

    public var combinedOutput: String {
        if stderr.isEmpty { return stdout }
        if stdout.isEmpty { return stderr }
        return stdout + "\n" + stderr
    }
}

private actor ScriptIndexCache {
    private var cachedScripts: [ScriptCommandDescriptor] = []
    private var lastScannedAt: Date?
    private let cacheTTL: TimeInterval = 15
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func scripts(forceRefresh: Bool = false) -> [ScriptCommandDescriptor] {
        let now = Date()
        if !forceRefresh,
           let lastScannedAt,
           now.timeIntervalSince(lastScannedAt) < cacheTTL {
            return cachedScripts
        }
        let scanned = ScriptCommandProvider.discoverScripts(in: directory)
        cachedScripts = scanned
        lastScannedAt = now
        return scanned
    }

    func invalidate() {
        lastScannedAt = nil
    }
}

/// Discovers and executes user script commands with Raycast-compatible metadata headers
/// from `~/Library/Application Support/clAIppy/Scripts/`.
public final class ScriptCommandProvider: CommandProvider, @unchecked Sendable {
    public static let providerID = "utilities.scripts"

    public let id: String = ScriptCommandProvider.providerID
    public let displayName: String = "Script Commands"
    public let icon: CommandIcon = .sfSymbol("terminal")
    public let priority: Int = 60

    public let scriptsDirectory: URL
    private let cache: ScriptIndexCache

    public init(scriptsDirectory: URL = ScriptCommandProvider.defaultScriptsDirectory()) {
        self.scriptsDirectory = scriptsDirectory
        self.cache = ScriptIndexCache(directory: scriptsDirectory)
    }

    public func warmUp() async {
        _ = await cache.scripts(forceRefresh: true)
    }

    public static func defaultScriptsDirectory() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("clAIppy", isDirectory: true)
            .appendingPathComponent("Scripts", isDirectory: true)
    }

    public func results(for query: String) async -> [CommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let discovered = await cache.scripts()

        var items: [CommandItem] = []

        for script in discovered {
            let score: Double
            let offsets: [Int]
            if trimmed.isEmpty {
                score = 25
                offsets = []
            } else {
                guard let match = FuzzyMatcher.bestScore(
                    query: trimmed,
                    title: script.title,
                    subtitle: script.subtitle,
                    keywords: script.keywords + [script.fileURL.lastPathComponent, "script"]
                ) else { continue }
                score = match.score
                offsets = match.titleOffsets
            }

            items.append(makeItem(for: script, score: score, matchedOffsets: offsets))
        }

        // Utility commands for managing scripts
        let managementCommands = makeManagementCommands(matching: trimmed)
        items.append(contentsOf: managementCommands)

        return items
    }

    // MARK: - Discovery & Parsing

    public static func discoverScripts(in directory: URL) -> [ScriptCommandDescriptor] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path),
              let files = try? fm.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var descriptors: [ScriptCommandDescriptor] = []
        for file in files {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            guard fm.isExecutableFile(atPath: file.path) else { continue }
            guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
            descriptors.append(parseMetadata(from: content, fileURL: file))
        }

        return descriptors.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Parses `@claippy.*` and `@raycast.*` metadata comments from the first 35 lines of a script.
    public static func parseMetadata(from content: String, fileURL: URL) -> ScriptCommandDescriptor {
        var title: String?
        var subtitle: String?
        var mode: ScriptOutputMode = .fullOutput
        var iconName = "terminal"
        var keywords: [String] = []
        var packageName: String?

        let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).prefix(35)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("#") || line.hasPrefix("//") else { continue }
            let stripped = line
                .drop(while: { $0 == "#" || $0 == "/" || $0 == " " })
            guard stripped.hasPrefix("@claippy.") || stripped.hasPrefix("@raycast.") else { continue }

            let withoutPrefix: Substring
            if stripped.hasPrefix("@claippy.") {
                withoutPrefix = stripped.dropFirst("@claippy.".count)
            } else {
                withoutPrefix = stripped.dropFirst("@raycast.".count)
            }

            let parts = withoutPrefix.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).lowercased()
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { continue }

            switch key {
            case "title":
                title = value
            case "description", "subtitle":
                subtitle = value
            case "mode":
                switch value.lowercased() {
                case "compact": mode = .compact
                case "silent": mode = .silent
                default: mode = .fullOutput
                }
            case "icon":
                if !value.contains(" ") && value.allSatisfy({ $0.isASCII }) {
                    iconName = value
                }
            case "keywords":
                keywords.append(
                    contentsOf: value
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                )
            case "packagename":
                packageName = value
            default:
                break
            }
        }

        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")

        return ScriptCommandDescriptor(
            title: title ?? fallbackTitle,
            subtitle: subtitle,
            mode: mode,
            iconName: iconName,
            keywords: keywords,
            packageName: packageName,
            fileURL: fileURL
        )
    }

    // MARK: - Execution

    public static func runScript(at url: URL, timeoutSeconds: TimeInterval = 15) async -> ScriptExecutionOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = url
                process.currentDirectoryURL = url.deletingLastPathComponent()

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(
                        returning: ScriptExecutionOutput(
                            stdout: "",
                            stderr: "Failed to run script: \(error.localizedDescription)",
                            exitCode: -1
                        )
                    )
                    return
                }

                let deadline = DispatchTime.now() + timeoutSeconds
                let waitGroup = DispatchGroup()
                waitGroup.enter()
                process.terminationHandler = { _ in
                    waitGroup.leave()
                }

                if waitGroup.wait(timeout: deadline) == .timedOut {
                    process.terminate()
                    continuation.resume(
                        returning: ScriptExecutionOutput(
                            stdout: "",
                            stderr: "Script timed out after \(Int(timeoutSeconds))s.",
                            exitCode: 124
                        )
                    )
                    return
                }

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""
                let stderr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""

                continuation.resume(
                    returning: ScriptExecutionOutput(
                        stdout: stdout,
                        stderr: stderr,
                        exitCode: process.terminationStatus
                    )
                )
            }
        }
    }

    // MARK: - Command Item Builders

    private func makeItem(
        for script: ScriptCommandDescriptor,
        score: Double,
        matchedOffsets: [Int]
    ) -> CommandItem {
        let fileURL = script.fileURL
        let title = script.title
        let mode = script.mode

        let runAction = CommandAction(
            id: "script.run.\(fileURL.path)",
            title: "Run Script",
            icon: "play.fill",
            shortcutDisplay: "↵"
        ) {
            let result = await Self.runScript(at: fileURL)
            switch mode {
            case .silent:
                if result.exitCode == 0 {
                    return .keepOpen(toast: "\(title) finished")
                }
                return .error(result.stderr.isEmpty ? "Exit code \(result.exitCode)" : result.stderr)

            case .compact:
                let lastLine = result.stdout
                    .split(whereSeparator: \.isNewline)
                    .last
                    .map(String.init) ?? ""
                if result.exitCode == 0 {
                    if !lastLine.isEmpty {
                        return .copyOnly(lastLine, toast: lastLine)
                    }
                    return .keepOpen(toast: "\(title) completed")
                }
                return .error(result.combinedOutput.isEmpty ? "Exit code \(result.exitCode)" : result.combinedOutput)

            case .fullOutput:
                return .navigate(
                    .scriptOutput(
                        title: title,
                        output: result.combinedOutput.isEmpty ? "(no output)" : result.combinedOutput,
                        exitCode: result.exitCode,
                        scriptPath: fileURL.path
                    )
                )
            }
        }

        let secondary: [CommandAction] = [
            CommandAction(
                id: "script.reveal.\(fileURL.path)",
                title: "Reveal Script in Finder",
                icon: "folder"
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                return .dismiss
            },
            CommandAction(
                id: "script.edit.\(fileURL.path)",
                title: "Open in Default Editor",
                icon: "pencil"
            ) {
                NSWorkspace.shared.open(fileURL)
                return .dismiss
            },
        ]

        return CommandItem(
            id: "script.\(fileURL.path)",
            providerID: id,
            sectionTitle: "Script Commands",
            title: script.title,
            subtitle: script.subtitle ?? script.fileURL.lastPathComponent,
            keywords: script.keywords,
            icon: .sfSymbol(script.iconName),
            badge: script.packageName ?? "Script",
            score: score,
            matchedTitleOffsets: matchedOffsets,
            preview: .keyValue(
                title: script.title,
                subtitle: script.subtitle,
                pairs: [
                    PreviewKeyValue(label: "Mode", value: script.mode.rawValue),
                    PreviewKeyValue(label: "File", value: script.fileURL.lastPathComponent),
                    PreviewKeyValue(label: "Path", value: script.fileURL.path),
                ]
            ),
            primaryAction: runAction,
            secondaryActions: secondary
        )
    }

    private func makeManagementCommands(matching query: String) -> [CommandItem] {
        guard !query.isEmpty else { return [] }
        let dir = scriptsDirectory
        var items: [CommandItem] = []

        if let m = FuzzyMatcher.bestScore(
            query: query,
            title: "Open Scripts Folder",
            subtitle: dir.path,
            keywords: ["script", "commands", "folder", "plugins"]
        ) {
            items.append(
                CommandItem(
                    id: "script.manage.openFolder",
                    providerID: id,
                    sectionTitle: "Script Commands",
                    title: "Open Scripts Folder",
                    subtitle: "Manage custom script commands",
                    icon: .sfSymbol("folder.badge.gearshape"),
                    badge: "Scripts",
                    score: m.score,
                    matchedTitleOffsets: m.titleOffsets,
                    primaryAction: CommandAction(
                        id: "script.openFolder",
                        title: "Open in Finder",
                        icon: "folder",
                        shortcutDisplay: "↵"
                    ) {
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                        return .dismiss
                    }
                )
            )
        }

        if let m = FuzzyMatcher.bestScore(
            query: query,
            title: "Create Sample Script",
            subtitle: "Add a starter hello-world.sh script command",
            keywords: ["script", "template", "sample", "new", "plugin"]
        ) {
            items.append(
                CommandItem(
                    id: "script.manage.createSample",
                    providerID: id,
                    sectionTitle: "Script Commands",
                    title: "Create Sample Script",
                    subtitle: "Creates hello-world.sh in Scripts folder",
                    icon: .sfSymbol("doc.badge.plus"),
                    badge: "Scripts",
                    score: m.score,
                    matchedTitleOffsets: m.titleOffsets,
                    primaryAction: CommandAction(
                        id: "script.createSample",
                        title: "Create & Reveal",
                        icon: "doc.badge.plus",
                        shortcutDisplay: "↵"
                    ) { [cache] in
                        let sampleURL = Self.createSampleScript(in: dir)
                        await cache.invalidate()
                        if let sampleURL {
                            NSWorkspace.shared.activateFileViewerSelecting([sampleURL])
                            return .keepOpen(toast: "Created \(sampleURL.lastPathComponent)")
                        }
                        return .error("Could not create sample script.")
                    }
                )
            )
        }

        return items
    }

    @discardableResult
    public static func createSampleScript(in directory: URL) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent("hello-world.sh")
        let contents = """
        #!/usr/bin/env bash
        # @claippy.title Hello World
        # @claippy.description Sample cl(AI)ppy script command
        # @claippy.mode fullOutput
        # @claippy.icon sparkles
        # @claippy.keywords sample, demo, hello

        echo "Hello from cl(AI)ppy Script Commands!"
        echo "Host: $(hostname)"
        echo "Date: $(date)"
        """
        do {
            try contents.write(to: target, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
            return target
        } catch {
            return nil
        }
    }
}
