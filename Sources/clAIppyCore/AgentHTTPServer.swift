import Foundation
import LauncherCore
@preconcurrency import Network
import Security

public struct AgentServerDiscoveryInfo: Codable, Equatable, Sendable {
    public let url: String
    public let port: UInt16
    public let token: String

    public init(url: String, port: UInt16, token: String) {
        self.url = url
        self.port = port
        self.token = token
    }
}

@MainActor
public final class AgentServerManager: ObservableObject {
    public static let defaultPort: UInt16 = 41923

    private static let enabledKey = "com.claippy.agentServerEnabled"
    private static let portKey = "com.claippy.agentServerPort"
    private static let tokenKey = "com.claippy.agentServerToken"

    @Published public private(set) var isEnabled: Bool
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var port: UInt16
    @Published public private(set) var bearerToken: String
    @Published public private(set) var requestCount: Int = 0
    @Published public private(set) var lastError: String?

    private let clipboardManager: ClipboardManager
    private let secretVault: SecretVaultManager
    private lazy var router = AgentServerRouter(
        clipboardManager: clipboardManager,
        secretVault: secretVault,
        tokenProvider: { [weak self] in self?.bearerToken ?? "" }
    )
    private let userDefaults: UserDefaults
    private let discoveryFileURL: URL?
    private let queue = DispatchQueue(label: "com.claippy.agent-server", qos: .userInitiated)
    private var listener: NWListener?

    public init(
        clipboardManager: ClipboardManager,
        secretVault: SecretVaultManager,
        userDefaults: UserDefaults = .standard,
        discoveryFileURL: URL? = AgentServerManager.defaultDiscoveryFileURL(),
        autoStartIfEnabled: Bool = true
    ) {
        self.clipboardManager = clipboardManager
        self.secretVault = secretVault
        self.userDefaults = userDefaults
        self.discoveryFileURL = discoveryFileURL

        let storedPort = userDefaults.integer(forKey: Self.portKey)
        let resolvedPort: UInt16 = (storedPort >= 1024 && storedPort <= 65535)
            ? UInt16(storedPort)
            : Self.defaultPort
        self.port = resolvedPort

        if let existingToken = userDefaults.string(forKey: Self.tokenKey), !existingToken.isEmpty {
            self.bearerToken = existingToken
        } else {
            let fresh = Self.generateToken()
            userDefaults.set(fresh, forKey: Self.tokenKey)
            self.bearerToken = fresh
        }

        self.isEnabled = userDefaults.bool(forKey: Self.enabledKey)

        if autoStartIfEnabled && isEnabled {
            start()
        }
    }

    public var baseURLString: String {
        "http://127.0.0.1:\(port)"
    }

    public var totalMCPToolCount: Int {
        router.totalMCPToolCount
    }

    public var totalMCPResourceCount: Int {
        router.totalMCPResourceCount
    }

    public func registerExternalMCPProvider(_ provider: any ExternalMCPToolProvider) {
        router.registerExternalMCPProvider(provider)
    }

    public func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        userDefaults.set(enabled, forKey: Self.enabledKey)
        if enabled {
            start()
        } else {
            stop()
        }
    }

    public func start() {
        guard listener == nil else { return }
        lastError = nil

        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                lastError = "Invalid port \(port)."
                return
            }
            // Bind strictly to IPv4 loopback (127.0.0.1).
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

            let newListener = try NWListener(using: parameters)
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.handleListenerState(state)
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            newListener.start(queue: queue)
            self.listener = newListener
        } catch {
            lastError = error.localizedDescription
            isRunning = false
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        removeDiscoveryFile()
    }

    public func rotateToken() {
        let fresh = Self.generateToken()
        bearerToken = fresh
        userDefaults.set(fresh, forKey: Self.tokenKey)
        if isRunning {
            writeDiscoveryFile()
        }
    }

    // MARK: - Config Snippets

    public func mcpHTTPConfigSnippet() -> String {
        """
        {
          "mcpServers": {
            "clAIppy": {
              "url": "\(baseURLString)/mcp",
              "headers": {
                "Authorization": "Bearer \(bearerToken)"
              }
            }
          }
        }
        """
    }

    public func mcpStdioConfigSnippet(executablePath: String? = nil) -> String {
        let binaryPath = executablePath
            ?? Bundle.main.executableURL?.path
            ?? "/Applications/clAIppy.app/Contents/MacOS/clAIppy"
        return """
        {
          "mcpServers": {
            "clAIppy": {
              "command": "\(binaryPath)",
              "args": ["--mcp"]
            }
          }
        }
        """
    }

    public func curlExampleSnippet() -> String {
        """
        curl -H "Authorization: Bearer \(bearerToken)" "\(baseURLString)/v1/history?limit=10"
        """
    }

    // MARK: - Connection Handling

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            if let assignedPort = listener?.port?.rawValue, assignedPort > 0 {
                port = assignedPort
            }
            isRunning = true
            lastError = nil
            writeDiscoveryFile()
        case .failed(let error):
            lastError = error.localizedDescription
            isRunning = false
            listener?.cancel()
            listener = nil
            removeDiscoveryFile()
        case .cancelled:
            isRunning = false
            removeDiscoveryFile()
        default:
            break
        }
    }

    nonisolated private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveLoop(on: connection, buffer: Data())
    }

    nonisolated private func receiveLoop(on connection: NWConnection, buffer: Data) {
        let maxRequestBytes = 2 * 1024 * 1024 // 2 MB cap
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }

            if accumulated.count > maxRequestBytes {
                let tooLarge = HTTPResponse.error("Request too large.", statusCode: 413, reason: "Payload Too Large")
                self.sendAndClose(tooLarge, on: connection)
                return
            }

            if Self.hasCompleteHTTPRequest(in: accumulated) || isComplete {
                let finalData = accumulated
                Task { @MainActor [weak self] in
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    let response: HTTPResponse
                    if let request = HTTPRequest.parse(from: finalData) {
                        self.requestCount += 1
                        response = self.router.handle(request)
                    } else {
                        response = .error("Malformed HTTP request.", statusCode: 400, reason: "Bad Request")
                    }
                    self.sendAndClose(response, on: connection)
                }
            } else {
                self.receiveLoop(on: connection, buffer: accumulated)
            }
        }
    }

    nonisolated private func sendAndClose(_ response: HTTPResponse, on connection: NWConnection) {
        let bytes = response.serialized()
        connection.send(content: bytes, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated private static func hasCompleteHTTPRequest(in data: Data) -> Bool {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        guard let headerEnd = data.range(of: separator) else { return false }

        let headerData = data[..<headerEnd.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return true }

        var expectedLength = 0
        for line in headerText.components(separatedBy: "\r\n").dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if key == "content-length" {
                    let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    expectedLength = Int(val) ?? 0
                    break
                }
            }
        }

        let bodyReceived = data.distance(from: headerEnd.upperBound, to: data.endIndex)
        return bodyReceived >= expectedLength
    }

    // MARK: - Discovery File & Token Generation

    nonisolated public static func defaultDiscoveryFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("clAIppy", isDirectory: true)
            .appendingPathComponent("server.json")
    }

    private func writeDiscoveryFile() {
        guard let url = discoveryFileURL else { return }
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

            let info = AgentServerDiscoveryInfo(url: baseURLString, port: port, token: bearerToken)
            let data = try JSONEncoder().encode(info)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Non-fatal: HTTP server still works with explicit Bearer token.
        }
    }

    private func removeDiscoveryFile() {
        guard let url = discoveryFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    nonisolated public static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "")
            + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
}
