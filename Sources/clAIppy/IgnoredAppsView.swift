import clAIppyCore
import SwiftUI

struct IgnoredAppsView: View {
    @ObservedObject var clipboardManager: ClipboardManager
    let onBack: () -> Void

    private var recentApps: [IgnoredAppEntry] {
        var seen = Set<String>()
        var results: [IgnoredAppEntry] = []
        for item in clipboardManager.history {
            guard let bundleID = item.sourceAppBundleID,
                  let name = item.sourceAppName,
                  seen.insert(bundleID).inserted else { continue }
            results.append(IgnoredAppEntry(bundleID: bundleID, displayName: name))
        }
        return results
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sectionHeader("Currently Ignored")
                    if clipboardManager.ignoredApps.isEmpty {
                        Text("No apps ignored yet. Copies from ignored apps are skipped automatically.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 4) {
                            ForEach(clipboardManager.ignoredApps) { app in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.displayName)
                                            .font(.system(size: 12, weight: .medium))
                                        Text(app.bundleID)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Remove") {
                                        clipboardManager.unignoreApp(bundleID: app.bundleID)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }

                    sectionHeader("Recommended Privacy Apps")
                    VStack(spacing: 4) {
                        ForEach(IgnoredAppEntry.recommendedPresets) { preset in
                            let isIgnored = clipboardManager.ignoredApps.contains {
                                $0.bundleID.caseInsensitiveCompare(preset.bundleID) == .orderedSame
                            }
                            HStack {
                                Text(preset.displayName)
                                    .font(.system(size: 12))
                                Spacer()
                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { isIgnored },
                                        set: { enabled in
                                            if enabled {
                                                clipboardManager.ignoreApp(
                                                    bundleID: preset.bundleID,
                                                    displayName: preset.displayName
                                                )
                                            } else {
                                                clipboardManager.unignoreApp(bundleID: preset.bundleID)
                                            }
                                        }
                                    )
                                )
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    if !recentApps.isEmpty {
                        sectionHeader("Recent Apps in History")
                        VStack(spacing: 4) {
                            ForEach(recentApps) { app in
                                HStack {
                                    Text(app.displayName)
                                        .font(.system(size: 12))
                                    Spacer()
                                    Button("Ignore") {
                                        clipboardManager.ignoreApp(
                                            bundleID: app.bundleID,
                                            displayName: app.displayName
                                        )
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
                .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var headerBar: some View {
        HStack {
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

            Text("Ignored Apps")
                .font(.system(size: 12, weight: .semibold))

            Spacer()

            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}
