import Foundation
import ServiceManagement

@MainActor
public final class LaunchAtLoginManager: ObservableObject {
    @Published public private(set) var isEnabled: Bool = false
    @Published public private(set) var requiresApproval: Bool = false
    @Published public private(set) var lastError: String?

    public let isSupportedInCurrentEnvironment: Bool

    public init(bundleURL: URL = Bundle.main.bundleURL) {
        self.isSupportedInCurrentEnvironment = bundleURL.pathExtension == "app"
        refresh()
    }

    public func refresh() {
        guard isSupportedInCurrentEnvironment else {
            isEnabled = false
            requiresApproval = false
            return
        }

        switch SMAppService.mainApp.status {
        case .enabled:
            isEnabled = true
            requiresApproval = false
        case .requiresApproval:
            isEnabled = true
            requiresApproval = true
        case .notRegistered, .notFound:
            isEnabled = false
            requiresApproval = false
        @unknown default:
            isEnabled = false
            requiresApproval = false
        }
    }

    public func setEnabled(_ enabled: Bool) {
        guard isSupportedInCurrentEnvironment else {
            lastError = "Launch at Login requires running the packaged .app bundle."
            return
        }

        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = error.localizedDescription
        }
        refresh()
    }
}
