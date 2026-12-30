import AppKit
import Foundation

/// Interactive full-screen crosshair region picker (CleanShot / Gifox style).
@MainActor
public final class RegionSelectorOverlay {
    private var windows: [OverlayWindow] = []
    private var continuation: CheckedContinuation<CGRect?, Never>?
    private var keyMonitor: Any?

    public init() {}

    public func selectRegion(prompt: String = "Drag to select region · Esc to cancel") async -> CGRect? {
        await withCheckedContinuation { cont in
            self.continuation = cont
            presentOverlays(prompt: prompt)
        }
    }

    private func presentOverlays(prompt: String) {
        NSCursor.crosshair.push()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.finish(with: nil)
                return nil
            }
            return event
        }

        for screen in NSScreen.screens {
            let win = OverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.ignoresMouseEvents = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let canvas = SelectionCanvasView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                screenOrigin: screen.frame.origin,
                prompt: prompt
            ) { [weak self] selectedRect in
                self?.finish(with: selectedRect)
            }
            win.contentView = canvas
            win.makeKeyAndOrderFront(nil)
            windows.append(win)
        }

        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKey()
    }

    private func finish(with rect: CGRect?) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        NSCursor.pop()
        for win in windows {
            win.orderOut(nil)
        }
        windows.removeAll()

        let cont = continuation
        continuation = nil
        cont?.resume(returning: rect)
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class SelectionCanvasView: NSView {
    private let screenOrigin: CGPoint
    private let prompt: String
    private let onComplete: (CGRect?) -> Void

    private var dragStart: CGPoint?
    private var dragCurrent: CGPoint?

    init(
        frame: NSRect,
        screenOrigin: CGPoint,
        prompt: String,
        onComplete: @escaping (CGRect?) -> Void
    ) {
        self.screenOrigin = screenOrigin
        self.prompt = prompt
        self.onComplete = onComplete
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onComplete(nil)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragStart = point
        dragCurrent = point
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        dragCurrent = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragCurrent = convert(event.locationInWindow, from: nil)
        guard let localRect = currentSelectionRect(),
              localRect.width >= 12,
              localRect.height >= 12 else {
            onComplete(nil)
            return
        }

        let screenRect = CGRect(
            x: screenOrigin.x + localRect.minX,
            y: screenOrigin.y + localRect.minY,
            width: localRect.width,
            height: localRect.height
        )
        onComplete(screenRect)
    }

    private func currentSelectionRect() -> CGRect? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.32).setFill()
        bounds.fill()

        if let selection = currentSelectionRect() {
            NSGraphicsContext.current?.saveGraphicsState()
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSGraphicsContext.current?.restoreGraphicsState()

            NSColor.white.withAlphaComponent(0.95).setStroke()
            let border = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1.5
            border.stroke()

            let dimLabel = "\(Int(selection.width)) × \(Int(selection.height))"
            drawBadge(text: dimLabel, at: CGPoint(x: selection.minX + 6, y: selection.maxY + 8))
        } else {
            drawBadge(
                text: prompt,
                at: CGPoint(x: bounds.midX - 140, y: bounds.maxY - 64)
            )
        }
    }

    private func drawBadge(text: String, at origin: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let size = attrStr.size()
        let rect = CGRect(
            x: min(max(12, origin.x), bounds.maxX - size.width - 28),
            y: min(max(12, origin.y), bounds.maxY - size.height - 20),
            width: size.width + 16,
            height: size.height + 8
        )
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSColor.black.withAlphaComponent(0.75).setFill()
        path.fill()
        attrStr.draw(at: CGPoint(x: rect.minX + 8, y: rect.minY + 4))
    }
}
