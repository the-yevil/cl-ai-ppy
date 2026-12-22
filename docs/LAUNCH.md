# cl(AI)ppy Launch & Promotion Kit

Ready-to-use copy, checklists, and assets for launching **cl(AI)ppy** on GitHub, Hacker News, Reddit, X/LinkedIn, and MCP directories.

---

## 1. Pre-Launch GitHub Checklist

1. **Upload Social Preview Banner:**
   - Go to **Repo Settings → General → Social preview → Edit → Upload an image**
   - Upload `Assets/social-preview.png` (`1280×640`).
2. **Set Repo About & Topics:**
   - **Description:** `Native Swift 6 macOS menu bar clipboard manager with Secret Shield, FIFO Copy-Queue, inline Diff, Smart Pipes, Keychain Vault & local MCP server.`
   - **Topics:** `macos`, `swift`, `swiftui`, `clipboard-manager`, `mcp`, `mcp-server`, `menubar`, `apple-intelligence`, `foundation-models`, `developer-tools`
3. **Create GitHub Release `v1.2.0`:**
   - Run `./package.sh` on your Mac to build `clAIppy.dmg`.
   - Compute checksum: `shasum -a 256 clAIppy.dmg`
   - Create tag `v1.2.0`, attach `clAIppy.dmg`, and paste the release notes below.
   - *(Optional)* Drop `Casks/claippy.rb` (with the real SHA-256) into a `the-yevil/homebrew-tap` repo so macOS users can run `brew install --cask the-yevil/tap/claippy`.

### GitHub Release Notes (`v1.2.0`)
```markdown
## cl(AI)ppy v1.2.0

A lightweight, zero-dependency Swift 6 macOS menu bar clipboard manager built for fast keyboard-first workflows and AI coding agents.

### Highlights
- **Everyday Basics:** Global hotkey (`⌘⇧V`), type-to-filter search, `⌘1`–`⌘9` instant selection, rich previews (text, cached image thumbnails, Finder files), optional Direct Paste, and Launch at Login (`SMAppService`).
- **Secret Shield & Paste Redacted:** Detects API keys, JWTs, auth headers, `.env` secrets, and PEM keys locally; masks previews, auto-expires after 60s, and lets you paste redacted (`⌥↵`).
- **Copy-Queue (`⌘B` / `⌘⇧B`):** Stack multiple copies and FIFO-paste them sequentially with a live menu bar counter.
- **Instant Clipboard Diff (`⌘D`):** Inline word & line diff right inside the popover.
- **Smart Clipboard Pipes (`⌥↵`):** Strip URL trackers, live color swatches (Hex/RGB/HSL/SwiftUI), JSON pretty/minify/unescape, timestamp/ISO-8601 conversions, and multi-line list transforms (`SQL IN`, JSON array, dedupe, sort).
- **Stitch Mode (`⌘S`):** Multi-select and merge clips with newlines, bullets, commas, or code blocks.
- **Keychain Secret Vault & Local Agent Server (REST + MCP):** Store named secrets encrypted in macOS Keychain and expose a loopback-only (`127.0.0.1:41923`) Bearer-authenticated REST + MCP server (`POST /mcp` & `clAIppy --mcp` stdio bridge).
- **On-Device Offline AI (macOS 26+):** Uses Apple's `FoundationModels` for zero-cloud text cleanup, Markdown tables, action items, and summaries.
- **Configurable Retention (`⌘,`):** Persists non-secret history across restarts (default: 7 days for images, 30 days for text & files).

### Install
1. Download `clAIppy.dmg` below and drag `clAIppy.app` to `/Applications`.
2. Since this build is ad-hoc signed, right-click → **Open** on first launch (or run `xattr -cr /Applications/clAIppy.app`).
```

---

## 2. Show HN (Hacker News)

**Best time:** Tuesday–Thursday, 8:00–10:00 AM ET
**URL:** `https://github.com/the-yevil/cl-ai-ppy`
**Title:**
```text
Show HN: cl(AI)ppy – Native Swift 6 macOS clipboard manager with Secret Shield, Diff, and MCP
```

