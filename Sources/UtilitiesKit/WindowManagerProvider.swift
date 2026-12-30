import AppKit
import ApplicationServices
import Foundation
import LauncherCore

public enum WindowLayoutPreset: String, CaseIterable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case maximize
    case almostMaximize
    case center
    case leftTwoThirds
    case rightOneThird
    case nextDisplay

    public var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .maximize: return "Maximize Window"
        case .almostMaximize: return "Almost Maximize"
        case .center: return "Center Window"
        case .leftTwoThirds: return "Left Two-Thirds"
        case .rightOneThird: return "Right One-Third"
        case .nextDisplay: return "Move to Next Display"
        }
    }

    public var subtitle: String {
        switch self {
        case .leftHalf: return "Tile active window to left 50%"
        case .rightHalf: return "Tile active window to right 50%"
        case .topHalf: return "Tile active window to top 50%"
        case .bottomHalf: return "Tile active window to bottom 50%"
        case .maximize: return "Fill visible screen frame"
        case .almostMaximize: return "Fill 90% centered on screen"
        case .center: return "Resize to 70% and center"
        case .leftTwoThirds: return "Tile active window to left 66%"
        case .rightOneThird: return "Tile active window to right 34%"
        case .nextDisplay: return "Send active window to the next screen"
        }
    }

    public var iconName: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .maximize: return "rectangle.fill"
        case .almostMaximize: return "rectangle.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .leftTwoThirds: return "sidebar.leading"
        case .rightOneThird: return "sidebar.trailing"
        case .nextDisplay: return "display.2"
        }
    }

    public var keywords: [String] {
        ["window", "tile", "snap", "resize", rawValue] + extraKeywords
    }

    private var extraKeywords: [String] {
        switch self {
        case .leftHalf: return ["left", "half", "split"]
        case .rightHalf: return ["right", "half", "split"]
        case .topHalf: return ["top", "upper"]
        case .bottomHalf: return ["bottom", "lower"]
        case .maximize: return ["full", "max", "expand"]
        case .almostMaximize: return ["almost", "90"]
        case .center: return ["middle", "center"]
        case .leftTwoThirds: return ["two thirds", "66", "wide"]
        case .rightOneThird: return ["one third", "33", "narrow"]
        case .nextDisplay: return ["monitor", "screen", "display", "next"]
        }
    }

    /// Computes the target Accessibility (top-left origin) frame for a screen's Cocoa visibleFrame.
    public func targetAXFrame(
        visibleFrame: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        let axTop = primaryScreenHeight - visibleFrame.maxY
        let x = visibleFrame.minX
        let w = visibleFrame.width
        let h = visibleFrame.height

        switch self {
        case .leftHalf:
            return CGRect(x: x, y: axTop, width: floor(w / 2), height: h)
        case .rightHalf:
            let half = floor(w / 2)
            return CGRect(x: x + half, y: axTop, width: w - half, height: h)
        case .topHalf:
            return CGRect(x: x, y: axTop, width: w, height: floor(h / 2))
        case .bottomHalf:
            let half = floor(h / 2)
            return CGRect(x: x, y: axTop + half, width: w, height: h - half)
        case .maximize, .nextDisplay:
            return CGRect(x: x, y: axTop, width: w, height: h)
        case .almostMaximize:
            let nw = floor(w * 0.9)
            let nh = floor(h * 0.9)
            return CGRect(
                x: x + floor((w - nw) / 2),
                y: axTop + floor((h - nh) / 2),
                width: nw,
                height: nh
            )
        case .center:
            let nw = floor(w * 0.7)
            let nh = floor(h * 0.72)
            return CGRect(
                x: x + floor((w - nw) / 2),
                y: axTop + floor((h - nh) / 2),
                width: nw,
                height: nh
            )
        case .leftTwoThirds:
            return CGRect(x: x, y: axTop, width: floor(w * (2.0 / 3.0)), height: h)
        case .rightOneThird:
            let leftW = floor(w * (2.0 / 3.0))
            return CGRect(x: x + leftW, y: axTop, width: w - leftW, height: h)
        }
    }
}

/// Provides Raycast-style keyboard window tiling commands via macOS Accessibility (AXUIElement).
public final class WindowManagerProvider: CommandProvider, Sendable {
    public static let providerID = "utilities.windowManager"

    public let id: String = WindowManagerProvider.providerID
    public let displayName: String = "Window Management"
    public let icon: CommandIcon = .sfSymbol("macwindow.on.rectangle")
    public let priority: Int = 55

    private let targetAppProvider: @MainActor @Sendable () -> NSRunningApplication?

