# cl(AI)ppy Architecture & Developer Guide

**cl(AI)ppy** is a pure Swift Package Manager (Swift 6 strict concurrency) macOS clipboard manager application with zero third-party dependencies.

---

## Package Layout

```text
clipboard-manager/
├── Package.swift                          # Swift 6.0 manifest (macOS 13+ deployment target)
├── package.sh                             # Release build, .icns generation, ad-hoc signing, DMG packaging
├── Assets/
│   └── AppIcon.png                        # 1024×1024 macOS squircle master icon
├── Sources/
│   ├── clAIppyCore/                       # Testable library target (zero UI coupling)
│   │   ├── ClipboardItem.swift            # Models: ClipboardItem, ClipboardContent, ImagePayload
│   │   ├── PasteboardClient.swift         # PasteboardClient protocol & SystemPasteboardClient
│   │   ├── HistoryStore.swift             # Disk persistence (FileHistoryStore) & RetentionPeriod rules
│   │   ├── ClipboardManager.swift         # @MainActor monitor, history, retention, Secret Shield, FIFO Queue, ignore list
│   │   ├── SecretDetector.swift           # Local regex secret detection & masking
│   │   ├── SecretVault.swift              # macOS Keychain-backed SecretVaultStore & SecretVaultManager
│   │   ├── AgentServerRouter.swift        # HTTP/1.1 parser, REST v1 router, & MCP JSON-RPC 2.0 handler
│   │   ├── AgentHTTPServer.swift          # Loopback-only Network.framework NWListener & discovery file
│   │   ├── MCPStdioBridge.swift           # Headless `clAIppy --mcp` stdio-to-HTTP JSON-RPC bridge
│   │   ├── ClipboardDiff.swift            # LCS word/line diff engine & unified diff export
│   │   ├── ClipboardTransformer.swift     # Smart Clipboard Pipes (URL, JSON, Date, Color, List)
│   │   ├── ClipboardStitcher.swift        # Multi-clip merge engine
│   │   ├── OnDeviceAITransformer.swift    # macOS 26+ FoundationModels offline transforms
│   │   ├── GlobalHotKeyManager.swift      # Multi-hotkey Carbon EventHotKey wrapper
│   │   ├── DirectPasteManager.swift       # Optional Accessibility CGEvent Cmd+V helper
│   │   └── LaunchAtLoginManager.swift     # SMAppService.mainApp wrapper
│   └── clAIppy/                           # Thin macOS executable UI target
│       ├── main.swift                     # Entry point: routes `--mcp` to MCPStdioBridge or launches GUI
│       ├── ClAIppyApp.swift               # SwiftUI App wrapper
│       ├── AppDelegate.swift              # NSStatusItem, ClipboardPanel, hotkeys, keyboard event monitor
│       ├── ClipboardPanel.swift           # Borderless floating NSPanel
│       ├── ClipboardPopoverView.swift     # Main popover UI, toolbar, rows, ThumbnailCache
│       ├── ClipboardDiffView.swift        # Inline Word/Line diff viewer
│       ├── AITransformView.swift          # Inline on-device AI preview & preset switcher
│       ├── IgnoredAppsView.swift          # Per-app ignore list manager
│       ├── VaultAndServerView.swift       # Keychain Secret Vault & Agent Server management UI
│       └── SettingsView.swift             # Storage retention, startup, Direct Paste, & privacy settings
├── Tests/
│   └── clAIppyTests/
│       └── ClAIppyTests.swift             # 29 Swift Testing unit tests using mocks & in-memory stores
└── docs/
    ├── FEATURES.md
    └── ARCHITECTURE.md
```

---

## Data & Event Flow

```mermaid
flowchart TD
    PB["NSPasteboard.general\n(0.5s Timer + tolerance)"] --> PC["SystemPasteboardClient"]
    PC -->|"Sensitive/Transient?"| SKIP1["Skip"]
    PC -->|"Ignored App?"| SKIP2["Skip"]
    PC -->|"File / Image / Text"| CM["ClipboardManager (@MainActor)"]
    CM --> SD["SecretDetector\n(Mask + 60s TTL)"]
    CM --> CT["ClipboardTransformer\n(Pipes & Color Swatch)"]
    CM --> HIST["History (LIFO, max 50 / 15 imgs)"]
    CM -->|"If Queue Mode ON"| QUEUE["Copy-Queue (FIFO)"]

    HK["GlobalHotKeyManager\n⌘⇧V / ⌘⇧B"] --> AD["AppDelegate"]
    SI["NSStatusItem\n📎 + Queue Badge"] --> AD
    AD --> PANEL["ClipboardPanel (NSPanel)"]
    PANEL --> UI["ClipboardPopoverView\nDiff / Stitch / AI / Ignored Apps"]
    AD -->|"On Select"| DP["DirectPasteManager\n(Reactivate + Optional ⌘V)"]
```

