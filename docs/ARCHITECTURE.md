# cl(AI)ppy Architecture & Developer Guide

**cl(AI)ppy** is a modular, pure Swift 6 (strict concurrency) macOS Command Palette, Clipboard Manager, Visual Capture Suite, and Local Semantic Memory app with **zero third-party dependencies**.

---

## Package Layout

```text
cl-ai-ppy/
├── Package.swift                          # Swift 6.0 manifest (macOS 13+, 5 library targets + executable + 4 test suites)
├── package.sh                             # Release build, .icns generation, Info.plist permissions, ad-hoc signing, DMG packaging
├── Assets/
│   └── AppIcon.png                        # 1024×1024 macOS squircle master icon
├── Sources/
│   ├── LauncherCore/                      # Modular Command Palette engine (zero UI coupling)
│   │   ├── CommandModels.swift            # CommandItem, CommandAction, CommandIcon, CommandPreview, CommandSection
│   │   ├── CommandProvider.swift          # Extensible CommandProvider protocol
│   │   ├── FuzzyMatcher.swift             # Prefix / word-boundary / camelCase / multi-token fuzzy scorer
│   │   ├── FrecencyStore.swift            # 7-day decaying usage frequency store
│   │   ├── CommandRegistry.swift          # Concurrent provider fan-out, frecency boosting, per-module toggles
│   │   ├── PaletteRoute.swift             # Typed NavigationController route stack
│   │   └── ExternalMCPToolProvider.swift  # Decoupled protocol for registering modular MCP tools
│   ├── UtilitiesKit/                      # Built-in Raycast-style native system utilities
│   │   ├── AppLauncherProvider.swift      # Async /Applications indexer with launch, Reveal, Quit, Force Quit
│   │   ├── CalculatorProvider.swift       # Safe recursive-descent math, percentages, unit & base converter
│   │   ├── WindowManagerProvider.swift    # 10 Accessibility AXUIElement window-tiling presets
│   │   └── ScriptCommandProvider.swift    # @claippy.* / @raycast.* script runner (fullOutput, compact, silent)
│   ├── CaptureKit/                        # ScreenCaptureKit screenshots, Gifox-style GIFs, & Vision OCR
│   │   ├── CaptureModels.swift            # CapturedAsset, CaptureMediaKind, GIFRecordingConfig, CaptureError
│   │   ├── VisionOCRService.swift         # On-device VNRecognizeTextRequest OCR & heuristic auto-tagger
│   │   ├── GIFEncoder.swift               # Native ImageIO multi-frame animated GIF & PNG encoder
│   │   ├── RegionSelectorOverlay.swift    # Full-screen crosshair region selection HUD
│   │   ├── ScreenCaptureService.swift     # CaptureManager (SCStream / SCScreenshotManager + metadata persistence)
│   │   └── CaptureCommandProvider.swift   # Palette integration for screenshots, GIF recording, & Visual Memory
│   ├── MemoryKit/                         # Local SQLite FTS5 + Embedding Semantic Memory, Voice & Todos
│   │   ├── MemoryModels.swift             # MemoryDocument, MemorySearchHit, TodoItem, TodoStatus
│   │   ├── LocalEmbeddingService.swift    # Apple NaturalLanguage NLEmbedding + deterministic n-gram fallback
│   │   ├── MemoryStore.swift              # Native SQLite3 + FTS5 BM25 + Float32 cosine similarity hybrid store
│   │   ├── LocalLLMThoughtExtractor.swift # Apple FoundationModels -> optional local Ollama -> offline rules
│   │   ├── VoiceCaptureService.swift      # AVAudioEngine + on-device SFSpeechRecognizer dictation
│   │   ├── RemindersBridge.swift          # EventKit 1-click export to Apple Reminders
│   │   ├── MemoryManager.swift            # MemoryManager & MemoryCommandProvider (dedup todos + semantic search)
│   │   └── MemoryMCPExtension.swift       # Exposes search_memory, list_todos, add_todo, complete_todo via MCP
│   ├── clAIppyCore/                       # Clipboard manager, Secret Shield, Vault, Diff, Pipes & Agent Server
│   │   ├── ClipboardCommandProvider.swift # Bridges ClipboardManager & Secret Shield into CommandRegistry
│   │   ├── ClipboardItem.swift            # Models: ClipboardItem, ClipboardContent, ImagePayload
│   │   ├── PasteboardClient.swift         # PasteboardClient protocol & SystemPasteboardClient
│   │   ├── HistoryStore.swift             # Disk persistence (FileHistoryStore) & RetentionPeriod rules
│   │   ├── ClipboardManager.swift         # @MainActor monitor, history, retention, Secret Shield, FIFO Queue
│   │   ├── SecretDetector.swift           # Local regex secret detection & masking
│   │   ├── SecretVault.swift              # macOS Keychain-backed SecretVaultStore & SecretVaultManager
│   │   ├── BiometricAuthManager.swift     # Touch ID / macOS password reveal gate
│   │   ├── SecretCLI.swift                # Local `clAIppy secret` CLI subcommands
│   │   ├── AgentServerRouter.swift        # HTTP/1.1 parser, REST v1 router, & extensible MCP JSON-RPC 2.0 handler
│   │   ├── AgentHTTPServer.swift          # Loopback-only Network.framework NWListener & discovery file
│   │   ├── MCPStdioBridge.swift           # Headless `clAIppy --mcp` stdio-to-HTTP JSON-RPC bridge
│   │   ├── ClipboardDiff.swift            # LCS word/line diff engine & unified diff export
│   │   ├── ClipboardTransformer.swift     # Smart Clipboard Pipes (URL, JSON, Date, Color, List)
│   │   ├── ClipboardStitcher.swift        # Multi-clip merge engine
│   │   ├── OnDeviceAITransformer.swift    # macOS 26+ FoundationModels offline transforms
│   │   ├── GlobalHotKeyManager.swift      # Multi-hotkey Carbon EventHotKey wrapper
│   │   ├── DirectPasteManager.swift       # Optional Accessibility CGEvent Cmd+V helper
│   │   └── LaunchAtLoginManager.swift     # SMAppService.mainApp wrapper
│   └── clAIppy/                           # Thin macOS executable UI shell
│       ├── main.swift                     # Routes `--mcp` / `secret` CLI or launches GUI
│       ├── ClAIppyApp.swift               # SwiftUI App wrapper
│       ├── AppDelegate.swift              # NSStatusItem, dynamic panel, 5 global hotkeys, keyboard routing
│       ├── ClipboardPanel.swift           # Borderless floating NSPanel (centered HUD & menu-bar popover modes)
│       ├── LauncherShellView.swift        # Top-level NavigationController route router
│       ├── CommandPaletteView.swift       # Raycast-style root launcher with split preview pane
│       ├── ActionPanelOverlay.swift       # Searchable ⌘K Actions Panel
│       ├── ScriptOutputView.swift         # Monospace script command output & re-run viewer
│       ├── VisualMemoryView.swift         # Semantic screenshot/GIF gallery with inline label & tag editor
│       ├── BrainDumpView.swift            # Voice & text brain-dump with live waveform & AI todo extraction
│       ├── TodosInboxView.swift           # Suggested / Active / Done inbox with 1-click Apple Reminders sync
│       ├── ClipboardPopoverView.swift     # Clipboard history UI, Queue, Stitch, Secret Shield
│       ├── ClipboardDiffView.swift        # Inline Word/Line diff viewer
│       ├── AITransformView.swift          # Inline on-device AI preview & preset switcher
│       ├── IgnoredAppsView.swift          # Per-app ignore list manager
│       ├── VaultAndServerView.swift       # Keychain Secret Vault & Agent Server management UI
│       └── SettingsView.swift             # Launcher modules, Ollama fallback, retention, startup, Direct Paste
├── Tests/
│   ├── clAIppyTests/                      # 32 unit tests for Clipboard, Secret Shield, Vault, Diff, Pipes, MCP
│   ├── LauncherTests/                     # 9 unit tests for FuzzyMatcher, Frecency, Registry, Calculator, Window, Scripts
│   ├── CaptureTests/                      # 4 unit tests for GIFEncoder, VisionOCRService, CaptureManager, Provider
│   └── MemoryTests/                       # 5 unit tests for Embeddings, SQLite FTS5+Vector, Thought Extractor, MCP
└── docs/
    ├── FEATURES.md
    ├── SCRIPT_COMMANDS.md
    └── ARCHITECTURE.md
```

---

## Module & Event Flow

```mermaid
flowchart TD
    HK["GlobalHotKeyManager\n⌥Space / ⌘⇧V / ⌘⇧B / ⌘⇧T / ⌘⇧G"] --> AD["AppDelegate"]
    AD --> SHELL["LauncherShellView\n(NavigationController)"]

    SHELL --> PAL["CommandPaletteView\n(CommandRegistry + ⌘K Actions)"]
    PAL --> UTIL["UtilitiesKit\nApps · Calculator · Window Tiling · Scripts"]
    PAL --> CLIP["clAIppyCore\nClipboard · Secret Shield · Vault · Diff · Pipes"]
    PAL --> CAP["CaptureKit\nScreenCaptureKit · GIF Encoder · Vision OCR"]
    PAL --> MEM["MemoryKit\nSQLite FTS5 + Embeddings · Voice · Local LLM · Todos"]

    CAP -->|"Auto-OCR + Label/Tags"| MEM
    MEM -->|"ExternalMCPToolProvider"| MCP["Loopback Agent Server\nREST + MCP (127.0.0.1:41923)"]
    CLIP --> MCP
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
