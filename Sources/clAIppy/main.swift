import clAIppyCore
import Foundation

let args = Array(CommandLine.arguments.dropFirst())

if args.contains("--mcp") {
    MCPStdioBridge.run()
} else if args.first == "secret" {
    let code = SecretCLI.run(arguments: Array(args.dropFirst()))
    exit(code)
} else {
    MainActor.assumeIsolated {
        ClAIppyApp.main()
    }
}