---

## Key Design Decisions

### 1. Testable Core Library (`clAIppyCore`)
Separating all domain logic into `clAIppyCore` and abstracting `NSPasteboard` behind `PasteboardClient` lets the entire test suite run in milliseconds without touching the user's real system clipboard or requiring UI automation. `ClipboardManager` also accepts injected `UserDefaults`, `frontmostAppProvider`, and `dateProvider` closures for deterministic testing of expiration timers and ignore lists.

### 2. Swift 6 Strict Concurrency
* All UI-bound state managers (`ClipboardManager`, `LaunchAtLoginManager`, `DirectPasteManager`, `PopoverState`, `AppDelegate`, `ThumbnailCache`) are isolated to `@MainActor`.
* Value models (`ClipboardItem`, `ClipboardContent`, `SecretInfo`, `ClipboardPipeAnalysis`, `DiffResult`, `IgnoredAppEntry`) conform to `Sendable`.
* `GlobalHotKeyManager` synchronizes its Carbon callback table with an `NSLock` and dispatches `@Sendable` handlers back onto the main queue.

### 3. Floating `NSPanel` Instead of `MenuBarExtra`
SwiftUI's `MenuBarExtra` does not expose a public API to programmatically open from a global hotkey. Using `NSStatusItem` + a custom borderless `NSPanel` (`ClipboardPanel`) enables:
* Instant toggling from **`⌘⇧V`** via Carbon `RegisterEventHotKey` (requiring **zero** Accessibility permissions).
* Automatic search field focus and predictable keyboard handling via a local `NSEvent` key monitor (`↑`/`↓`, `↵`, `⌥↵`, `⌘1`–`⌘9`, `⌘B`, `⌘S`, `⌘D`, `⌘⌫`, `⌘K`, `Esc`).
* Recording `NSWorkspace.shared.frontmostApplication` right before activation so Direct Paste cleanly returns focus to the previous app.

### 4. Performance & Energy Efficiency
* **Change-count polling with tolerance:** `Timer.publish(every: 0.5, tolerance: 0.15, ...)` lets macOS coalesce wakeups and only reads pasteboard data when `NSPasteboard.general.changeCount` increments.
* **Single-pass analysis:** `SecretDetector` and `ClipboardTransformer` run once when an item is recorded, storing immutable results on `ClipboardItem` rather than re-running regexes during SwiftUI list rendering.
* **Image memory guardrails:** Individual images are capped at 20 MB, image history is capped at 15 entries, deduplication hashes PNG bytes with `CryptoKit.SHA256`, and decoded thumbnails are cached in `NSCache` (`ThumbnailCache`).
* **Diff complexity guard:** `ClipboardDiff` strips common prefixes/suffixes first and caps its LCS DP table at 400 tokens per side with a linear fallback so large blobs never stall the main thread.

### 5. Packaging & Signing (`package.sh`)
`package.sh` builds a release binary via `swift build -c release --show-bin-path`, converts `Assets/AppIcon.png` into a full 10-resolution `AppIcon.icns` using `sips` and `iconutil`, writes a complete `Info.plist` (`LSUIElement`, `CFBundleIconFile`, `CFBundleVersion`), ad-hoc signs the bundle (`codesign --force --deep --sign -`) so macOS Login Items and Accessibility permissions recognize a stable bundle identity, and creates a compressed `UDZO` disk image with an `/Applications` symlink.

---

## Development Commands

### Build
```bash
swift build            # Debug build
swift build -c release # Optimized release build
```

### Run Tests
With Xcode installed:
```bash
swift test
```

With **Command Line Tools only** (no Xcode.app installed), pass the CLT `Testing.framework` search paths:
```bash
swift test --enable-swift-testing --disable-xctest \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib
```

### Extending the App
* **Add a new Clipboard Pipe:** Add a detector and `ClipboardTransformOption`s in [ClipboardTransformer.swift](../Sources/clAIppyCore/ClipboardTransformer.swift) — the UI wand menu, context menu, and `⌥↵` shortcut pick it up automatically.
* **Add a new On-Device AI Preset:** Add a case to `AITransformPreset` in [OnDeviceAITransformer.swift](../Sources/clAIppyCore/OnDeviceAITransformer.swift) — both the row context menu and the inline preset strip update automatically.
* **Add a new Secret Pattern:** Append a `PatternRule` to `SecretDetector.rules` in [SecretDetector.swift](../Sources/clAIppyCore/SecretDetector.swift).
