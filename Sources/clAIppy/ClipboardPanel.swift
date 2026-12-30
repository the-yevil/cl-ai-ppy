import AppKit

enum LauncherPresentationMode: Equatable {
    case centeredPalette
    case menuBarPopover

    var size: NSSize {
        switch self {
        case .centeredPalette:
            return NSSize(width: 680, height: 468)
        case .menuBarPopover:
            return NSSize(width: 416, height: 550)
        }
    }
}

final class ClipboardPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
