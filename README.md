# Clipboard Manager for macOS

A lightweight, SwiftUI-based menu bar application for macOS that tracks your clipboard history and allows you to quickly re-copy previous entries.

## Features

- **Menu Bar Integration:** Runs entirely in the macOS menu bar with a "paperclip" icon.
- **History Tracking:** Automatically captures text copied to the system clipboard.
- **Capacity:** Stores the last 20 unique clipboard entries.
- **Quick Re-copy:** Click any entry in the menu to move it back to the top of the history and copy it to your clipboard.
- **Clean UI:** Truncates long entries for a tidy menu and hides the Dock icon while running.
- **History Management:** Includes a "Clear History" option (Shortcut: `Cmd+K`).
- **Graceful Exit:** Quit the app directly from the menu (Shortcut: `Cmd+Q`).

## Requirements

- **macOS:** 13.0 (Ventura) or later.
- **Swift:** 5.9 or later (included with Xcode 15+).

## Getting Started

### 1. Build the Application
Navigate to the project directory and run:
```bash
swift build -c release
```

### 2. Run the Application
You can run the compiled executable directly:
```bash
swift run ClipboardManager
```
The application will appear as a paperclip icon in your menu bar.

## Packaging

To create a standalone macOS application bundle (`.app`) and a disk image (`.dmg`) for distribution, run the provided packaging script:

```bash
./package.sh
```

This script will:
1. Build the project in release mode for Apple Silicon (`arm64`).
2. Create a standard macOS `.app` bundle structure.
3. Generate a `ClipboardManager.dmg` file in the project root.

## Project Structure

- `Sources/ClipboardApp.swift`: The main SwiftUI application entry point and MenuBar UI.
- `Sources/ClipboardManager.swift`: The core logic for monitoring the system pasteboard and managing history.
- `Package.swift`: Swift Package Manager configuration.

## How it Works

The app uses `NSPasteboard.general.changeCount` to efficiently detect when the clipboard contents have changed without constantly reading the data. It uses a `Timer` to poll for these changes every 0.5 seconds, ensuring low CPU usage while remaining responsive.
