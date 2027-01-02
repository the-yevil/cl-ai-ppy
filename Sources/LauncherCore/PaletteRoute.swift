import Foundation

/// Typed navigation destinations inside the unified cl(AI)ppy launcher panel.
public enum PaletteRoute: Equatable, Sendable {
    case root
    case menuBarHub
    case clipboardHistory
    case windowManager
    case ambientAssistant
    case visualMemory(selectedAssetID: UUID?)
    case brainDump
    case todosInbox
    case scriptOutput(title: String, output: String, exitCode: Int32, scriptPath: String)
    case diff
    case aiTransform
    case vault(initialTab: String)
    case ignoredApps
    case settings
}

/// Manages a typed route stack so `Esc` and Back buttons unwind cleanly across all modules.
@MainActor
public final class NavigationController: ObservableObject {
    @Published public private(set) var stack: [PaletteRoute]

    public init(initialRoute: PaletteRoute = .root) {
        self.stack = [initialRoute]
    }

    public var current: PaletteRoute {
        stack.last ?? .root
    }

    public var canPop: Bool {
        stack.count > 1
    }

    public func push(_ route: PaletteRoute) {
        if current == route { return }
        stack.append(route)
    }

    public func replaceTop(with route: PaletteRoute) {
        if stack.isEmpty {
            stack = [route]
        } else {
            stack[stack.count - 1] = route
        }
    }

    @discardableResult
    public func pop() -> Bool {
        guard stack.count > 1 else { return false }
        stack.removeLast()
        return true
    }

    public func reset(to route: PaletteRoute = .root) {
        stack = [route]
    }
}
