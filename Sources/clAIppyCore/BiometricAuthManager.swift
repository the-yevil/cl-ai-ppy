import Foundation
import LocalAuthentication

public protocol BiometricAuthenticator: Sendable {
    func authenticate(reason: String) async throws -> Bool
}

/// Uses macOS LocalAuthentication (`deviceOwnerAuthentication`), which prompts for Touch ID
/// or Apple Watch and automatically falls back to the user's macOS login/sudo password.
public final class SystemBiometricAuthenticator: BiometricAuthenticator {
    public init() {}

    public func authenticate(reason: String) async throws -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        return try await context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: reason
        )
    }
}

/// Deterministic authenticator for unit tests.
public final class MockBiometricAuthenticator: BiometricAuthenticator, @unchecked Sendable {
    public var shouldSucceed: Bool
    public private(set) var lastReason: String?

    public init(shouldSucceed: Bool = true) {
        self.shouldSucceed = shouldSucceed
    }

    public func authenticate(reason: String) async throws -> Bool {
        lastReason = reason
        return shouldSucceed
    }
}

@MainActor
public final class BiometricAuthManager: ObservableObject {
    @Published public private(set) var isAuthenticating: Bool = false
    @Published public private(set) var lastError: String?

    private let authenticator: BiometricAuthenticator

    public init(authenticator: BiometricAuthenticator = SystemBiometricAuthenticator()) {
        self.authenticator = authenticator
    }

    public func authenticate(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        do {
            let success = try await authenticator.authenticate(reason: reason)
            if !success {
                lastError = "Authentication cancelled."
            }
            return success
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel:
                lastError = nil
            default:
                lastError = error.localizedDescription
            }
            return false
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }
}
