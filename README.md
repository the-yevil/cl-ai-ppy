<p align="center">
  <img src="Assets/AppIcon.png" width="128" height="128" alt="cl(AI)ppy App Icon" />
</p>

<h1 align="center">cl(AI)ppy</h1>

<p align="center">
  A lightweight, native macOS menu bar clipboard manager written in Swift 6 &amp; SwiftUI — zero cloud sync, zero dependencies, built for fast keyboard-first workflows.
</p>

<p align="center">
  <a href="https://github.com/the-yevil/cl-ai-ppy/releases/latest"><strong>Download Latest Release (.dmg)</strong></a> ·
  <a href="docs/FEATURES.md"><strong>Feature Guide &amp; Examples</strong></a> ·
  <a href="docs/ARCHITECTURE.md"><strong>Architecture &amp; Dev Guide</strong></a>
</p>

<p align="center">
  <img src="Assets/clAIppy-promo.gif" width="840" alt="cl(AI)ppy promotional demo showing Smart Pipes, Secret Shield, Instant Diff, Copy-Queue, and Local MCP Server" />
</p>

---

## Highlights

### Everyday Basics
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
- **Keychain Secret Vault, Touch ID Reveal & Local Agent Server (REST + MCP + CLI):** Copied LLM/API keys (OpenAI, Anthropic, Gemini, Groq, xAI, Perplexity, OpenRouter, GitHub, AWS, Stripe, etc.) are **automatically vaulted** into encrypted macOS Keychain — instantly available via MCP (`POST /mcp` & `clAIppy --mcp`), loopback REST (`127.0.0.1:41923`), and local scripts (`clAIppy secret get OPENAI_API_KEY`) — while staying masked in the UI until revealed with **Touch ID or macOS password**.

See **[docs/FEATURES.md](docs/FEATURES.md)** for full examples and walkthroughs of every feature.

---

## Keyboard Shortcuts

| Shortcut | Scope | Action |
|---|---|---|
| `⌘⇧V` | Global | Toggle cl(AI)ppy popover |
| `⌘⇧B` | Global | Pop & paste next item from Copy-Queue (FIFO) |
| `↑` / `↓` | Popover | Move selection |
| `↵` | Popover | Copy / Direct-Paste selected item (or Merge in Stitch Mode) |
| `⌥↵` | Popover | Paste Redacted (on a secret) or apply top Smart Transform |
| `⌘1`–`⌘9` | Popover | Instant select top 9 items (or toggle selection in Stitch Mode) |
| `⌘B` | Popover | Toggle Copy-Queue Mode |
| `⌘S` | Popover | Toggle Stitch Mode |
| `⌘D` | Popover | Instant Diff (selected / latest two text items) |
| `⌘⌫` | Popover | Delete highlighted item |
| `⌘,` | Popover | Open Settings (storage retention, startup, privacy) |
| `⌘K` | Popover | Clear history |
| `Esc` | Popover | Step back (overlay → mode → search → filter → close) |
| `⌘Q` | Popover | Quit cl(AI)ppy |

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

- **[Feature Guide (`docs/FEATURES.md`)](docs/FEATURES.md)** — Detailed walkthroughs and before/after examples for every feature.
- **[Architecture & Developer Guide (`docs/ARCHITECTURE.md`)](docs/ARCHITECTURE.md)** — Package layout, data flow diagram, Swift 6 concurrency design, and extension points.

## License

MIT — see [LICENSE](LICENSE).
