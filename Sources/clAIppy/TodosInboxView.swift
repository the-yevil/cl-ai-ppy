import MemoryKit
import SwiftUI

struct TodosInboxView: View {
    enum FilterTab: String, CaseIterable, Identifiable {
        case suggested = "Suggested"
        case active = "Active"
        case waiting = "Waiting"
        case completed = "Done"
        var id: String { rawValue }
    }

    @ObservedObject var memoryManager: MemoryManager
    let onOpenBrainDump: () -> Void
    let onOpenAmbientSettings: (() -> Void)?
    let onBack: () -> Void

    @State private var selectedTab: FilterTab = .suggested
    @State private var newTodoTitle: String = ""
    @State private var feedbackMessage: String?

    init(
        memoryManager: MemoryManager,
        onOpenBrainDump: @escaping () -> Void,
        onOpenAmbientSettings: (() -> Void)? = nil,
        onBack: @escaping () -> Void
    ) {
        self.memoryManager = memoryManager
        self.onOpenBrainDump = onOpenBrainDump
        self.onOpenAmbientSettings = onOpenAmbientSettings
        self.onBack = onBack
    }

    private var visibleTodos: [TodoItem] {
        switch selectedTab {
        case .suggested: return memoryManager.suggestedTodos
        case .active: return memoryManager.activeTodos
        case .waiting: return memoryManager.waitingOnTodos
        case .completed: return memoryManager.completedTodos
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            quickAddBar
            Divider()

            if visibleTodos.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(visibleTodos) { todo in
                            todoRow(todo)
                        }
                    }
                    .padding(10)
                }
            }

            if let feedbackMessage {
                Divider()
                HStack {
                    Text(feedbackMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if memoryManager.suggestedTodos.isEmpty && !memoryManager.activeTodos.isEmpty {
                selectedTab = .active
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Back")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Picker("", selection: $selectedTab) {
                Text("Suggested (\(memoryManager.suggestedTodos.count))").tag(FilterTab.suggested)
                Text("Active (\(memoryManager.activeTodos.count))").tag(FilterTab.active)
                Text("Waiting (\(memoryManager.waitingOnTodos.count))").tag(FilterTab.waiting)
                Text("Done (\(memoryManager.completedTodos.count))").tag(FilterTab.completed)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 390)

            Spacer()

            if let onOpenAmbientSettings {
                Button(action: onOpenAmbientSettings) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Always-On Quiet Assistant Settings")
            }

            Button(action: onOpenBrainDump) {
                Label("Brain-Dump", systemImage: "waveform")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var quickAddBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            TextField("Add a quick task and press Return…", text: $newTodoTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit {
                    addTask()
                }
            Button("Add", action: addTask)
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(newTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func todoRow(_ todo: TodoItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if todo.status == .suggested {
                Button {
                    memoryManager.acceptSuggestedTodo(todo)
                } label: {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Accept into Active Todos")
            } else {
                Button {
                    memoryManager.toggleComplete(todo)
                } label: {
                    Image(systemName: todo.status == .completed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(todo.status == .completed ? Color.green : Color.secondary)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(todo.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .strikethrough(todo.status == .completed)
                        .foregroundStyle(todo.status == .completed ? .secondary : .primary)

                    if todo.suggestedComplete && todo.status == .active {
                        Button {
                            memoryManager.toggleComplete(todo)
                        } label: {
                            Text("Confirm Done?")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.green.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 6) {
                    if todo.owner == .waitingOn {
                        Text("Waiting On")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.12), in: Capsule())
                    }
                    if let due = todo.dueHint, !due.isEmpty {
                        Label(due, systemImage: "clock")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                    if let app = todo.sourceApp, !app.isEmpty {
                        Text(app)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    if todo.reminderIdentifier != nil {
                        Label("In Reminders", systemImage: "bell.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.green)
                    }
                    if !todo.tags.isEmpty {
                        Text(todo.tags.prefix(3).map { "#\($0)" }.joined(separator: " "))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 6)

            if todo.status == .active {
                Menu {
                    Button("Snooze 15m") { memoryManager.snoozeTodo(id: todo.id, seconds: 15 * 60) }
                    Button("Snooze 1h") { memoryManager.snoozeTodo(id: todo.id, seconds: 3600) }
                    Button("Snooze Tomorrow") { memoryManager.snoozeTodo(id: todo.id, seconds: 24 * 3600) }
                } label: {
                    Image(systemName: "zzz")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 18)
                .help("Snooze deadline")
            }

            if todo.status != .completed && todo.reminderIdentifier == nil {
                Button {
                    exportToReminders(todo)
                } label: {
                    Image(systemName: "bell.badge.plus")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Send to Apple Reminders")
            }

            Button {
                if todo.status == .suggested {
                    memoryManager.dismissTodo(todo)
                } else {
                    memoryManager.deleteTodo(todo)
                }
            } label: {
                Image(systemName: todo.status == .suggested ? "xmark" : "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(todo.status == .suggested ? "Dismiss suggestion" : "Delete task")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checklist")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text("No \(selectedTab.rawValue.lowercased()) tasks")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Press ⌘⇧T anytime to speak or type a brain-dump and let cl(AI)ppy extract tasks automatically.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func addTask() {
        let trimmed = newTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = memoryManager.addManualTodo(title: trimmed)
        newTodoTitle = ""
        selectedTab = .active
    }

    private func exportToReminders(_ todo: TodoItem) {
        Task {
            do {
                try await memoryManager.exportToAppleReminders(todo)
                feedbackMessage = "Added \"\(todo.title)\" to Apple Reminders."
            } catch {
                feedbackMessage = error.localizedDescription
            }
        }
    }
}
