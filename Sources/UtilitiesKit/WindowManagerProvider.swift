import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import LauncherCore

public enum WindowPresetCategory: String, CaseIterable, Identifiable, Sendable {
    case halves = "Halves"
    case quarters = "Quarters"
    case thirds = "Thirds"
    case focusAndSize = "Focus & Size"
    case displays = "Displays"

    public var id: String { rawValue }
}

public struct WindowHotKeySpec: Equatable, Sendable {
    public let id: UInt32
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let display: String

    public init(id: UInt32, keyCode: UInt32, modifiers: UInt32, display: String) {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }
}

public struct WindowTargetInfo: Identifiable, Equatable, Sendable {
    public let pid: pid_t
    public let appName: String
    public let bundleIdentifier: String?
    public let windowTitle: String?

    public var id: pid_t { pid }

    public init(pid: pid_t, appName: String, bundleIdentifier: String?, windowTitle: String?) {
        self.pid = pid
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
    }
}

public enum WindowLayoutPreset: String, CaseIterable, Identifiable, Sendable {
    // Halves
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf

    // Quarters
    case topLeftQuarter
    case topRightQuarter
    case bottomLeftQuarter
    case bottomRightQuarter

    // Thirds
    case leftThird
    case centerThird
    case rightOneThird
    case leftTwoThirds
    case rightTwoThirds

    // Focus & Size
    case maximize
    case almostMaximize
    case center
    case makeLarger
    case makeSmaller
    case restore

    // Multi-Display
    case nextDisplay
    case previousDisplay

    public var id: String { rawValue }

