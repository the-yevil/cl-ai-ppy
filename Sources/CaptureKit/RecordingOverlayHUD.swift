import AppKit
import Foundation

/// Floating Gifox-style red recording frame + compact Stop/Timer HUD pill.
/// Excluded from ScreenCaptureKit via window IDs so it never appears inside the exported GIF.
@MainActor
public final class RecordingOverlayHUD {
    private var borderWindow: NSPanel?
    private var controlWindow: NSPanel?
    private var timerLabel: NSTextField?
    private var onStop: (() -> Void)?

    public init() {}

    public var windowIDs: Set<CGWindowID> {
        var ids: Set<CGWindowID> = []
        if let n = borderWindow?.windowNumber, n > 0 { ids.insert(CGWindowID(n)) }
        if let n = controlWindow?.windowNumber, n > 0 { ids.insert(CGWindowID(n)) }
        return ids
    }

    public func show(around cocoaRect: CGRect, onStop: @escaping () -> Void) {
        hide()
        self.onStop = onStop

        // 1. Click-through red outline around the captured region
        let borderFrame = cocoaRect.insetBy(dx: -3, dy: -3)
        let border = NSPanel(
            contentRect: borderFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        border.isFloatingPanel = true
        border.level = .statusBar
        border.isOpaque = false
        border.backgroundColor = .clear
        border.hasShadow = false
        border.ignoresMouseEvents = true
        border.hidesOnDeactivate = false
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        border.contentView = RecordingBorderView(frame: NSRect(origin: .zero, size: borderFrame.size))
        border.orderFrontRegardless()
        borderWindow = border

        // 2. Compact floating pill with live timer + clickable Stop button
        let pillSize = NSSize(width: 174, height: 34)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: cocoaRect.midX, y: cocoaRect.midY)) }
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        var pillX = cocoaRect.midX - pillSize.width / 2
        pillX = max(visible.minX + 8, min(pillX, visible.maxX - pillSize.width - 8))

        var pillY = cocoaRect.minY - pillSize.height - 10
        if pillY < visible.minY + 8 {
            pillY = min(cocoaRect.maxY + 10, visible.maxY - pillSize.height - 8)
        }

        let control = NSPanel(
            contentRect: NSRect(x: pillX, y: pillY, width: pillSize.width, height: pillSize.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        control.isFloatingPanel = true
        control.level = .statusBar
        control.isOpaque = false
        control.backgroundColor = .clear
        control.hasShadow = true
        control.hidesOnDeactivate = false
        control.isMovableByWindowBackground = true
        control.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let container = NSVisualEffectView(frame: NSRect(origin: .zero, size: pillSize))
        container.material = .hudWindow
        container.blendingMode = .behindWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.cornerRadius = 17
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.75
        container.layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.6).cgColor

        let dot = NSView(frame: NSRect(x: 12, y: 12, width: 10, height: 10))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        container.addSubview(dot)

        let label = NSTextField(labelWithString: "REC 0:00")
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        label.frame = NSRect(x: 28, y: 8, width: 76, height: 18)
        container.addSubview(label)
        timerLabel = label

        let stopBtn = NSButton(title: "Stop", target: self, action: #selector(stopClicked))
        stopBtn.bezelStyle = .rounded
        stopBtn.controlSize = .small
        stopBtn.contentTintColor = .systemRed
        stopBtn.frame = NSRect(x: 108, y: 5, width: 56, height: 24)
        container.addSubview(stopBtn)

        control.contentView = container
        control.orderFrontRegardless()
        controlWindow = control
    }

    public func updateElapsed(_ seconds: TimeInterval) {
        let total = max(0, Int(seconds))
        let mins = total / 60
        let secs = total % 60
        timerLabel?.stringValue = String(format: "REC %d:%02d", mins, secs)
    }

    public func hide() {
        borderWindow?.orderOut(nil)
        borderWindow = nil
        controlWindow?.orderOut(nil)
        controlWindow = nil
        timerLabel = nil
        onStop = nil
    }

    @objc private func stopClicked() {
        let handler = onStop
        handler?()
    }
}

private final class RecordingBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()

        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
        path.lineWidth = 2.5
        let pattern: [CGFloat] = [6, 4]
        path.setLineDash(pattern, count: 2, phase: 0)
        NSColor.systemRed.withAlphaComponent(0.92).setStroke()
        path.stroke()
    }
}
