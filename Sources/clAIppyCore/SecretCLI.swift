import Foundation

/// Headless CLI for local programs and scripts to access the cl(AI)ppy macOS Keychain Vault:
/// - `clAIppy secret list`
/// - `clAIppy secret get <NAME>`
/// - `clAIppy secret set <NAME> <VALUE>`
/// - `clAIppy secret delete <NAME>`
public enum SecretCLI {
    public static func run(arguments: [String], store: SecretVaultStore = KeychainSecretVaultStore()) -> Int32 {
        guard let subcommand = arguments.first?.lowercased() else {
            printUsage()
            return 1
        }

        switch subcommand {
        case "list", "ls":
            do {
                let entries = try store.loadAllEntries()
                if entries.isEmpty {
                    print("No secrets stored in cl(AI)ppy Vault.")
                    return 0
                }
                for entry in entries {
                    let summary = entry.summary
                    let notePart = summary.note.map { "  (\($0))" } ?? ""
                    print("\(summary.name)\t\(summary.maskedPreview)\(notePart)")
                }
                return 0
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "get":
            guard arguments.count >= 2 else {
                fputs("Usage: clAIppy secret get <NAME>\n", stderr)
                return 1
            }
            let name = arguments[1]
            do {
                guard let entry = try store.loadEntry(named: name) else {
                    fputs("Error: Secret '\(name)' not found.\n", stderr)
                    return 1
                }
                FileHandle.standardOutput.write(Data(entry.value.utf8))
                if isatty(STDOUT_FILENO) != 0 {
                    FileHandle.standardOutput.write(Data("\n".utf8))
                }
                return 0
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "set":
            guard arguments.count >= 3 else {
                fputs("Usage: clAIppy secret set <NAME> <VALUE>\n", stderr)
                return 1
            }
            let name = arguments[1]
            let value = arguments[2]
            let note = arguments.count >= 4 ? arguments[3] : nil
            do {
                let entry = VaultSecretEntry(name: name, value: value, note: note, updatedAt: Date())
                try store.saveEntry(entry)
                print("Saved '\(name)' (\(entry.summary.maskedPreview)) to cl(AI)ppy Keychain Vault.")
                return 0
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "delete", "rm":
            guard arguments.count >= 2 else {
                fputs("Usage: clAIppy secret delete <NAME>\n", stderr)
                return 1
            }
            let name = arguments[1]
            do {
                try store.deleteEntry(named: name)
                print("Deleted '\(name)' from cl(AI)ppy Keychain Vault.")
                return 0
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                return 1
            }

        default:
            printUsage()
            return 1
        }
    }

    private static func printUsage() {
        fputs("""
        Usage: clAIppy secret <command>
          list                     List stored secret names and masked previews
          get <NAME>               Print raw secret value to stdout (for local scripts/apps)
          set <NAME> <VALUE>       Store or update a secret in macOS Keychain
          delete <NAME>            Remove a secret from macOS Keychain
        """, stderr)
    }
}
