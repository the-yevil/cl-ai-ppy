import Foundation

/// Allows modular feature targets (such as MemoryKit) to expose MCP tools
/// through cl(AI)ppy's loopback Agent Server without circular dependencies.
@MainActor
public protocol ExternalMCPToolProvider: AnyObject {
    var mcpToolDefinitions: [[String: Any]] { get }
    func handleMCPTool(name: String, arguments: [String: Any]) -> [String: Any]?
}
