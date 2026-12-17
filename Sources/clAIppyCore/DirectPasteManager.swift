import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

@MainActor
public final class DirectPasteManager: ObservableObject {
    private static let enabledKey = "com.claippy.directPasteEnabled"

    @Published public private(set) var isEnabled: Bool
    @Published public private(set) var hasAccessibilityPermission: Bool

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.hasAccessibilityPermission = AXIsProcessTrusted()
        self.isEnabled = userDefaults.bool(forKey: Self.enabledKey)
    }

    public var isReadyToPaste: Bool {
        isEnabled && hasAccessibilityPermission
    }

    public func refreshPermission() {
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    public func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        userDefaults.set(enabled, forKey: Self.enabledKey)

        if enabled {
            refreshPermission()
            if !hasAccessibilityPermission {
                requestAccessibilityPermission()
            }
        }
    }

    public func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshPermission()
    }

    public func pasteIntoApplication(_ targetApp: NSRunningApplication?) {
        refreshPermission()
        guard isReadyToPaste else { return }

        if let targetApp, !targetApp.isTerminated {
            targetApp.activate(options: [])
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            Self.sendCommandV()
        }
    }

    nonisolated private static func sendCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyCode = CGKeyCode(kVK_ANSI_V)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cgAnnotatedSessionEventTap)
        keyUp.post(tap: .cgAnnotatedSessionEventTap)
    }
}
