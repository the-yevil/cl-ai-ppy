import AppKit

/// Pure AppKit bootstrap for cl(AI)ppy (avoids SwiftUI's implicit `Settings { EmptyView() }`
/// window popping up when launching or reopening the app from Spotlight / Finder).
@MainActor
enum ClAIppyApp {
    private static var strongDelegate: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        strongDelegate = delegate
        app.delegate = delegate
        app.run()
    }
}
