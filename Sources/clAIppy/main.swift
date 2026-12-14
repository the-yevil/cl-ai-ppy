import clAIppyCore
import Foundation

if CommandLine.arguments.contains("--mcp") {
    MCPStdioBridge.run()
} else {
    ClAIppyApp.main()
}
