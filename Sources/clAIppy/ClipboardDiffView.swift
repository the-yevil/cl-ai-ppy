import clAIppyCore
import SwiftUI

struct ClipboardDiffView: View {
    let older: ClipboardItem
    let newer: ClipboardItem
    let onSwap: () -> Void
    let onBack: () -> Void
    let onCopyText: (String) -> Void

    @State private var mode: DiffMode = .auto

    private var olderText: String { older.content.textValue ?? "" }
    private var newerText: String { newer.content.textValue ?? "" }

    private var result: DiffResult {
        ClipboardDiff.diff(older: olderText, newer: newerText, mode: mode)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            comparisonMetaBar
            Divider()
            diffCanvas
            Divider()
            actionBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Header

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
            .help("Back to history (Esc)")

            Spacer()

            Picker("Mode", selection: $mode) {
                ForEach(DiffMode.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 155)

            Spacer()

            Button(action: onSwap) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Swap A and B")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Metadata & Stats

    private var comparisonMetaBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("A")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                    Text(older.safePreviewTitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text("B")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.16), in: RoundedRectangle(cornerRadius: 3))
                    Text(newer.safePreviewTitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if result.isIdentical {
                Text("Identical")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            } else {
                HStack(spacing: 4) {
                    if result.addedCount > 0 {
                        Text("+\(result.addedCount)")
                            .foregroundStyle(.green)
                    }
                    if result.removedCount > 0 {
                        Text("-\(result.removedCount)")
                            .foregroundStyle(.red)
                    }
                }
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Diff Canvas

    private var diffCanvas: some View {
        ScrollView([.vertical]) {
            if result.resolvedMode == .lines {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(result.segments) { segment in
                        HStack(alignment: .top, spacing: 6) {
                            Text(lineMarker(for: segment.kind))
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(markerColor(for: segment.kind))
                                .frame(width: 12, alignment: .center)

                            Text(segment.text.isEmpty ? " " : segment.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(textColor(for: segment.kind))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(lineBackground(for: segment.kind))
                    }
                }
                .padding(.vertical, 6)
            } else {
                Text(inlineAttributedDiff)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var inlineAttributedDiff: AttributedString {
        var combined = AttributedString()
        for segment in result.segments {
            var part = AttributedString(segment.text)
            switch segment.kind {
            case .unchanged:
                part.foregroundColor = Color.primary
            case .added:
                part.foregroundColor = Color.green
                part.backgroundColor = Color.green.opacity(0.18)
            case .removed:
                part.foregroundColor = Color.red
                part.backgroundColor = Color.red.opacity(0.18)
                part.strikethroughStyle = .single
            }
            combined.append(part)
        }
        return combined
    }

    private func lineMarker(for kind: DiffSegmentKind) -> String {
        switch kind {
        case .unchanged: return " "
        case .added: return "+"
        case .removed: return "-"
        }
    }

    private func markerColor(for kind: DiffSegmentKind) -> Color {
        switch kind {
        case .unchanged: return Color.secondary.opacity(0.5)
        case .added: return Color.green
        case .removed: return Color.red
        }
    }

    private func textColor(for kind: DiffSegmentKind) -> Color {
        switch kind {
        case .unchanged: return Color.primary
        case .added: return Color.green
        case .removed: return Color.red
        }
    }

    private func lineBackground(for kind: DiffSegmentKind) -> Color {
        switch kind {
        case .unchanged: return .clear
        case .added: return Color.green.opacity(0.12)
        case .removed: return Color.red.opacity(0.12)
        }
    }

    // MARK: - Action Bar

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button("Copy Unified Diff") {
                onCopyText(result.unifiedText)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer()

            Button("Copy A") {
                onCopyText(olderText)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)

            Text("·")
                .foregroundStyle(.tertiary)

            Button("Copy B") {
                onCopyText(newerText)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
