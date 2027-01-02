<p align="center">
  <img src="Assets/AppIcon.png" width="128" height="128" alt="cl(AI)ppy App Icon" />
</p>

<h1 align="center">cl(AI)ppy</h1>

<p align="center">
  An open-source, local-first macOS Swiss Army knife &amp; Raycast-style Command Palette written in Swift 6 &amp; SwiftUI — zero cloud sync, zero subscriptions, zero third-party dependencies.
</p>

<p align="center">
  <a href="https://github.com/the-yevil/cl-ai-ppy/releases/latest"><strong>Download Latest Release (.dmg)</strong></a> ·
  <a href="docs/FEATURES.md"><strong>Feature Guide</strong></a> ·
  <a href="docs/SCRIPT_COMMANDS.md"><strong>Script Commands</strong></a> ·
  <a href="docs/ARCHITECTURE.md"><strong>Architecture &amp; Dev Guide</strong></a>
</p>

<p align="center">
  <img src="Assets/clAIppy-promo.gif" width="840" alt="cl(AI)ppy promotional demo showing Smart Pipes, Secret Shield, Instant Diff, Copy-Queue, and Local MCP Server" />
</p>

---

## Highlights

### Unified Command Palette (`⌥Space`) & System Utilities
- **Raycast-Style Centered Launcher (`⌥Space`) & Actions Panel (`⌘K`):** Fuzzy search across applications, clipboard history, visual memory, scripts, and system commands with frecency learning, `⌘1`–`⌘9` instant execution, split preview pane, and a searchable `⌘K` Actions Panel.
- **App Launcher:** Instant async indexing of `/Applications`, `/System/Applications`, and `~/Applications` with Launch, Reveal in Finder, Copy Path, Quit, and Force Quit actions.
- **Inline Calculator & Unit/Base Converter:** Safe math expressions (`(240 * 1.15)`), percentages (`15% of 240`, `200 - 20%`), unit conversions (`100 km to mi`, `72 f to c`, `2.5 gb to mb`), and hex/binary conversions right in the search bar.
- **Keyboard Window Tiling:** 10 native Accessibility window layouts (*Left/Right/Top/Bottom Half*, *Maximize*, *Almost Maximize*, *Center*, *Two-Thirds / One-Third*, *Next Display*).
- **Script Commands:** Drop executable `.sh`, `.py`, or `.swift` scripts with `@claippy.*` or `@raycast.*` headers into `~/Library/Application Support/clAIppy/Scripts/` (supports `fullOutput`, `compact`, and `silent` modes — see [docs/SCRIPT_COMMANDS.md](docs/SCRIPT_COMMANDS.md)).

### Visual Capture & Semantic Memory
- **Screenshots & Gifox-Style GIF Recording (`⌘⇧G`):** Interactive crosshair region picker powered by `ScreenCaptureKit` with native multi-frame animated GIF export (`ImageIO`) and live menu bar recording badge (`● 4s`).
- **Auto-OCR, Labeling & Local Semantic Search:** Every captured screenshot and GIF is OCR'd on-device with Apple `Vision`, auto-tagged, editable with custom labels & tags, and indexed in a local **SQLite3 FTS5 + vector embedding** store (`NaturalLanguage` embeddings) for instant hybrid semantic search.

### Voice Brain-Dump & Local LLM Todo Assistant (`⌘⇧T`)
- **On-Device Voice & Text Brain-Dump (`⌘⇧T`):** Dictate or type messy thoughts using local `SFSpeechRecognizer` + `AVAudioEngine`.
- **Zero-Overhead Todo Extraction & Apple Reminders Sync:** Organizes thoughts via **Apple FoundationModels** (macOS 26+), optional local **Ollama**, or instant offline rules — extracting deduplicated **Suggested Todos** with due-date hints and 1-click export to **Apple Reminders** (`EventKit`).

