import SwiftUI
import AppKit

@main
struct ClipboardApp: App {
    @StateObject private var clipboardManager = ClipboardManager()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra("Clipboard History", systemImage: "paperclip") {
            VStack {
                if clipboardManager.history.isEmpty {
                    Text("No history")
                        .foregroundColor(.gray)
                        .padding(.vertical, 4)
                } else {
                    ForEach(clipboardManager.history, id: \.self) { item in
                        Button(action: {
                            clipboardManager.copyToClipboard(item)
                        }) {
                            Text(truncate(item))
                                .lineLimit(1)
                        }
                    }
                }
                
                Divider()
                
                Button("Clear History") {
                    clipboardManager.clearHistory()
                }
                .keyboardShortcut("k")
                
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
    }

    private func truncate(_ text: String, length: Int = 30) -> String {
        if text.count <= length {
            return text
        } else {
            return String(text.prefix(length)) + "..."
        }
    }
}
