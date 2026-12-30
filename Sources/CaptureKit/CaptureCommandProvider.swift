import AppKit
import Foundation
import LauncherCore

/// Exposes screenshot capture, Gifox-style GIF recording, and visual capture browsing
/// inside the unified cl(AI)ppy Command Palette.
public final class CaptureCommandProvider: CommandProvider, @unchecked Sendable {
    public static let providerID = "capture.screen"

    public let id: String = CaptureCommandProvider.providerID
    public let displayName: String = "Screenshots & GIFs"
    public let icon: CommandIcon = .sfSymbol("camera.viewfinder")
    public let priority: Int = 82

    private let captureManager: CaptureManager
    private let onCaptureArea: @MainActor @Sendable () -> Void
    private let onCaptureFullScreen: @MainActor @Sendable () -> Void
    private let onToggleGIFRecording: @MainActor @Sendable () -> Void
    private let onOpenVisualMemory: @MainActor @Sendable () -> Void

    public init(
        captureManager: CaptureManager,
        onCaptureArea: @escaping @MainActor @Sendable () -> Void,
        onCaptureFullScreen: @escaping @MainActor @Sendable () -> Void,
        onToggleGIFRecording: @escaping @MainActor @Sendable () -> Void,
        onOpenVisualMemory: @escaping @MainActor @Sendable () -> Void
    ) {
        self.captureManager = captureManager
        self.onCaptureArea = onCaptureArea
        self.onCaptureFullScreen = onCaptureFullScreen
        self.onToggleGIFRecording = onToggleGIFRecording
        self.onOpenVisualMemory = onOpenVisualMemory
    }

    public func results(for query: String) async -> [CommandItem] {
        await MainActor.run {
            buildResults(for: query)
        }
    }

    @MainActor
    private func buildResults(for query: String) -> [CommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRecording = captureManager.isRecordingGIF
        let assetCount = captureManager.assets.count

        let areaHandler = onCaptureArea
        let fullHandler = onCaptureFullScreen
        let gifHandler = onToggleGIFRecording
        let galleryHandler = onOpenVisualMemory

        struct Spec {
            let id: String
            let title: String
            let subtitle: String
            let keywords: [String]
            let icon: String
            let badge: String?
            let baseScore: Double
            let perform: @MainActor @Sendable () async -> CommandExecutionResult
        }

        let specs: [Spec] = [
            Spec(
                id: "capture.area",
                title: "Capture Area Screenshot",
                subtitle: "Select region · auto-OCR, label & index for semantic search",
                keywords: ["screenshot", "capture", "snap", "area", "region", "ocr", "image"],
                icon: "camera.viewfinder",
                badge: "⌘⇧4",
                baseScore: 125,
                perform: {
                    areaHandler()
                    return .dismiss
                }
            ),
            Spec(
                id: "capture.gif",
                title: isRecording ? "Stop GIF Recording" : "Record GIF (Area)",
                subtitle: isRecording
                    ? "Finish recording and export animated GIF"
                    : "Gifox-style region GIF recorder with auto-OCR indexing",
                keywords: ["gif", "record", "gifox", "screen", "video", "demo", "capture"],
                icon: isRecording ? "stop.circle.fill" : "record.circle",
                badge: isRecording ? "REC" : "GIF",
                baseScore: isRecording ? 250 : 120,
                perform: {
                    gifHandler()
                    return .dismiss
                }
            ),
            Spec(
                id: "capture.fullscreen",
                title: "Capture Full Screen",
                subtitle: "Snapshot active display with Vision OCR & tagging",
                keywords: ["fullscreen", "screenshot", "display", "capture"],
                icon: "macwindow",
                badge: "PNG",
                baseScore: 65,
                perform: {
                    fullHandler()
                    return .dismiss
                }
            ),
            Spec(
                id: "capture.gallery",
                title: "Visual Memory & Captures",
                subtitle: assetCount == 0
                    ? "Browse, label, and semantically search screenshots & GIFs"
                    : "\(assetCount) captured \(assetCount == 1 ? "asset" : "assets")",
                keywords: ["screenshots", "gifs", "gallery", "visual", "memory", "label", "tag", "ocr"],
                icon: "photo.stack",
                badge: assetCount > 0 ? "\(assetCount)" : nil,
                baseScore: 98,
                perform: {
                    galleryHandler()
                    return .keepOpen(toast: nil)
                }
            ),
        ]

        var results: [CommandItem] = []

        for spec in specs {
            if trimmed.isEmpty {
                results.append(
                    CommandItem(
                        id: spec.id,
                        providerID: id,
                        sectionTitle: "Capture & Visual Memory",
                        title: spec.title,
                        subtitle: spec.subtitle,
                        keywords: spec.keywords,
                        icon: .sfSymbol(spec.icon),
                        badge: spec.badge,
                        score: spec.baseScore,
                        primaryAction: CommandAction(
                            id: "\(spec.id).run",
                            title: spec.title,
                            icon: spec.icon,
                            shortcutDisplay: "↵",
                            perform: spec.perform
                        )
                    )
                )
            } else if let m = FuzzyMatcher.bestScore(
                query: trimmed,
                title: spec.title,
                subtitle: spec.subtitle,
                keywords: spec.keywords
            ) {
                results.append(
                    CommandItem(
                        id: spec.id,
                        providerID: id,
                        sectionTitle: "Capture & Visual Memory",
                        title: spec.title,
                        subtitle: spec.subtitle,
                        keywords: spec.keywords,
                        icon: .sfSymbol(spec.icon),
                        badge: spec.badge,
                        score: m.score,
                        matchedTitleOffsets: m.titleOffsets,
                        primaryAction: CommandAction(
                            id: "\(spec.id).run",
                            title: spec.title,
                            icon: spec.icon,
                            shortcutDisplay: "↵",
                            perform: spec.perform
                        )
                    )
                )
            }
        }

        return results
    }
}
