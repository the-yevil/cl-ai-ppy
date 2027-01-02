# Script Commands & Extensibility Guide

**cl(AI)ppy** supports drop-in **Script Commands** (compatible with both `@claippy.*` and `@raycast.*` metadata headers) so you can turn any shell, Python, or Swift script into an instant searchable command in `⌥Space`.

---

## Quick Start

1. Press **`⌥Space`** and run **`Create Sample Script`** (or **`Open Scripts Folder`**).
2. Drop any executable script (`chmod +x`) into:
   ```text
   ~/Library/Application Support/clAIppy/Scripts/
   ```
3. Press **`⌥Space`** and type the script's title or any of its keywords!

---

## Supported Metadata Headers

Place metadata comments within the first 35 lines of your script using `#` or `//`. Both `@claippy.*` and `@raycast.*` prefixes are supported:

| Header | Description | Example |
|---|---|---|
| `@claippy.title` / `@raycast.title` | Display title in the launcher (defaults to filename) | `# @claippy.title Flush DNS Cache` |
| `@claippy.description` | Subtitle shown below the title | `# @claippy.description Clear macOS DNS cache` |
| `@claippy.mode` | Output mode: `fullOutput` (default), `compact`, or `silent` | `# @claippy.mode compact` |
| `@claippy.icon` | SF Symbol name (e.g. `terminal`, `sparkles`, `network`) | `# @claippy.icon network` |
| `@claippy.keywords` | Comma-separated search keywords | `# @claippy.keywords dns, wifi, flush` |
| `@claippy.packageName` | Optional badge label shown on the right | `# @claippy.packageName DevOps` |

### Output Modes
- **`fullOutput`** — Opens a dedicated monospace output screen inside the launcher with exit-code status, **Copy Output**, and **Re-run**.
- **`compact`** — Copies the last non-empty line of stdout to your clipboard and displays it as a toast banner.
- **`silent`** — Runs in the background and shows a brief completion or error toast.

---

## Example Scripts

### 1. Copy Public IP (`compact` mode)
```bash
#!/usr/bin/env bash
# @claippy.title Copy Public IP
# @claippy.description Fetch and copy external IPv4 address
# @claippy.mode compact
# @claippy.icon globe
# @claippy.keywords ip, network, external

curl -fsSL https://api.ipify.org
```

### 2. Local Port Inspector (`fullOutput` mode)
```bash
#!/usr/bin/env bash
# @claippy.title Listening Local Ports
# @claippy.description Show TCP services listening on this Mac
# @claippy.mode fullOutput
# @claippy.icon network
# @claippy.keywords ports, lsof, localhost, dev

lsof -iTCP -sTCP:LISTEN -n -P
```

### 3. Python JSON Formatter / Helper
```python
#!/usr/bin/env python3
# @claippy.title Generate UUID v4
# @claippy.description Create and copy a fresh lowercase UUID
# @claippy.mode compact
# @claippy.icon number
# @claippy.keywords uuid, guid, random

import uuid
print(str(uuid.uuid4()))
```

---

## Building Native Swift `CommandProvider` Modules

For deeper integrations, implement `CommandProvider` from `LauncherCore`:

```swift
import LauncherCore

public final class MyProvider: CommandProvider, Sendable {
    public let id = "custom.myProvider"
    public let displayName = "My Module"
    public let icon: CommandIcon = .sfSymbol("sparkles")
    public let priority = 60

    public func results(for query: String) async -> [CommandItem] {
        // Match query with FuzzyMatcher.bestScore(...) and return CommandItems
        []
    }
}
```

Register your provider in `AppDelegate.setupCommandProviders()`, and it automatically gains fuzzy ranking, frecency learning, `⌘1`–`⌘9` shortcuts, `⌘K` Actions Panel support, and Settings toggles.
