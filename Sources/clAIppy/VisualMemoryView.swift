import AppKit
import CaptureKit
import MemoryKit
import SwiftUI

struct VisualMemoryView: View {
    @ObservedObject var captureManager: CaptureManager
    @ObservedObject var memoryManager: MemoryManager
    let initialSelectedAssetID: UUID?

    let onCaptureArea: () -> Void
    let onToggleGIF: () -> Void
    let onCopyText: (String) -> Void
    let onBack: () -> Void

    @State private var searchQuery: String = ""
    @State private var selectedAssetID: UUID?
    @State private var editLabel: String = ""
    @State private var editTags: String = ""
    @State private var savedBanner: String?

    private var displayedAssets: [CapturedAsset] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return captureManager.assets
        }
        let hits = memoryManager.search(query: trimmed, limit: 40)
        let byID = Dictionary(uniqueKeysWithValues: captureManager.assets.map { ($0.id, $0) })
        var ordered: [CapturedAsset] = []
        var seen: Set<UUID> = []

        for hit in hits where hit.document.id.hasPrefix("asset:") {
            if let uuid = UUID(uuidString: String(hit.document.id.dropFirst(6))),
               let asset = byID[uuid],
               seen.insert(uuid).inserted {
                ordered.append(asset)
            }
        }
        return ordered
    }

    private var selectedAsset: CapturedAsset? {
        if let selectedAssetID,
           let match = displayedAssets.first(where: { $0.id == selectedAssetID }) {
            return match
        }
        return displayedAssets.first
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            searchBar
            Divider()

            if displayedAssets.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    assetList
                        .frame(width: 240)
                    Divider()
                    if let asset = selectedAsset {
                        assetDetail(asset)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if let initialSelectedAssetID {
                selectedAssetID = initialSelectedAssetID
            } else {
                selectedAssetID = captureManager.assets.first?.id
            }
            syncEditorFields()
        }
        .onChange(of: selectedAsset?.id) { _ in
            syncEditorFields()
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
            .help("Back (Esc)")

            Spacer()

            Text("Visual Memory & Captures")
                .font(.system(size: 12.5, weight: .semibold))

            Spacer()

            Button(action: onCaptureArea) {
                Label("Shot", systemImage: "camera.viewfinder")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button(action: onToggleGIF) {
                Label(
                    captureManager.isRecordingGIF ? "Stop GIF" : "GIF",
                    systemImage: captureManager.isRecordingGIF ? "stop.circle.fill" : "record.circle"
                )
                .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(captureManager.isRecordingGIF ? .red : .accentColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("Semantically search screenshots & GIFs by label, tag, or OCR text…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var assetList: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(displayedAssets) { asset in
                    let isSelected = selectedAsset?.id == asset.id
                    Button {
                        selectedAssetID = asset.id
                    } label: {
                        HStack(spacing: 8) {
                            thumbnailView(for: asset)
                                .frame(width: 46, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 5))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(asset.label)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                    .lineLimit(1)

                                HStack(spacing: 4) {
                                    Text(asset.kind == .gif ? "GIF" : "PNG")
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                        .foregroundStyle(isSelected ? Color.white : (asset.kind == .gif ? Color.pink : Color.accentColor))
                                    Text(asset.dimensionsText)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                                }
                            }
                            Spacer(minLength: 2)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? Color.accentColor : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
    }

    private func assetDetail(_ asset: CapturedAsset) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // Preview (downsampled & cached — avoids decoding full Retina/GIF bitmaps on every re-render)
                if let nsImage = CaptureImageCache.shared.image(forPath: asset.filePath, maxPixelSize: 900) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 155)
                        .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
                        )
                }

                // Label & Tags editor
                VStack(alignment: .leading, spacing: 6) {
                    Text("LABEL")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("Describe this capture…", text: $editLabel)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))

                    Text("TAGS (COMMA-SEPARATED)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("bug, ui, receipt, onboarding", text: $editTags)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))

                        Button("Save") {
                            let parsedTags = editTags
                                .split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            captureManager.updateAsset(id: asset.id, label: editLabel, tags: parsedTags)
                            savedBanner = "Indexed!"
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                savedBanner = nil
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    if let savedBanner {
                        Text(savedBanner)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.green)
                    }
                }

                // Action buttons
                HStack(spacing: 6) {
                    Button {
                        copyAssetToPasteboard(asset)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: asset.filePath)])
                    } label: {
                        Label("Finder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if !asset.ocrText.isEmpty {
                        Button {
                            onCopyText(asset.ocrText)
                        } label: {
                            Label("Copy OCR", systemImage: "text.viewfinder")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()

                    Button(role: .destructive) {
                        memoryManager.removeCapturedAsset(id: asset.id)
                        captureManager.deleteAsset(asset)
                        selectedAssetID = displayedAssets.first?.id
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // Extracted OCR text
                if !asset.ocrText.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("EXTRACTED OCR TEXT (INDEXED FOR SEMANTIC SEARCH)")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(asset.ocrText)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .padding(12)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.stack")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(searchQuery.isEmpty ? "No screenshots or GIFs captured yet" : "No semantic matches for \"\(searchQuery)\"")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Capture an area screenshot or record a Gifox-style GIF — cl(AI)ppy auto-OCRs, tags, and indexes it locally.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            HStack(spacing: 8) {
                Button("Capture Screenshot", action: onCaptureArea)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Record GIF", action: onToggleGIF)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func thumbnailView(for asset: CapturedAsset) -> some View {
        if let img = CaptureImageCache.shared.image(forPath: asset.filePath, maxPixelSize: 160) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                Color.primary.opacity(0.08)
                Image(systemName: asset.kind == .gif ? "record.circle" : "photo")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func syncEditorFields() {
        if let asset = selectedAsset {
            editLabel = asset.label
            editTags = asset.tags.joined(separator: ", ")
        } else {
            editLabel = ""
            editTags = ""
        }
    }

    private func copyAssetToPasteboard(_ asset: CapturedAsset) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let url = URL(fileURLWithPath: asset.filePath)
        if asset.kind == .screenshot, let img = NSImage(contentsOf: url) {
            pb.writeObjects([img, url as NSURL])
        } else {
            pb.writeObjects([url as NSURL])
        }
        savedBanner = "Copied to clipboard"
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            savedBanner = nil
        }
    }
}

/// Memory-bounded, ImageIO-downsampled thumbnail cache to keep Visual Memory GPU texture usage minimal.
@MainActor
private final class CaptureImageCache {
    static let shared = CaptureImageCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 80
        cache.totalCostLimit = 32 * 1024 * 1024 // 32 MB cap
    }

    func image(forPath path: String, maxPixelSize: CGFloat) -> NSImage? {
        let key = "\(Int(maxPixelSize)):\(path)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let url = URL(fileURLWithPath: path)
        guard let cgThumb = GIFEncoder.downsampleThumbnail(at: url, maxPixelSize: maxPixelSize) else {
            return nil
        }
        let nsImage = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
        let cost = cgThumb.bytesPerRow * cgThumb.height
        cache.setObject(nsImage, forKey: key, cost: cost)
        return nsImage
    }
}