    public init(targetAppProvider: @escaping @MainActor @Sendable () -> NSRunningApplication?) {
        self.targetAppProvider = targetAppProvider
    }

    public func results(for query: String) async -> [CommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            // Keep root view uncluttered on empty query; show the 2 most common presets at low score.
            return [WindowLayoutPreset.leftHalf, .maximize].map { preset in
                makeCommandItem(for: preset, score: 10, matchedOffsets: [])
            }
        }

        var items: [CommandItem] = []
        for preset in WindowLayoutPreset.allCases {
            guard let best = FuzzyMatcher.bestScore(
                query: trimmed,
                title: preset.title,
                subtitle: preset.subtitle,
                keywords: preset.keywords
            ) else { continue }

            items.append(
                makeCommandItem(for: preset, score: best.score, matchedOffsets: best.titleOffsets)
            )
        }
        return items
    }

    private func makeCommandItem(
        for preset: WindowLayoutPreset,
        score: Double,
        matchedOffsets: [Int]
    ) -> CommandItem {
        let appProvider = targetAppProvider
        let action = CommandAction(
            id: "window.\(preset.rawValue)",
            title: preset.title,
            subtitle: preset.subtitle,
            icon: preset.iconName,
            shortcutDisplay: "↵"
        ) {
            Self.apply(preset: preset, to: appProvider())
        }

        return CommandItem(
            id: "window.\(preset.rawValue)",
            providerID: id,
            sectionTitle: "Window Management",
            title: preset.title,
            subtitle: preset.subtitle,
            keywords: preset.keywords,
            icon: .sfSymbol(preset.iconName),
            badge: "Window",
            score: score,
            matchedTitleOffsets: matchedOffsets,
            preview: .keyValue(
                title: preset.title,
                subtitle: preset.subtitle,
                pairs: [
                    PreviewKeyValue(label: "Permission", value: AXIsProcessTrusted() ? "Accessibility Ready" : "Accessibility Required"),
                ]
            ),
            primaryAction: action
        )
    }

    @MainActor
    private static func apply(
        preset: WindowLayoutPreset,
        to targetApp: NSRunningApplication?
    ) -> CommandExecutionResult {
        guard AXIsProcessTrusted() else {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return .error("Accessibility permission required to move windows.")
        }

        guard let app = targetApp, !app.isTerminated else {
            return .error("No active target window found.")
        }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var focusedWindowRef: CFTypeRef?
        let copyStatus = AXUIElementCopyAttributeValue(
            axApp,
            kAXFocusedWindowAttribute as CFString,
            &focusedWindowRef
        )
        guard copyStatus == .success, let rawWindow = focusedWindowRef else {
            return .error("Could not access focused window for \(app.localizedName ?? "app").")
        }

        let axWindow = rawWindow as! AXUIElement
        let screens = NSScreen.screens
        guard let primaryScreen = screens.first else {
            return .error("No display detected.")
        }

        let currentRect = currentAXFrame(of: axWindow)
        let currentScreen = screenContaining(axRect: currentRect, primaryHeight: primaryScreen.frame.height, screens: screens)
            ?? NSScreen.main
            ?? primaryScreen

        let targetScreen: NSScreen
        if preset == .nextDisplay, screens.count > 1,
           let idx = screens.firstIndex(of: currentScreen) {
            targetScreen = screens[(idx + 1) % screens.count]
        } else {
            targetScreen = currentScreen
        }

        let targetFrame = preset.targetAXFrame(
            visibleFrame: targetScreen.visibleFrame,
            primaryScreenHeight: primaryScreen.frame.height
        )

        var origin = targetFrame.origin
        var size = targetFrame.size
        if let posValue = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posValue)
        }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(axWindow, kAXSizeAttribute as CFString, sizeValue)
        }
        // Re-apply origin after size change to avoid macOS display-clamp drift
        if let posValue = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(axWindow, kAXPositionAttribute as CFString, posValue)
        }

        app.activate(options: [])
        return .dismiss
    }

    private static func currentAXFrame(of window: AXUIElement) -> CGRect {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        var origin = CGPoint.zero
        var size = CGSize.zero

        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
           let posVal = posRef {
            AXValueGetValue(posVal as! AXValue, .cgPoint, &origin)
        }
        if AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let sizeVal = sizeRef {
            AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        }
        return CGRect(origin: origin, size: size)
    }

    private static func screenContaining(
        axRect: CGRect,
        primaryHeight: CGFloat,
        screens: [NSScreen]
    ) -> NSScreen? {
        let midPoint = CGPoint(
            x: axRect.midX,
            y: primaryHeight - axRect.midY
        )
        return screens.first { $0.frame.contains(midPoint) }
    }
}