### Clipboard Manager, Secret Shield & Local MCP Server (`⌘⇧V`)
- **Menu Bar & Global Hotkey (`⌘⇧V`):** Summon the floating searchable popover from any app without reaching for the mouse.
- **Type-to-Filter Search & Keyboard Navigation:** Search across text, filenames, images, secret types, and source app names; pick items with `↑`/`↓` + `↵` or `⌘1`–`⌘9`.
- **Rich Clipboard Support & Configurable Retention:** Preserves exact indentation/whitespace for text, captures PNG/TIFF screenshots with cached thumbnails & dimensions, and handles copied Finder files with native icons. Persists non-secret history across restarts with sensible defaults (**7 days** for images, **30 days** for text & files) customizable in **Settings** (`⌘,`).
- **Direct Paste (Optional):** Automatically pastes your selection straight back into the previously active app (uses macOS Accessibility permission).
- **Launch at Login:** Start automatically on boot via native macOS `SMAppService`.

### Power Features
- **Secret Shield & Paste Redacted:** Locally detects API keys (`sk-…`, `ghp_…`, AWS, Google, Slack, HuggingFace), JWTs, `Bearer`/`Basic` headers, `.env` secrets, and PEM private keys. Masks previews by default, auto-expires them after **60 seconds** (with live countdown + one-click **Keep**), and lets you **Paste Redacted** (`⌥↵`) into Slack, GitHub, or AI prompts. Also ignores standard password-manager concealed/transient pasteboard markers.
- **Copy-Queue (FIFO Batch Mode):** Toggle **Queue** (`⌘B`), copy multiple fields in sequence (`📎 3` badge in your menu bar), then press **`⌘⇧B`** repeatedly in another app to pop and paste them in exact FIFO order.
- **Instant Clipboard Diff:** Press **`⌘D`** to compare your latest two text entries — or pick any two clips — with **Auto / Words / Lines** modes, **Swap**, and **Copy Unified Diff**.
- **Smart Clipboard Pipes:** Context-aware transforms right from the row wand menu (`✨`), right-click menu, or `⌥↵`:
  - **URLs:** Strip tracking params (`utm_*`, `fbclid`, `gclid`, `si`, etc.), copy as Markdown link, or extract query params as JSON.
  - **JSON:** Pretty-print, minify, or unescape stringified JSON.
  - **Dates / Unix Timestamps:** Live local date preview + convert between Local, ISO-8601, and Unix timestamps.
  - **Hex / RGB Colors:** Live color swatch thumbnail + convert between Hex, RGB, HSL, and SwiftUI `Color(...)`.
  - **Multi-Line Lists:** Deduplicate, Sort A → Z, Join with Commas, `SQL IN (...)`, or JSON Array.
- **Stitch Mode:** Toggle **Stitch** (`⌘S`), click 2+ clips in order, and merge them with **Newlines**, **Blank Line**, **Bullets**, **Commas**, or a **Code Block**.
- **Source-App Filtering & Per-App Ignore List:** Filter clips by source app in one click (`All Apps | Terminal | Safari | …`), and ignore sensitive apps permanently (with built-in presets for 1Password, Keychain Access, Passwords, Bitwarden, and KeePassXC).
- **On-Device Offline AI Transforms (macOS 26+):** Powered by Apple's `FoundationModels` framework — *Fix Broken Line Wraps*, *Turn into Markdown Table*, *Extract Action Items*, *Extract Core Error / Code*, and *Summarize Concisely* with zero cloud calls or API keys.
- **Keychain Secret Vault, Touch ID Reveal & Local Agent Server (REST + MCP + CLI):** Copied LLM/API keys (OpenAI, Anthropic, Gemini, Groq, xAI, Perplexity, OpenRouter, GitHub, AWS, Stripe, etc.) are **automatically vaulted** into encrypted macOS Keychain — instantly available via MCP (`POST /mcp` & `clAIppy --mcp`, including `search_clipboard`, `search_memory`, `list_todos`, `add_todo`, `complete_todo`, and Vault tools), loopback REST (`127.0.0.1:41923`), and local scripts (`clAIppy secret get OPENAI_API_KEY`) — while staying masked in the UI until revealed with **Touch ID or macOS password**.

See **[docs/FEATURES.md](docs/FEATURES.md)** for full examples and walkthroughs of every feature.

---

## Keyboard Shortcuts