**First comment (post immediately after submitting):**
```text
Hi HN! I built cl(AI)ppy — a lightweight, zero-dependency macOS menu bar clipboard manager written in Swift 6 and SwiftUI.

Most clipboard managers stop at storing a flat log of strings. I kept running into four small everyday annoyances and built cl(AI)ppy around them:

1. Accidentally pasting API keys/tokens into Slack or GitHub (or leaving them in clipboard history forever) -> Secret Shield detects API keys, JWTs, Bearer headers, .env secrets, and PEM keys locally, masks previews by default, auto-expires them after 60 seconds, and adds an Option+Return "Paste Redacted" shortcut. Secrets never touch disk.
2. Cmd-Tabbing 5 times to copy fields from one window into a form/spreadsheet -> Copy-Queue (Cmd+B to record in FIFO order, Cmd+Shift+B anywhere to pop and paste sequentially, with a live count in the menu bar).
3. Quickly comparing two URLs, JSON blobs, or error logs -> Instant inline Word/Line diff right inside the popover (Cmd+D).
4. Letting local AI coding agents (Claude Code, Cursor, Antigravity, scripts) search recent clipboard context or pull named secrets without scattering .env files -> Encrypted macOS Keychain Vault + an opt-in loopback-only (127.0.0.1) Bearer-authenticated REST API and MCP server (both Streamable HTTP at POST /mcp and a headless `clAIppy --mcp` stdio bridge).

It also includes context-aware Smart Pipes (URL tracker stripping, live Hex/RGB color swatches, JSON pretty/minify/unescape, Unix timestamp conversion, SQL IN lists), Stitch Mode for merging multiple clips, configurable retention (7d images / 30d text & files), and optional macOS 26 on-device FoundationModels transforms.

Everything is pure Swift 6 with zero third-party packages (Network.framework for the server, Security.framework for Keychain, Carbon RegisterEventHotKey for global hotkeys without needing Accessibility permissions unless you opt into Direct Paste).

Happy to answer any questions or hear what workflows you'd want next!
```

---

## 3. Reddit Posts (Tailored per Subreddit)

### r/macapps (Attach `Assets/clAIppy-promo.gif` as media!)
**Title:**
```text
I built cl(AI)ppy — a free, open-source, zero-dependency Swift 6 macOS clipboard manager with Secret Shield, FIFO Copy-Queue, inline Diff, Smart Pipes, and a local MCP server
```
**Body:**
```text
Hey r/macapps! I wanted a fast, native macOS clipboard manager that goes a step beyond basic history without turning into a heavy Electron app or cloud subscription.

So I built **cl(AI)ppy** (MIT licensed, 100% local, zero third-party dependencies):

- **Everyday basics:** Global `⌘⇧V` floating popover, instant search, `⌘1`–`⌘9` shortcuts, rich previews (text, cached screenshot thumbnails, Finder files), optional Direct Paste, Launch at Login, and configurable retention (default 7 days for images, 30 days for text/files).
- **Secret Shield & Paste Redacted:** Automatically spots copied API keys, JWTs, `.env` secrets, and Bearer tokens, masks them in the list, auto-expires them after 60s, and lets you press `⌥↵` to paste a redacted version (`Bearer ••••9a2f`) into Slack/GitHub.
- **Copy-Queue (`⌘B` / `⌘⇧B`):** Copy 5 fields in a row, switch once to a form/spreadsheet, and press `⌘⇧B` 5 times to paste them in FIFO order.
- **Instant Diff (`⌘D`):** Inline word/line diff between any two text clips right inside the popover.
- **Smart Clipboard Pipes (`⌥↵`):** Strip `utm_*`/`fbclid` URL trackers, show live color swatches + Hex/RGB/HSL/SwiftUI conversions, pretty/minify JSON, decode Unix timestamps, or turn multi-line lists into `SQL IN (...)` / JSON arrays.
- **Stitch Mode (`⌘S`):** Multi-select clips and merge them with newlines, bullets, commas, or a code block.
- **Bonus for devs:** macOS Keychain Secret Vault + opt-in local REST & MCP server (`127.0.0.1`) so AI coding agents can search clipboard history or fetch named secrets cleanly, plus offline macOS 26 `FoundationModels` transforms.

GitHub + `.dmg` download: https://github.com/the-yevil/cl-ai-ppy

Would love any feedback or ideas!
```

