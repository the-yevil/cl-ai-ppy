import Foundation

/// Allows modular feature targets (such as MemoryKit) to expose MCP tools,
/// MCP resources, and semantic clipboard lookup through cl(AI)ppy's loopback Agent Server
/// without circular dependencies.
@MainActor
public protocol ExternalMCPToolProvider: AnyObject {
    var mcpToolDefinitions: [[String: Any]] { get }
    var mcpResourceDefinitions: [[String: Any]] { get }
    func handleMCPTool(name: String, arguments: [String: Any]) -> [String: Any]?
    func readMCPResource(uri: String) -> [String: Any]?
    func semanticClipboardMatches(query: String, limit: Int) -> [(id: UUID, score: Double)]
}

public extension ExternalMCPToolProvider {
    var mcpResourceDefinitions: [[String: Any]] { [] }
    func readMCPResource(uri: String) -> [String: Any]? { nil }
    func semanticClipboardMatches(query: String, limit: Int) -> [(id: UUID, score: Double)] { [] }
}