    public var category: WindowPresetCategory {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf:
            return .halves
        case .topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter:
            return .quarters
        case .leftThird, .centerThird, .rightOneThird, .leftTwoThirds, .rightTwoThirds:
            return .thirds
        case .maximize, .almostMaximize, .center, .makeLarger, .makeSmaller, .restore:
            return .focusAndSize
        case .nextDisplay, .previousDisplay:
            return .displays
        }
    }

    public var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeftQuarter: return "Top Left"
        case .topRightQuarter: return "Top Right"
        case .bottomLeftQuarter: return "Bottom Left"
        case .bottomRightQuarter: return "Bottom Right"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightOneThird: return "Right Third"
        case .leftTwoThirds: return "Left Two-Thirds"
        case .rightTwoThirds: return "Right Two-Thirds"
        case .maximize: return "Maximize"
        case .almostMaximize: return "Almost Max"
        case .center: return "Center"
        case .makeLarger: return "Make Larger"
        case .makeSmaller: return "Make Smaller"
        case .restore: return "Restore Size"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Prev Display"
        }
    }

    public var subtitle: String {
        switch self {
        case .leftHalf: return "Tile active window to left 50%"
        case .rightHalf: return "Tile active window to right 50%"
        case .topHalf: return "Tile active window to top 50%"
        case .bottomHalf: return "Tile active window to bottom 50%"
        case .topLeftQuarter: return "Snap active window to top-left 25%"
        case .topRightQuarter: return "Snap active window to top-right 25%"
        case .bottomLeftQuarter: return "Snap active window to bottom-left 25%"
        case .bottomRightQuarter: return "Snap active window to bottom-right 25%"
        case .leftThird: return "Tile active window to left 33%"
        case .centerThird: return "Tile active window to center 33%"
        case .rightOneThird: return "Tile active window to right 33%"
        case .leftTwoThirds: return "Tile active window to left 66%"
        case .rightTwoThirds: return "Tile active window to right 66%"
        case .maximize: return "Fill visible screen frame"
        case .almostMaximize: return "Fill 90% centered on screen"
        case .center: return "Resize to 70% and center"
        case .makeLarger: return "Grow active window by 10%"
        case .makeSmaller: return "Shrink active window by 10%"
        case .restore: return "Restore window's frame before last snap"
        case .nextDisplay: return "Send active window to the next screen"
        case .previousDisplay: return "Send active window to the previous screen"
        }
    }

    public var iconName: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .topLeftQuarter: return "rectangle.inset.topleft.filled"
        case .topRightQuarter: return "rectangle.inset.topright.filled"
        case .bottomLeftQuarter: return "rectangle.inset.bottomleft.filled"
        case .bottomRightQuarter: return "rectangle.inset.bottomright.filled"
        case .leftThird: return "rectangle.split.3x1"
        case .centerThird: return "rectangle.center.inset.filled"
        case .rightOneThird: return "sidebar.trailing"
        case .leftTwoThirds: return "sidebar.leading"
        case .rightTwoThirds: return "sidebar.trailing"
        case .maximize: return "rectangle.fill"
        case .almostMaximize: return "rectangle.inset.filled"
        case .center: return "viewfinder"
        case .makeLarger: return "plus.magnifyingglass"
        case .makeSmaller: return "minus.magnifyingglass"
        case .restore: return "arrow.uturn.backward"
        case .nextDisplay: return "display.2"
        case .previousDisplay: return "display.2"
        }
    }

    /// Normalized [0, 1] x [0, 1] (top-left origin) wireframe preview rect for UI layout tiles.
    public var previewNormalizedRect: CGRect {
        switch self {
        case .leftHalf: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeftQuarter: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRightQuarter: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeftQuarter: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRightQuarter: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: return CGRect(x: 0, y: 0, width: 0.34, height: 1)
        case .centerThird: return CGRect(x: 0.33, y: 0, width: 0.34, height: 1)
        case .rightOneThird: return CGRect(x: 0.66, y: 0, width: 0.34, height: 1)
        case .leftTwoThirds: return CGRect(x: 0, y: 0, width: 0.66, height: 1)
        case .rightTwoThirds: return CGRect(x: 0.34, y: 0, width: 0.66, height: 1)
        case .maximize, .nextDisplay, .previousDisplay: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .almostMaximize: return CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        case .center: return CGRect(x: 0.17, y: 0.15, width: 0.66, height: 0.70)
        case .makeLarger: return CGRect(x: 0.06, y: 0.06, width: 0.88, height: 0.88)
        case .makeSmaller: return CGRect(x: 0.24, y: 0.22, width: 0.52, height: 0.56)
        case .restore: return CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64)
        }
    }

    /// Global Ctrl+Option shortcuts (Rectangle / Raycast convention).
    public var hotKeySpec: WindowHotKeySpec? {
        let ctrlOpt = UInt32(controlKey | optionKey)
        let ctrlOptCmd = UInt32(controlKey | optionKey | cmdKey)
        switch self {
        case .leftHalf:
            return WindowHotKeySpec(id: 100, keyCode: UInt32(kVK_LeftArrow), modifiers: ctrlOpt, display: "⌃⌥←")
        case .rightHalf:
            return WindowHotKeySpec(id: 101, keyCode: UInt32(kVK_RightArrow), modifiers: ctrlOpt, display: "⌃⌥→")
        case .topHalf:
            return WindowHotKeySpec(id: 102, keyCode: UInt32(kVK_UpArrow), modifiers: ctrlOpt, display: "⌃⌥↑")
        case .bottomHalf:
            return WindowHotKeySpec(id: 103, keyCode: UInt32(kVK_DownArrow), modifiers: ctrlOpt, display: "⌃⌥↓")
        case .maximize:
            return WindowHotKeySpec(id: 104, keyCode: UInt32(kVK_Return), modifiers: ctrlOpt, display: "⌃⌥↵")
        case .almostMaximize:
            return WindowHotKeySpec(id: 105, keyCode: UInt32(kVK_ANSI_A), modifiers: ctrlOpt, display: "⌃⌥A")
        case .center:
            return WindowHotKeySpec(id: 106, keyCode: UInt32(kVK_ANSI_C), modifiers: ctrlOpt, display: "⌃⌥C")
        case .restore:
            return WindowHotKeySpec(id: 107, keyCode: UInt32(kVK_Delete), modifiers: ctrlOpt, display: "⌃⌥⌫")
        case .topLeftQuarter:
            return WindowHotKeySpec(id: 108, keyCode: UInt32(kVK_ANSI_U), modifiers: ctrlOpt, display: "⌃⌥U")
        case .topRightQuarter:
            return WindowHotKeySpec(id: 109, keyCode: UInt32(kVK_ANSI_I), modifiers: ctrlOpt, display: "⌃⌥I")
        case .bottomLeftQuarter:
            return WindowHotKeySpec(id: 110, keyCode: UInt32(kVK_ANSI_J), modifiers: ctrlOpt, display: "⌃⌥J")
        case .bottomRightQuarter:
            return WindowHotKeySpec(id: 111, keyCode: UInt32(kVK_ANSI_K), modifiers: ctrlOpt, display: "⌃⌥K")
        case .leftThird:
            return WindowHotKeySpec(id: 112, keyCode: UInt32(kVK_ANSI_D), modifiers: ctrlOpt, display: "⌃⌥D")
        case .centerThird:
            return WindowHotKeySpec(id: 113, keyCode: UInt32(kVK_ANSI_F), modifiers: ctrlOpt, display: "⌃⌥F")
        case .rightOneThird:
            return WindowHotKeySpec(id: 114, keyCode: UInt32(kVK_ANSI_G), modifiers: ctrlOpt, display: "⌃⌥G")
        case .leftTwoThirds:
            return WindowHotKeySpec(id: 115, keyCode: UInt32(kVK_ANSI_E), modifiers: ctrlOpt, display: "⌃⌥E")
        case .rightTwoThirds:
            return WindowHotKeySpec(id: 116, keyCode: UInt32(kVK_ANSI_T), modifiers: ctrlOpt, display: "⌃⌥T")
        case .makeLarger:
            return WindowHotKeySpec(id: 117, keyCode: UInt32(kVK_ANSI_Equal), modifiers: ctrlOpt, display: "⌃⌥=")
        case .makeSmaller:
            return WindowHotKeySpec(id: 118, keyCode: UInt32(kVK_ANSI_Minus), modifiers: ctrlOpt, display: "⌃⌥-")
        case .nextDisplay:
            return WindowHotKeySpec(id: 119, keyCode: UInt32(kVK_RightArrow), modifiers: ctrlOptCmd, display: "⌃⌥⌘→")
        case .previousDisplay:
            return WindowHotKeySpec(id: 120, keyCode: UInt32(kVK_LeftArrow), modifiers: ctrlOptCmd, display: "⌃⌥⌘←")
        }
    }

    public var shortcutDisplay: String {
        hotKeySpec?.display ?? ""
    }

    public var keywords: [String] {
        ["window", "tile", "snap", "resize", "layout", rawValue] + extraKeywords
    }

    private var extraKeywords: [String] {
        switch self {
        case .leftHalf: return ["left", "half", "split"]
        case .rightHalf: return ["right", "half", "split"]
        case .topHalf: return ["top", "upper", "half"]
        case .bottomHalf: return ["bottom", "lower", "half"]
        case .topLeftQuarter: return ["top", "left", "quarter", "corner"]
        case .topRightQuarter: return ["top", "right", "quarter", "corner"]
        case .bottomLeftQuarter: return ["bottom", "left", "quarter", "corner"]
        case .bottomRightQuarter: return ["bottom", "right", "quarter", "corner"]
        case .leftThird: return ["left", "third", "33", "column"]
        case .centerThird: return ["center", "middle", "third", "33", "column"]
        case .rightOneThird: return ["right", "one third", "third", "33", "narrow"]
        case .leftTwoThirds: return ["left", "two thirds", "66", "wide"]
        case .rightTwoThirds: return ["right", "two thirds", "66", "wide"]
        case .maximize: return ["full", "max", "expand", "zoom"]
        case .almostMaximize: return ["almost", "90", "padding"]
        case .center: return ["middle", "center"]
        case .makeLarger: return ["grow", "bigger", "increase", "larger", "expand"]
        case .makeSmaller: return ["shrink", "smaller", "decrease", "reduce"]
        case .restore: return ["undo", "restore", "reset", "previous", "original"]
        case .nextDisplay: return ["monitor", "screen", "display", "next", "move"]
        case .previousDisplay: return ["monitor", "screen", "display", "previous", "prev", "move"]
        }
    }

    /// Computes the target Accessibility (top-left origin) frame for a screen's Cocoa visibleFrame.
    public func targetAXFrame(
        visibleFrame: CGRect,
        primaryScreenHeight: CGFloat,
        currentAXFrame: CGRect? = nil,
        gap: CGFloat = 0
    ) -> CGRect {
        let g = max(0, gap)
        let axTop = primaryScreenHeight - visibleFrame.maxY
        let usableX = visibleFrame.minX + g
        let usableY = axTop + g
        let usableW = max(120, visibleFrame.width - g * 2)
        let usableH = max(120, visibleFrame.height - g * 2)
        let halfGap = floor(g / 2)

        switch self {
        case .leftHalf:
            return CGRect(x: usableX, y: usableY, width: floor((usableW - g) / 2), height: usableH)
        case .rightHalf:
            let leftW = floor((usableW - g) / 2)
            return CGRect(x: usableX + leftW + g, y: usableY, width: usableW - leftW - g, height: usableH)
        case .topHalf:
            return CGRect(x: usableX, y: usableY, width: usableW, height: floor((usableH - g) / 2))
        case .bottomHalf:
            let topH = floor((usableH - g) / 2)
            return CGRect(x: usableX, y: usableY + topH + g, width: usableW, height: usableH - topH - g)

        case .topLeftQuarter:
            return CGRect(
                x: usableX,
                y: usableY,
                width: floor((usableW - g) / 2),
                height: floor((usableH - g) / 2)
            )
        case .topRightQuarter:
            let leftW = floor((usableW - g) / 2)
            return CGRect(
                x: usableX + leftW + g,
                y: usableY,
                width: usableW - leftW - g,
                height: floor((usableH - g) / 2)
            )
        case .bottomLeftQuarter:
            let topH = floor((usableH - g) / 2)
            return CGRect(
                x: usableX,
                y: usableY + topH + g,
                width: floor((usableW - g) / 2),
                height: usableH - topH - g
            )
        case .bottomRightQuarter:
            let leftW = floor((usableW - g) / 2)
            let topH = floor((usableH - g) / 2)
            return CGRect(
                x: usableX + leftW + g,
                y: usableY + topH + g,
                width: usableW - leftW - g,
                height: usableH - topH - g
            )

        case .leftThird:
            let thirdW = floor((usableW - g * 2) / 3)
            return CGRect(x: usableX, y: usableY, width: thirdW, height: usableH)
        case .centerThird:
            let thirdW = floor((usableW - g * 2) / 3)
            return CGRect(x: usableX + thirdW + g, y: usableY, width: thirdW, height: usableH)
        case .rightOneThird:
            let twoThirdsW = floor(usableW * (2.0 / 3.0))
            let startX = usableX + twoThirdsW + halfGap
            return CGRect(x: startX, y: usableY, width: max(120, usableX + usableW - startX), height: usableH)
        case .leftTwoThirds:
            return CGRect(x: usableX, y: usableY, width: floor(usableW * (2.0 / 3.0)) - halfGap, height: usableH)
        case .rightTwoThirds:
            let thirdW = floor((usableW - g * 2) / 3)
            let startX = usableX + thirdW + g
            return CGRect(x: startX, y: usableY, width: max(120, usableX + usableW - startX), height: usableH)

        case .maximize, .nextDisplay, .previousDisplay:
            return CGRect(x: usableX, y: usableY, width: usableW, height: usableH)

        case .almostMaximize:
            let nw = floor(usableW * 0.9)
            let nh = floor(usableH * 0.9)
            return CGRect(
                x: usableX + floor((usableW - nw) / 2),
                y: usableY + floor((usableH - nh) / 2),
                width: nw,
                height: nh
            )

        case .center:
            let nw = floor(usableW * 0.7)
            let nh = floor(usableH * 0.72)
            return CGRect(
                x: usableX + floor((usableW - nw) / 2),
                y: usableY + floor((usableH - nh) / 2),
                width: nw,
                height: nh
            )

        case .makeLarger:
            let base = currentAXFrame ?? CGRect(x: usableX, y: usableY, width: floor(usableW * 0.7), height: floor(usableH * 0.7))
            let deltaW = max(60, floor(usableW * 0.08))
            let deltaH = max(50, floor(usableH * 0.08))
            let newW = min(usableW, base.width + deltaW)
            let newH = min(usableH, base.height + deltaH)
            let newX = min(max(usableX, base.origin.x - floor((newW - base.width) / 2)), usableX + usableW - newW)
            let newY = min(max(usableY, base.origin.y - floor((newH - base.height) / 2)), usableY + usableH - newH)
            return CGRect(x: newX, y: newY, width: newW, height: newH)

        case .makeSmaller:
            let base = currentAXFrame ?? CGRect(x: usableX, y: usableY, width: usableW, height: usableH)
            let deltaW = max(60, floor(usableW * 0.08))
            let deltaH = max(50, floor(usableH * 0.08))
            let newW = max(320, base.width - deltaW)
            let newH = max(240, base.height - deltaH)
            let newX = min(max(usableX, base.origin.x + floor((base.width - newW) / 2)), usableX + usableW - newW)
            let newY = min(max(usableY, base.origin.y + floor((base.height - newH) / 2)), usableY + usableH - newH)
            return CGRect(x: newX, y: newY, width: newW, height: newH)

        case .restore:
            return currentAXFrame ?? CGRect(x: usableX, y: usableY, width: usableW, height: usableH)
        }
    }
}

