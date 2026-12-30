import LauncherCore
import SwiftUI

struct ActionPanelOverlay: View {
    let itemTitle: String
    let actions: [CommandAction]
    @Binding var searchQuery: String
    @Binding var selectedIndex: Int

    let onSelectAction: (CommandAction) -> Void
    let onDismiss: () -> Void

    @FocusState private var isFilterFocused: Bool

    var filteredActions: [CommandAction] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return actions }
        return actions.filter { action in
            FuzzyMatcher.bestScore(
                query: trimmed,
                title: action.title,
                subtitle: action.subtitle
            ) != nil
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(itemTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("Esc")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)

                Divider()

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filteredActions.enumerated()), id: \.element.id) { index, action in
                                let isSelected = index == selectedIndex
                                Button {
                                    onSelectAction(action)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: action.icon)
                                            .font(.system(size: 12))
                                            .foregroundStyle(
                                                isSelected
                                                    ? Color.white
                                                    : (action.isDestructive ? Color.red : Color.secondary)
                                            )
                                            .frame(width: 18)

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(action.title)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(
                                                    isSelected
                                                        ? Color.white
                                                        : (action.isDestructive ? Color.red : Color.primary)
                                                )
                                                .lineLimit(1)

                                            if let subtitle = action.subtitle, !subtitle.isEmpty {
                                                Text(subtitle)
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                                                    .lineLimit(1)
                                            }
                                        }

                                        Spacer(minLength: 4)

                                        if let shortcut = action.shortcutDisplay {
                                            Text(shortcut)
                                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                                .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(
                                                    isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.06),
                                                    in: RoundedRectangle(cornerRadius: 4)
                                                )
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? Color.accentColor : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(action.id)
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 220)
                    .onChange(of: selectedIndex) { newIdx in
                        if filteredActions.indices.contains(newIdx) {
                            proxy.scrollTo(filteredActions[newIdx].id, anchor: .center)
                        }
                    }
                }

                Divider()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("Search actions…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($isFilterFocused)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            .frame(width: 280)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
            .padding(.trailing, 10)
            .padding(.bottom, 38)
        }
        .onChange(of: searchQuery) { _ in
            selectedIndex = 0
        }
        .onAppear {
            Task { @MainActor in
                isFilterFocused = true
            }
        }
    }
}