### r/mcp & r/ClaudeAI (Lead with the MCP + Keychain Vault angle!)
**Title:**
```text
I added a local Keychain Secret Vault + MCP server to my open-source macOS clipboard manager (cl(AI)ppy) so coding agents can search clipboard history & fetch secrets safely
```
**Body:**
```text
Two small friction points I kept hitting with coding agents (Claude Code, Cursor, Antigravity):
1. Copying an error log, URL, or snippet and wanting the agent to just grab it from my recent clipboard history.
2. Keeping API keys out of random `.env` files while still letting local agents/scripts look up named secrets when needed.

So I built a loopback-only (`127.0.0.1:41923`) Bearer-authenticated **REST + MCP server** directly into **cl(AI)ppy**, my zero-dependency Swift 6 macOS clipboard manager:

- **macOS Keychain Vault:** Save any copied API key into encrypted macOS Keychain in 1 click (auto-suggests `OPENAI_API_KEY`, `GITHUB_TOKEN`, etc. and strips `KEY=VALUE`).
- **7 MCP tools** via Streamable HTTP (`POST /mcp`) or a headless stdio bridge (`clAIppy --mcp`, which auto-discovers the running app's port & `0600` token so no token is hardcoded in your MCP config):
  - `search_clipboard`, `get_clipboard_item`, `copy_to_clipboard`
  - `list_secrets` (masked previews only), `get_secret`, `set_secret`, `delete_secret`
- **Secret Shield:** Clipboard secrets are redacted by default in `search_clipboard`, auto-expire from history after 60s, and never touch plain-text disk storage.

Repo (MIT, pure Swift 6, zero deps): https://github.com/the-yevil/cl-ai-ppy
```

### r/swift (Lead with the Swift 6 engineering angle!)
**Title:**
```text
Built cl(AI)ppy — a zero-dependency Swift 6 strict-concurrency macOS clipboard manager with Network.framework HTTP/MCP server, Keychain Vault, and macOS 26 FoundationModels
```
**Body:**
```text
Sharing a pure SwiftPM macOS app I just open-sourced: **cl(AI)ppy** (Swift 6 strict concurrency, 0 external packages, 29 Swift Testing unit tests).

A few fun Swift/macOS implementation details if anyone is building native menu bar apps:
- **Floating `NSPanel` instead of `MenuBarExtra`:** `MenuBarExtra` still has no public API to toggle from a global hotkey, so using `NSStatusItem` + a custom borderless `NSPanel` paired with Carbon `RegisterEventHotKey` gives instant `⌘⇧V` / `⌘⇧B` toggling with **zero** Accessibility permissions required (Accessibility is only requested if the user opts into Direct Paste).
- **Custom loopback HTTP/1.1 + MCP JSON-RPC 2.0 server in `Network.framework`:** Bound strictly to `.ipv4(.loopback)` with constant-time Bearer token auth and DNS-rebinding `Host` checks, plus a `main.swift` router so `clAIppy --mcp` runs a headless stdio bridge without launching AppKit.
- **Protocol-backed everything (`PasteboardClient`, `SecretVaultStore`, `HistoryStore`):** Keeps all 29 Swift Testing unit tests deterministic and <30ms without touching the real pasteboard, Keychain, or filesystem.
- **`#if canImport(FoundationModels)` + `@available(macOS 26.0, *)`:** Unlocks offline on-device AI transforms on macOS 26 while staying macOS 13+ compatible.

Source: https://github.com/the-yevil/cl-ai-ppy
```

---

## 4. X (Twitter) / Bluesky / LinkedIn

**Main post (attach `Assets/clAIppy-promo.gif` directly — put the GitHub link in the first reply!):**
```text
I got tired of:
• accidentally pasting API keys into Slack
• Cmd-Tabbing 5x to copy form fields
• opening a browser tool just to diff two URLs
• managing .env sprawl for AI coding agents

So I built cl(AI)ppy — a zero-dependency Swift 6 macOS clipboard manager with Secret Shield, FIFO Copy-Queue, inline Diff, Smart Pipes, and a local Keychain + MCP server.

100% local & open source. Link in reply 👇
```

**First reply:**
```text
GitHub (MIT, macOS 13+, native Swift 6):
https://github.com/the-yevil/cl-ai-ppy

Includes a pre-built .dmg, 29 unit tests, and one-click MCP configs for Claude Code, Cursor, and Antigravity.
```

---

## 5. Awesome Lists & MCP Directories

### `awesome-mcp-servers` / `mcp.so` / `glama.ai` Entry
```markdown
- [cl(AI)ppy](https://github.com/the-yevil/cl-ai-ppy) - Native Swift 6 macOS clipboard manager with a loopback-only REST + MCP server (`POST /mcp` & `clAIppy --mcp`) for searching clipboard history and securely reading/writing named secrets in macOS Keychain.
```

### `awesome-mac` Entry
```markdown
- [cl(AI)ppy](https://github.com/the-yevil/cl-ai-ppy) - Lightweight native Swift 6 menu bar clipboard manager with Secret Shield (60s expiry & redacted paste), FIFO Copy-Queue, inline Diff, Smart Pipes, Keychain Vault, and local MCP server. [![Open-Source Software](https://img.shields.io/badge/OSS-MIT-blue.svg)](https://github.com/the-yevil/cl-ai-ppy)
```