/// Core macOS Accessibility Window Management service supporting Halves, Quarters, Thirds,
/// Focus/Size, Restore/Undo, Window Gaps, Multi-Display moves, and Global Shortcuts.
@MainActor
public final class WindowManagerService: ObservableObject {
    private static let shortcutsEnabledKey = "com.claippy.windowManager.globalShortcutsEnabled"
    private static let windowGapKey = "com.claippy.windowManager.windowGap"

    @Published public private(set) var globalShortcutsEnabled: Bool
    @Published public private(set) var windowGap: CGFloat
    @Published public private(set) var hasAccessibilityPermission: Bool
    @Published public private(set) var lastStatusMessage: String?
    @Published public private(set) var canRestore: Bool = false

    public var onGlobalShortcutsChanged: (@MainActor (Bool) -> Void)?

    private let userDefaults: UserDefaults
    private var previousFrames: [pid_t: CGRect] = [:]

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if userDefaults.object(forKey: Self.shortcutsEnabledKey) == nil {
            self.globalShortcutsEnabled = true
        } else {
            self.globalShortcutsEnabled = userDefaults.bool(forKey: Self.shortcutsEnabledKey)
        }
        let storedGap = userDefaults.double(forKey: Self.windowGapKey)
        self.windowGap = CGFloat(max(0, min(storedGap, 24)))
        self.hasAccessibilityPermission = AXIsProcessTrusted()
    }

    public func refreshAccessibilityPermission() {
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    public func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshAccessibilityPermission()
    }

    public func setGlobalShortcutsEnabled(_ enabled: Bool) {
        globalShortcutsEnabled = enabled
        userDefaults.set(enabled, forKey: Self.shortcutsEnabledKey)
        onGlobalShortcutsChanged?(enabled)
    }

    public func setWindowGap(_ gap: CGFloat) {
        let clamped = max(0, min(gap, 24))
        windowGap = clamped
        userDefaults.set(Double(clamped), forKey: Self.windowGapKey)
    }

    /// Lists regular running macOS apps (excluding clAIppy itself) with their focused window title if accessible.
    public func runningWindowTargets() -> [WindowTargetInfo] {
        let myBundleID = Bundle.main.bundleIdentifier
        let trusted = AXIsProcessTrusted()
        return NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular
                    && !app.isTerminated
                    && app.bundleIdentifier != myBundleID
                    && (app.localizedName?.isEmpty == false)
            }
            .map { app in
                let title = trusted ? Self.focusedWindowTitle(for: app.processIdentifier) : nil
                return WindowTargetInfo(
                    pid: app.processIdentifier,
                    appName: app.localizedName ?? "App",
                    bundleIdentifier: app.bundleIdentifier,
                    windowTitle: title
                )
            }
            .sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    public func apply(
        preset: WindowLayoutPreset,
        toPID pid: pid_t
    ) -> CommandExecutionResult {
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            return .error("Target application is no longer running.")
        }
        return apply(preset: preset, to: app)
    }

    @discardableResult
    public func apply(
        preset: WindowLayoutPreset,
        to targetApp: NSRunningApplication?
    ) -> CommandExecutionResult {
        refreshAccessibilityPermission()
        guard hasAccessibilityPermission else {
            requestAccessibilityPermission()
            lastStatusMessage = "Accessibility permission required."
            return .error("Accessibility permission required to move windows.")
        }

        let resolvedApp: NSRunningApplication? = {
            if let targetApp, !targetApp.isTerminated,
               targetApp.bundleIdentifier != Bundle.main.bundleIdentifier {
                return targetApp
            }
            let front = NSWorkspace.shared.frontmostApplication
            if let front, front.bundleIdentifier != Bundle.main.bundleIdentifier {
                return front
            }
            return nil
        }()

        guard let app = resolvedApp else {
            lastStatusMessage = "No active target window found."
            return .error("No active target window found.")
        }

        let pid = app.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)
        guard let axWindow = Self.resolveWindowElement(for: axApp) else {
            let msg = "No resizable window found for \(app.localizedName ?? "app")."
            lastStatusMessage = msg
            return .error(msg)
        }

        let screens = NSScreen.screens
        guard let primaryScreen = screens.first else {
            return .error("No display detected.")
        }

        let currentRect = Self.currentAXFrame(of: axWindow)
        let targetFrame: CGRect

        if preset == .restore {
            guard let saved = previousFrames.removeValue(forKey: pid) else {
                canRestore = !previousFrames.isEmpty
                lastStatusMessage = "No previous frame saved for \(app.localizedName ?? "window")."
                return .keepOpen(toast: lastStatusMessage)
            }
            canRestore = !previousFrames.isEmpty
            targetFrame = saved
        } else {
            if previousFrames[pid] == nil && currentRect.width > 50 && currentRect.height > 50 {
                previousFrames[pid] = currentRect
                canRestore = true
            }

            let currentScreen = Self.screenContaining(
                axRect: currentRect,
                primaryHeight: primaryScreen.frame.height,
                screens: screens
            ) ?? NSScreen.main ?? primaryScreen

            let targetScreen: NSScreen
            if preset == .nextDisplay, screens.count > 1,
               let idx = screens.firstIndex(of: currentScreen) {
                targetScreen = screens[(idx + 1) % screens.count]
            } else if preset == .previousDisplay, screens.count > 1,
                      let idx = screens.firstIndex(of: currentScreen) {
                targetScreen = screens[(idx - 1 + screens.count) % screens.count]
            } else {
                targetScreen = currentScreen
            }

            targetFrame = preset.targetAXFrame(
                visibleFrame: targetScreen.visibleFrame,
                primaryScreenHeight: primaryScreen.frame.height,
                currentAXFrame: currentRect,
                gap: windowGap
            )
        }

        Self.setAXFrame(targetFrame, on: axWindow)
        app.activate(options: [])
        lastStatusMessage = "\(app.localizedName ?? "Window") → \(preset.title)"
        return .dismiss
    }

    // MARK: - AXUIElement Helpers

    private static func resolveWindowElement(for axApp: AXUIElement) -> AXUIElement? {
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
           let win = focusedRef {
            return (win as! AXUIElement)
        }
        var mainRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &mainRef) == .success,
           let win = mainRef {
            return (win as! AXUIElement)
        }
        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let list = windowsRef as? [AXUIElement],
           let first = list.first {
            return first
        }
        return nil
    }

    private static func focusedWindowTitle(for pid: pid_t) -> String? {
        let axApp = AXUIElementCreateApplication(pid)
        guard let window = resolveWindowElement(for: axApp) else { return nil }
        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef) == .success,
              let title = titleRef as? String,
              !title.isEmpty else {
            return nil
        }
        return title
    }

    private static func setAXFrame(_ frame: CGRect, on window: AXUIElement) {
        var origin = frame.origin
        var size = frame.size
        if let posValue = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        // Re-apply origin & size after initial move to prevent macOS display-clamp drift
        if let posValue = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        }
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

