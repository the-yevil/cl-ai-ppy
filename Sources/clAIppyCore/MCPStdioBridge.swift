import Foundation

/// Headless stdio-to-HTTP JSON-RPC 2.0 bridge invoked via `clAIppy --mcp`.
/// Lets stdio-based MCP clients talk directly to the running cl(AI)ppy loopback server.
public enum MCPStdioBridge {
    public static func run(
        discoveryFileURL: URL = AgentServerManager.defaultDiscoveryFileURL()
    ) -> Never {
        let env = ProcessInfo.processInfo.environment

        func resolveConfig() -> (url: String, token: String)? {
            if let envURL = env["CLAIPPY_URL"], let envToken = env["CLAIPPY_TOKEN"],
               !envURL.isEmpty, !envToken.isEmpty {
                return (envURL, envToken)
            }
            guard let data = try? Data(contentsOf: discoveryFileURL),
                  let info = try? JSONDecoder().decode(AgentServerDiscoveryInfo.self, from: data) else {
                return nil
            }
            return (info.url, info.token)
        }

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            guard let requestData = trimmed.data(using: .utf8) else { continue }
            let parsedID: Any? = (try? JSONSerialization.jsonObject(with: requestData) as? [String: Any])?["id"]

            guard let config = resolveConfig(),
                  let endpoint = URL(string: "\(config.url)/mcp") else {
                if let parsedID {
                    writeJSONError(
                        id: parsedID,
                        code: -32000,
                        message: "cl(AI)ppy Agent Server is not running. Open cl(AI)ppy and enable Agent Server."
                    )
                }
                continue
            }

            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
            request.httpBody = requestData
            request.timeoutInterval = 10

            let responseResult = sendSynchronous(request)
            switch responseResult {
            case .success(let (data, statusCode)):
                if statusCode == 202 || data.isEmpty {
                    // Notification acknowledged; no stdout reply required.
                    continue
                }
                if let text = String(data: data, encoding: .utf8) {
                    let singleLine = text.replacingOccurrences(of: "\n", with: " ")
                    FileHandle.standardOutput.write(Data((singleLine + "\n").utf8))
                    fflush(stdout)
                }
            case .failure(let error):
                if let parsedID {
                    writeJSONError(
                        id: parsedID,
                        code: -32001,
                        message: "Failed to reach cl(AI)ppy Agent Server: \(error.localizedDescription)"
                    )
                }
            }
        }

        exit(0)
    }

    private static func sendSynchronous(_ request: URLRequest) -> Result<(Data, Int), Error> {
        let semaphore = DispatchSemaphore(value: 0)
        final class ResultBox: @unchecked Sendable {
            var result: Result<(Data, Int), Error> = .failure(URLError(.unknown))
        }
        let box = ResultBox()

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                box.result = .failure(error)
            } else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                box.result = .success((data ?? Data(), status))
            }
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()
        return box.result
    }

    private static func writeJSONError(id: Any, code: Int, message: String) {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
           let text = String(data: data, encoding: .utf8) {
            FileHandle.standardOutput.write(Data((text + "\n").utf8))
            fflush(stdout)
        }
    }
}