| Shortcut | Scope | Action |
|---|---|---|
| `⌥Space` | Global | Toggle Unified Command Palette |
| `⌘⇧V` | Global | Toggle Clipboard History directly |
| `⌘⇧B` | Global | Pop & paste next item from Copy-Queue (FIFO) |
| `⌘⇧T` | Global | Open Voice & Thought Brain-Dump |
| `⌘⇧G` | Global | Start / stop Gifox-style area GIF recording |
| `↑` / `↓` | Launcher | Move selection |
| `↵` | Launcher | Run primary action / Copy / Paste / Merge in Stitch Mode |
| `⌘K` | Palette | Open searchable Actions Panel |
| `⌥↵` | Launcher | Secondary action / Paste Redacted / Top Smart Transform |
| `⌘1`–`⌘9` | Launcher | Instant select top 9 items (or toggle selection in Stitch Mode) |
| `⌘B` | Clipboard | Toggle Copy-Queue Mode |
| `⌘S` | Clipboard | Toggle Stitch Mode |
| `⌘D` | Clipboard | Instant Diff (selected / latest two text items) |
| `⌘⌫` | Clipboard | Delete highlighted item |
| `⌘⇧⌫` | Clipboard | Clear clipboard history |
| `⌘,` | Launcher | Open Settings (modules, Ollama, retention, startup, privacy) |
| `Esc` | Launcher | Step back (action panel → search → route stack → close) |
| `⌘Q` | Launcher | Quit cl(AI)ppy |

---

## Requirements

- **macOS:** 13.0 (Ventura) or later *(macOS 26+ with Apple Intelligence for optional on-device AI transforms)*
- **Swift:** 6.0 or later

## Getting Started

### Option 1: Download Pre-built `.dmg` (Recommended)
1. Download `clAIppy.dmg` from the [Latest GitHub Release](https://github.com/the-yevil/cl-ai-ppy/releases/latest).
2. Drag `clAIppy.app` into `/Applications`.
3. Because release builds are ad-hoc signed (not Apple-notarized yet), on first launch either **right-click `clAIppy.app` → Open**, or run:
   ```bash
   xattr -cr /Applications/clAIppy.app
   ```
4. Press `⌘⇧V` to open **cl(AI)ppy**, then toggle **Launch at Login** (and **Direct Paste** / **Agent Server** if desired).

*(A ready-to-use Homebrew Cask template is also included in [Casks/claippy.rb](Casks/claippy.rb).)*

### Option 2: Build & Run from Source
```bash
swift build -c release
swift run clAIppy
```

> **Note:** **Launch at Login** requires running from a packaged `.app` bundle rather than `swift run`.

### Package `.app` & `.dmg`
```bash
./package.sh
```
This builds the release binary, generates `AppIcon.icns` from `Assets/AppIcon.png`, ad-hoc signs `clAIppy.app`, and creates `clAIppy.dmg` with an `/Applications` drag-to-install symlink.

Optional overrides:
```bash
ARCH=universal BUNDLE_ID=com.yourname.claippy ./package.sh
```

Drag `clAIppy.app` into `/Applications`, launch it, press `⌘⇧V`, and toggle **Launch at Login** (and **Direct Paste** if desired).

### Run Tests
```bash
swift test
```
*(See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#development-commands) if running with Command Line Tools only without Xcode.app.)*

---

## Documentation

- **[Feature Guide (`docs/FEATURES.md`)](docs/FEATURES.md)** — Detailed walkthroughs and before/after examples.
- **[Script Commands Guide (`docs/SCRIPT_COMMANDS.md`)](docs/SCRIPT_COMMANDS.md)** — Write `@claippy.*` / `@raycast.*` script commands and custom Swift `CommandProvider`s.
- **[Architecture & Developer Guide (`docs/ARCHITECTURE.md`)](docs/ARCHITECTURE.md)** — Modular SPM layout (`LauncherCore`, `UtilitiesKit`, `CaptureKit`, `MemoryKit`, `clAIppyCore`), Swift 6 concurrency design, and extension points.

## License

MIT — see [LICENSE](LICENSE).
