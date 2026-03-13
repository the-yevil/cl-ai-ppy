import Foundation
import AppKit
import Combine

class ClipboardManager: ObservableObject {
    @Published var history: [String] = []
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var timer: AnyCancellable?
    private let maxHistory = 20

    init() {
        startMonitoring()
    }

    private func startMonitoring() {
        timer = Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.checkClipboard()
            }
    }

    private func checkClipboard() {
        let changeCount = NSPasteboard.general.changeCount
        if changeCount != lastChangeCount {
            lastChangeCount = changeCount
            if let newString = NSPasteboard.general.string(forType: .string) {
                addToHistory(newString)
            }
        }
    }

    private func addToHistory(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        // Remove if already exists to move to top
        if let index = history.firstIndex(of: trimmed) {
            history.remove(at: index)
        }
        
        history.insert(trimmed, at: 0)
        
        if history.count > maxHistory {
            history.removeLast()
        }
    }

    func copyToClipboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        // Update lastChangeCount to avoid re-adding this to history
        lastChangeCount = NSPasteboard.general.changeCount
        
        // Move selected item to top
        if let index = history.firstIndex(of: string) {
            history.remove(at: index)
            history.insert(string, at: 0)
        }
    }

    func clearHistory() {
        history.removeAll()
    }
}
