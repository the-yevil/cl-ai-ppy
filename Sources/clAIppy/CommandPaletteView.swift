import AppKit
import LauncherCore
import SwiftUI

struct CommandPaletteView: View {
    @ObservedObject var registry: CommandRegistry
    @ObservedObject var state: PopoverState

    let onExecuteAction: (CommandAction, CommandItem) -> Void
    let onOpenClipboard: () -> Void
    let onOpenSettings: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var hoveredItemID: String?

    private var selectedItem: CommandItem? {
        let items = registry.flatItems
        guard items.indices.contains(state.paletteSelectedIndex) else { return nil }
        return items[state.paletteSelectedIndex]
    }

    private var showsPreviewPane: Bool {
        guard let item = selectedItem else { return false }
        if case .none = item.preview { return false }
        return true
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                searchHeader
                Divider()

                if registry.flatItems.isEmpty && !registry.isSearching {
                    emptyResultsView
                } else {
                    HStack(spacing: 0) {
                        resultsList
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if showsPreviewPane, let item = selectedItem {
                            Divider()
                            previewPane(for: item)
                                .frame(width: 245)
                                .frame(maxHeight: .infinity)
                        }
                    }
                }

                Divider()
                bottomActionBar
            }

            if state.isActionPanelOpen, let item = selectedItem {
                ActionPanelOverlay(
                    itemTitle: item.title,
                    actions: item.allActions,
                    searchQuery: $state.actionPanelQuery,
                    selectedIndex: $state.actionPanelSelectedIndex,
                    onSelectAction: { action in
                        state.closeActionPanel()
                        onExecuteAction(action, item)
                    },
                    onDismiss: {
                        state.closeActionPanel()
                        state.focusTrigger = UUID()
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: state.paletteQuery) { newQuery in
            state.paletteSelectedIndex = 0
            registry.search(query: newQuery)
        }
        .onChange(of: state.focusTrigger) { _ in
            if !state.isActionPanelOpen {
                Task { @MainActor in
                    isSearchFocused = true
                }
            }
        }
        .onAppear {
            registry.search(query: state.paletteQuery)
            Task { @MainActor in
                isSearchFocused = true
            }
        }
    }

    // MARK: - Search Header

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search apps, commands, math, clipboard, scripts…", text: $state.paletteQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($isSearchFocused)

            if !state.paletteQuery.isEmpty {
                Button {
                    state.paletteQuery = ""
                    state.paletteSelectedIndex = 0
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            } else {
                HStack(spacing: 4) {
                    Button {
                        onOpenClipboard()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 10))
                            Text("⌘⇧V")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help("Open Clipboard History (⌘⇧V)")

                    Text("⌥Space")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Results List

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let indexLookup = Dictionary(
                        uniqueKeysWithValues: registry.flatItems.enumerated().map { ($1.id, $0) }
                    )

                    ForEach(registry.sections) { section in
                        Text(section.title.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                            .padding(.bottom, 3)

                        ForEach(section.items) { item in
                            let flatIndex = indexLookup[item.id] ?? 0
                            let isSelected = flatIndex == state.paletteSelectedIndex
                            let isHovered = hoveredItemID == item.id

                            CommandRowView(
                                item: item,
                                shortcutNumber: flatIndex < 9 ? flatIndex + 1 : nil,
                                isSelected: isSelected,
                                isHovered: isHovered
                            )
                            .id(item.id)
                            .onHover { inside in
                                hoveredItemID = inside ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
                            }
                            .onTapGesture {
                                state.paletteSelectedIndex = flatIndex
                                onExecuteAction(item.primaryAction, item)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onChange(of: state.keyboardScrollTrigger) { _ in
                if let item = selectedItem {
                    withAnimation(.easeOut(duration: 0.08)) {
                        proxy.scrollTo(item.id, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Preview Pane

    @ViewBuilder
    private func previewPane(for item: CommandItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                switch item.preview {
                case .none:
                    EmptyView()

                case .text(let title, let body, let monospace):
                    Text(title.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(body)
                        .font(monospace ? .system(size: 11.5, design: .monospaced) : .system(size: 12))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                case .keyValue(let title, let subtitle, let pairs):
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: 18, weight: .semibold))
                            .textSelection(.enabled)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 4)

                    Divider()

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(pairs) { pair in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pair.label.uppercased())
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                Text(pair.value)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                    .lineLimit(3)
                            }
                        }
                    }

                case .color(let hex, let rgb, let hsl, let r, let g, let b, let a):
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(red: r, green: g, blue: b, opacity: a))
                        .frame(height: 84)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.primary.opacity(0.18), lineWidth: 1)
                        )

                    VStack(alignment: .leading, spacing: 6) {
                        colorRow(label: "HEX", value: hex)
                        colorRow(label: "RGB", value: rgb)
                        colorRow(label: "HSL", value: hsl)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.primary.opacity(0.02))
    }

    private func colorRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    // MARK: - Empty State

    private var emptyResultsView: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text("No matches for \"\(state.paletteQuery)\"")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Try an app name, math expression (e.g. 15% of 240), unit conversion, or window command.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: 10) {
            if let toast = state.toastMessage {
                HStack(spacing: 5) {
                    Image(systemName: state.toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(state.toastIsError ? Color.orange : Color.green)
                    Text(toast)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("cl(AI)ppy")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if let item = selectedItem {
                Button {
                    onExecuteAction(item.primaryAction, item)
                } label: {
                    HStack(spacing: 4) {
                        Text(item.primaryAction.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.primary)
                        Text("↵")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .buttonStyle(.plain)

                Divider()
                    .frame(height: 12)

                Button {
                    state.toggleActionPanel()
                } label: {
                    HStack(spacing: 4) {
                        Text("Actions")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("⌘K")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .buttonStyle(.plain)
                .help("Open Actions Panel (⌘K)")
            }

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - Command Row View

private struct CommandRowView: View {
    let item: CommandItem
    let shortcutNumber: Int?
    let isSelected: Bool
    let isHovered: Bool

    var body: some View {
        HStack(spacing: 10) {
            iconView

            VStack(alignment: .leading, spacing: 1) {
                highlightedTitle
                    .lineLimit(1)

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 6)

            if let badge = item.badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.06),
                        in: Capsule()
                    )
            }

            if let num = shortcutNumber {
                Text("⌘\(num)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Color.secondary.opacity(0.65))
                    .frame(width: 24, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            isSelected
                ? Color.accentColor
                : (isHovered ? Color.primary.opacity(0.06) : Color.clear),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var iconView: some View {
        switch item.icon {
        case .sfSymbol(let name):
            Image(systemName: name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                .frame(width: 26, height: 26)
                .background(
                    isSelected ? Color.white.opacity(0.16) : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6)
                )

        case .appBundle(let path), .filePath(let path):
            Image(nsImage: AppIconCache.shared.icon(forFile: path))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 26, height: 26)

        case .colorSwatch(let r, let g, let b, let a):
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(red: r, green: g, blue: b, opacity: a))
                .frame(width: 26, height: 26)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isSelected ? Color.white.opacity(0.7) : Color.primary.opacity(0.2), lineWidth: 1)
                )
        }
    }

    private var highlightedTitle: Text {
        guard !item.matchedTitleOffsets.isEmpty else {
            return Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isSelected ? .white : .primary)
        }

        let offsetSet = Set(item.matchedTitleOffsets)
        var attributed = AttributedString(item.title)
        attributed.font = .system(size: 13, weight: .regular)
        attributed.foregroundColor = isSelected ? .white : .primary

        let chars = Array(item.title)
        for (idx, _) in chars.enumerated() where offsetSet.contains(idx) {
            let start = attributed.index(attributed.startIndex, offsetByCharacters: idx)
            let end = attributed.index(afterCharacter: start)
            attributed[start..<end].font = .system(size: 13, weight: .bold)
            if !isSelected {
                attributed[start..<end].foregroundColor = .accentColor
            }
        }
        return Text(attributed)
    }
}

@MainActor
private final class AppIconCache {
    static let shared = AppIconCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 120
        cache.totalCostLimit = 12 * 1024 * 1024 // 12 MB cap
    }

    func icon(forFile path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 32, height: 32)
        cache.setObject(img, forKey: key, cost: 32 * 32 * 4)
        return img
    }
}