/// Provides Raycast/Rectangle-style keyboard window tiling commands via macOS Accessibility (AXUIElement).
public final class WindowManagerProvider: CommandProvider, @unchecked Sendable {
    public static let providerID = "utilities.windowManager"

    public let id: String = WindowManagerProvider.providerID
    public let displayName: String = "Window Management"
    public let icon: CommandIcon = .sfSymbol("macwindow.on.rectangle")
    public let priority: Int = 58

    private let service: WindowManagerService
    private let targetAppProvider: @MainActor @Sendable () -> NSRunningApplication?
    private let onOpenWindowManager: (@MainActor @Sendable () -> Void)?

    @MainActor
    public init(
        service: WindowManagerService = WindowManagerService(),
        targetAppProvider: @escaping @MainActor @Sendable () -> NSRunningApplication?,
        onOpenWindowManager: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.service = service
        self.targetAppProvider = targetAppProvider
        self.onOpenWindowManager = onOpenWindowManager
    }

    public func results(for query: String) async -> [CommandItem] {
        await MainActor.run {
            buildResults(for: query)
        }
    }

    @MainActor
    private func buildResults(for query: String) -> [CommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [CommandItem] = []

        if let openHandler = onOpenWindowManager {
            let wmKeywords = ["window", "manager", "tile", "snap", "layout", "rectangle", "split", "quarters", "thirds"]
            if trimmed.isEmpty {
                items.append(
                    CommandItem(
                        id: "window.openManager",
                        providerID: id,
                        sectionTitle: "Window Management",
                        title: "Window Manager",
                        subtitle: "Visual layout grid, halves, quarters, thirds & ⌃⌥ shortcuts",
                        keywords: wmKeywords,
                        icon: .sfSymbol("macwindow.on.rectangle"),
                        badge: "⌃⌥←→",
                        score: 96,
                        primaryAction: CommandAction(
                            id: "window.openManager.go",
                            title: "Open Window Manager",
                            icon: "macwindow.on.rectangle",
                            shortcutDisplay: "↵"
                        ) {
                            openHandler()
                            return .keepOpen(toast: nil)
                        }
                    )
                )
            } else if let m = FuzzyMatcher.bestScore(
                query: trimmed,
                title: "Window Manager",
                subtitle: "Visual layout grid, halves, quarters, thirds & shortcuts",
                keywords: wmKeywords
            ) {
                items.append(
                    CommandItem(
                        id: "window.openManager",
                        providerID: id,
                        sectionTitle: "Window Management",
                        title: "Window Manager",
                        subtitle: "Visual layout grid, halves, quarters, thirds & ⌃⌥ shortcuts",
                        keywords: wmKeywords,
                        icon: .sfSymbol("macwindow.on.rectangle"),
                        badge: "⌃⌥←→",
                        score: m.score + 20,
                        matchedTitleOffsets: m.titleOffsets,
                        primaryAction: CommandAction(
                            id: "window.openManager.go",
                            title: "Open Window Manager",
                            icon: "macwindow.on.rectangle",
                            shortcutDisplay: "↵"
                        ) {
                            openHandler()
                            return .keepOpen(toast: nil)
                        }
                    )
                )
            }
        }

        if trimmed.isEmpty {
            items.append(contentsOf: [WindowLayoutPreset.leftHalf, .maximize].map { preset in
                makeCommandItem(for: preset, score: 15, matchedOffsets: [])
            })
            return items
        }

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

    @MainActor
    private func makeCommandItem(
        for preset: WindowLayoutPreset,
        score: Double,
        matchedOffsets: [Int]
    ) -> CommandItem {
        let appProvider = targetAppProvider
        let svc = service
        let action = CommandAction(
            id: "window.\(preset.rawValue)",
            title: preset.title,
            subtitle: preset.subtitle,
            icon: preset.iconName,
            shortcutDisplay: preset.shortcutDisplay.isEmpty ? "↵" : preset.shortcutDisplay
        ) {
            svc.apply(preset: preset, to: appProvider())
        }

        return CommandItem(
            id: "window.\(preset.rawValue)",
            providerID: id,
            sectionTitle: "Window Management",
            title: preset.title,
            subtitle: preset.subtitle,
            keywords: preset.keywords,
            icon: .sfSymbol(preset.iconName),
            badge: preset.shortcutDisplay.isEmpty ? "Window" : preset.shortcutDisplay,
            score: score,
            matchedTitleOffsets: matchedOffsets,
            preview: .keyValue(
                title: preset.title,
                subtitle: preset.subtitle,
                pairs: [
                    PreviewKeyValue(label: "Shortcut", value: preset.shortcutDisplay.isEmpty ? "—" : preset.shortcutDisplay),
                    PreviewKeyValue(label: "Category", value: preset.category.rawValue),
                    PreviewKeyValue(label: "Window Gap", value: "\(Int(svc.windowGap)) px"),
                    PreviewKeyValue(label: "Permission", value: AXIsProcessTrusted() ? "Accessibility Ready" : "Accessibility Required"),
                ]
            ),
            primaryAction: action
        )
    }
}
