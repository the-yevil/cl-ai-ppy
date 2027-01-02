import AppKit
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import os
@preconcurrency import ScreenCaptureKit

private let captureLog = Logger(subsystem: "com.yevvinogradov.claippy", category: "Capture")

private final class FrameBufferOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private static let maxMemoryBudgetBytes = 96 * 1024 * 1024 // Hard 96 MB RAM cap during GIF capture
    private static let maxSingleFrameDelay: Double = 2.0

    private let lock = NSLock()
    private var frames: [GIFFrame] = []
    private var bufferedBytes: Int = 0
    private let frameDelay: Double
    private let maxFrames: Int
    // Disable intermediate GPU texture caching so Metal VRAM stays flat across long recordings.
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var singleFrameContinuation: CheckedContinuation<CGImage, Error>?

    init(fps: Int, maxDuration: TimeInterval) {
        self.frameDelay = 1.0 / Double(max(1, fps))
        self.maxFrames = max(1, Int(ceil(Double(fps) * maxDuration)))
    }

    init(singleFrameContinuation: CheckedContinuation<CGImage, Error>) {
        self.frameDelay = 0.1
        self.maxFrames = 1
        self.singleFrameContinuation = singleFrameContinuation
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        autoreleasepool {
            let ciImage = CIImage(cvImageBuffer: pixelBuffer)
            let rect = CGRect(
                x: 0,
                y: 0,
                width: CVPixelBufferGetWidth(pixelBuffer),
                height: CVPixelBufferGetHeight(pixelBuffer)
            )
            guard let cgImage = ciContext.createCGImage(ciImage, from: rect) else { return }

            lock.lock()
            if let cont = singleFrameContinuation {
                singleFrameContinuation = nil
                lock.unlock()
                cont.resume(returning: cgImage)
                return
            }

            let fingerprint = GIFEncoder.frameFingerprint(cgImage)
            if let lastIdx = frames.indices.last,
               frames[lastIdx].fingerprint == fingerprint,
               frames[lastIdx].delaySeconds + frameDelay <= Self.maxSingleFrameDelay {
                // Idle screen: extend previous frame's delay and immediately drop duplicate CGImage!
                frames[lastIdx].delaySeconds += frameDelay
                lock.unlock()
                return
            }

            let frame = GIFFrame(image: cgImage, delaySeconds: frameDelay, fingerprint: fingerprint)
            let estBytes = frame.estimatedMemoryBytes
            if frames.count < maxFrames && (bufferedBytes + estBytes) <= Self.maxMemoryBudgetBytes {
                frames.append(frame)
                bufferedBytes += estBytes
            }
            lock.unlock()
        }
    }

    func drainFrames() -> [GIFFrame] {
        lock.lock()
        defer { lock.unlock() }
        let copy = frames
        frames.removeAll(keepingCapacity: false)
        bufferedBytes = 0
        return copy
    }
}

/// Manages ScreenCaptureKit screenshots, Gifox-style animated GIF recording, Vision OCR,
/// and persisted capture metadata.
@MainActor
public final class CaptureManager: ObservableObject {
    @Published public private(set) var assets: [CapturedAsset] = []
    @Published public private(set) var isRecordingGIF: Bool = false
    @Published public private(set) var recordingElapsedSeconds: TimeInterval = 0
    @Published public private(set) var lastError: String?

    public let capturesDirectory: URL
    public var onAssetCaptured: (@MainActor (CapturedAsset) -> Void)?
    public var onAssetUpdated: (@MainActor (CapturedAsset) -> Void)?
    public var onGIFRecordingFinished: (@MainActor (CapturedAsset) -> Void)?

    private let ocrService: any OCRRecognizing
    private let metadataURL: URL
    private let regionSelector = RegionSelectorOverlay()
    private let recordingHUD = RecordingOverlayHUD()

    private var activeStream: SCStream?
    private var activeFrameBuffer: FrameBufferOutput?
    private var recordingConfig: GIFRecordingConfig?
    private var recordingStartTime: Date?
    private var recordingSourceApp: String?
    private var recordingTimer: Timer?

    public init(
        capturesDirectory: URL = CaptureManager.defaultCapturesDirectory(),
        ocrService: any OCRRecognizing = VisionOCRService()
    ) {
        self.capturesDirectory = capturesDirectory
        self.metadataURL = capturesDirectory.appendingPathComponent("captures.json")
        self.ocrService = ocrService
        loadAssets()
    }

    public static func defaultCapturesDirectory() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return appSupport
            .appendingPathComponent("clAIppy", isDirectory: true)
            .appendingPathComponent("Captures", isDirectory: true)
    }

    public static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    public static func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    // MARK: - Screenshot Capture

    public func captureInteractiveArea(sourceAppName: String?) async throws -> CapturedAsset {
        // Verify permission via ScreenCaptureKit directly (CGPreflightScreenCaptureAccess can return stale false).
        _ = try await shareableContent()

        guard let cocoaRect = await regionSelector.selectRegion(
            prompt: "Drag to capture screenshot · Esc to cancel"
        ) else {
            throw CaptureError.cancelled
        }

        // Wait one frame for overlay windows to fully disappear
        try? await Task.sleep(nanoseconds: 120_000_000)
        let cgImage = try await captureScreenRect(cocoaRect)
        return try await persistScreenshot(cgImage: cgImage, sourceAppName: sourceAppName)
    }

    public func captureFullDisplay(sourceAppName: String?) async throws -> CapturedAsset {
        let content = try await shareableContent()
        guard let display = content.displays.first else {
            throw CaptureError.noDisplayFound
        }
        let fullRect = CGRect(
            x: 0,
            y: 0,
            width: CGFloat(display.width),
            height: CGFloat(display.height)
        )
        let cgImage = try await captureDisplay(display, sourceRect: fullRect)
        return try await persistScreenshot(cgImage: cgImage, sourceAppName: sourceAppName)
    }

    private func persistScreenshot(
        cgImage: CGImage,
        sourceAppName: String?
    ) async throws -> CapturedAsset {
        let id = UUID()
        let createdAt = Date()
        let shortID = String(id.uuidString.prefix(8)).lowercased()
        let filename = "clAIppy-screenshot-\(CapturedAsset.filenameTimestamp(for: createdAt))-\(shortID).png"
        let fileURL = capturesDirectory.appendingPathComponent(filename)

        async let ocrTask = ocrService.recognizeText(in: cgImage)
        async let visualTask = ocrService.classifyImage(cgImage)
        let (ocrText, visualLabels) = await (ocrTask, visualTask)

        let tags = VisionOCRService.autoSuggestTags(
            from: ocrText,
            sourceAppName: sourceAppName,
            kind: .screenshot,
            visualLabels: visualLabels,
            createdAt: createdAt,
            createdByClaippy: true
        )
        let label = VisionOCRService.suggestDefaultLabel(
            from: ocrText,
            sourceAppName: sourceAppName,
            kind: .screenshot,
            date: createdAt
        )

        let description = "\(label) | Created via cl(AI)ppy | Tags: \(tags.joined(separator: ", "))"
        try GIFEncoder.writePNG(cgImage, to: fileURL, createdAt: createdAt, description: description)
        CaptureFileMetadata.apply(
            to: fileURL,
            tags: tags,
            createdAt: createdAt,
            kind: .screenshot,
            sourceAppName: sourceAppName,
            createdByClaippy: true
        )

        let asset = CapturedAsset(
            id: id,
            kind: .screenshot,
            filePath: fileURL.path,
            label: label,
            tags: tags,
            ocrText: ocrText,
            sourceAppName: sourceAppName,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            createdAt: createdAt,
            createdByClaippy: true
        )

        insertAsset(asset)
        return asset
    }

    // MARK: - GIF Recording (Gifox-style)

    public func startInteractiveGIFRecording(
        sourceAppName: String?,
        config: GIFRecordingConfig = GIFRecordingConfig()
    ) async throws {
        guard !isRecordingGIF else { return }

        // Probe ScreenCaptureKit directly as source of truth (avoids CGPreflightScreenCaptureAccess false-negative loops).
        _ = try await shareableContent()

        guard let cocoaRect = await regionSelector.selectRegion(
            prompt: "Drag region to record GIF · Esc to cancel"
        ) else {
            throw CaptureError.cancelled
        }

        try? await Task.sleep(nanoseconds: 140_000_000)

        // Show floating Gifox-style red frame + Stop HUD first so we can exclude its window IDs from SCStream
        recordingHUD.show(around: cocoaRect) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isRecordingGIF else { return }
                if let asset = try? await self.stopGIFRecording() {
                    self.onGIFRecordingFinished?(asset)
                }
            }
        }

        let content: SCShareableContent
        do {
            content = try await shareableContent()
        } catch {
            recordingHUD.hide()
            throw error
        }

        guard let (display, localSourceRect, scale) = resolveDisplayAndSourceRect(
            forCocoaRect: cocoaRect,
            displays: content.displays
        ) else {
            recordingHUD.hide()
            throw CaptureError.noDisplayFound
        }

        let hudIDs = recordingHUD.windowIDs
        let excludedWindows = content.windows.filter { hudIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)

        let streamConfig = SCStreamConfiguration()
        let pixelDims = GIFEncoder.computeCapturePixelDimensions(
            logicalSize: localSourceRect.size,
            backingScale: scale,
            maxDimension: config.maxDimension,
            isGIF: true
        )
        streamConfig.sourceRect = localSourceRect
        streamConfig.width = pixelDims.width
        streamConfig.height = pixelDims.height
        streamConfig.scalesToFit = true
        streamConfig.queueDepth = 3
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        streamConfig.showsCursor = true
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA

        let buffer = FrameBufferOutput(fps: config.fps, maxDuration: config.maxDurationSeconds)
        let stream = SCStream(filter: filter, configuration: streamConfig, delegate: nil)
        let queue = DispatchQueue(label: "com.claippy.capture.gif", qos: .userInitiated)
        do {
            try stream.addStreamOutput(buffer, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            recordingHUD.hide()
            captureLog.error("SCStream startCapture failed: \(error.localizedDescription, privacy: .public)")
            throw CaptureError.captureFailed(error.localizedDescription)
        }

        captureLog.info("Started GIF recording (\(pixelDims.width)x\(pixelDims.height) @ \(config.fps)fps)")

        activeStream = stream
        activeFrameBuffer = buffer
        recordingConfig = config
        recordingStartTime = Date()
        recordingSourceApp = sourceAppName
        recordingElapsedSeconds = 0
        isRecordingGIF = true
        lastError = nil

        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let start = self.recordingStartTime else { return }
                let elapsed = Date().timeIntervalSince(start)
                self.recordingElapsedSeconds = elapsed
                self.recordingHUD.updateElapsed(elapsed)
                if let maxDur = self.recordingConfig?.maxDurationSeconds, elapsed >= maxDur {
                    if let asset = try? await self.stopGIFRecording() {
                        self.onGIFRecordingFinished?(asset)
                    }
                }
            }
        }
    }

    @discardableResult
    public func stopGIFRecording() async throws -> CapturedAsset {
        recordingHUD.hide()
        guard isRecordingGIF, let stream = activeStream, let buffer = activeFrameBuffer else {
            throw CaptureError.noFramesRecorded
        }

        recordingTimer?.invalidate()
        recordingTimer = nil

        try? await stream.stopCapture()
        let frames = buffer.drainFrames()
        let config = recordingConfig ?? GIFRecordingConfig()
        let duration = recordingStartTime.map { Date().timeIntervalSince($0) } ?? 0
        let sourceApp = recordingSourceApp

        activeStream = nil
        activeFrameBuffer = nil
        recordingConfig = nil
        recordingStartTime = nil
        recordingSourceApp = nil
        isRecordingGIF = false
        recordingElapsedSeconds = 0

        guard !frames.isEmpty else {
            throw CaptureError.noFramesRecorded
        }

        let id = UUID()
        let createdAt = Date()
        let shortID = String(id.uuidString.prefix(8)).lowercased()
        let filename = "clAIppy-gif-\(CapturedAsset.filenameTimestamp(for: createdAt))-\(shortID).gif"
        let outputURL = capturesDirectory.appendingPathComponent(filename)

        // Sample up to 3 keyframes (start, middle, end) for OCR + visual classification
        let keyframeIndices: [Int] = {
            if frames.count == 1 { return [0] }
            if frames.count == 2 { return [0, 1] }
            return [0, frames.count / 2, frames.count - 1]
        }()

        var ocrLines: [String] = []
        var seenLines: Set<String> = []
        var visualLabels: [String] = []
        for idx in keyframeIndices {
            let img = frames[idx].image
            async let textTask = ocrService.recognizeText(in: img)
            async let labelTask = ocrService.classifyImage(img)
            let (text, labels) = await (textTask, labelTask)
            for line in text.split(whereSeparator: \.isNewline) {
                let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty, seenLines.insert(clean).inserted {
                    ocrLines.append(clean)
                }
            }
            visualLabels.append(contentsOf: labels)
        }
        let mergedOCR = ocrLines.joined(separator: "\n")

        let tags = VisionOCRService.autoSuggestTags(
            from: mergedOCR,
            sourceAppName: sourceApp,
            kind: .gif,
            visualLabels: visualLabels,
            createdAt: createdAt,
            createdByClaippy: true
        )
        let label = VisionOCRService.suggestDefaultLabel(
            from: mergedOCR,
            sourceAppName: sourceApp,
            kind: .gif,
            date: createdAt
        )
        let description = "\(label) | Created via cl(AI)ppy | Tags: \(tags.joined(separator: ", "))"

        let dimensions = try await Task.detached(priority: .userInitiated) {
            try GIFEncoder.encode(
                frames: frames,
                to: outputURL,
                maxDimension: config.maxDimension,
                loopCount: config.loopCount,
                createdAt: createdAt,
                description: description
            )
        }.value

        CaptureFileMetadata.apply(
            to: outputURL,
            tags: tags,
            createdAt: createdAt,
            kind: .gif,
            sourceAppName: sourceApp,
            createdByClaippy: true
        )

        let asset = CapturedAsset(
            id: id,
            kind: .gif,
            filePath: outputURL.path,
            label: label,
            tags: tags,
            ocrText: mergedOCR,
            sourceAppName: sourceApp,
            pixelWidth: dimensions.width,
            pixelHeight: dimensions.height,
            frameCount: frames.count,
            durationSeconds: duration,
            createdAt: createdAt,
            createdByClaippy: true
        )

        insertAsset(asset)
        return asset
    }

    // MARK: - Asset Management

    public func updateAsset(id: UUID, label: String, tags: [String]) {
        guard let idx = assets.firstIndex(where: { $0.id == id }) else { return }
        assets[idx].label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        assets[idx].tags = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let updated = assets[idx]
        CaptureFileMetadata.apply(
            to: URL(fileURLWithPath: updated.filePath),
            tags: updated.tags,
            createdAt: updated.createdAt,
            kind: updated.kind,
            sourceAppName: updated.sourceAppName,
            createdByClaippy: updated.createdByClaippy
        )
        saveAssets()
        onAssetUpdated?(updated)
    }

    /// Re-runs Vision OCR + visual classification + creation date/origin tagging on an existing capture.
    public func retagAsset(id: UUID) async {
        guard let idx = assets.firstIndex(where: { $0.id == id }) else { return }
        let existing = assets[idx]
        let fileURL = URL(fileURLWithPath: existing.filePath)

        var ocrText = existing.ocrText
        var visualLabels: [String] = []
        if let cgImage = GIFEncoder.downsampleThumbnail(at: fileURL, maxPixelSize: 1600) {
            async let ocrTask = ocrService.recognizeText(in: cgImage)
            async let visualTask = ocrService.classifyImage(cgImage)
            let (newOCR, labels) = await (ocrTask, visualTask)
            if !newOCR.isEmpty {
                ocrText = newOCR
            }
            visualLabels = labels
        }

        let suggested = VisionOCRService.autoSuggestTags(
            from: ocrText,
            sourceAppName: existing.sourceAppName,
            kind: existing.kind,
            visualLabels: visualLabels,
            createdAt: existing.createdAt,
            createdByClaippy: existing.createdByClaippy
        )
        var seen: Set<String> = []
        let merged = (suggested + existing.tags).filter { seen.insert($0).inserted }

        guard let currentIdx = assets.firstIndex(where: { $0.id == id }) else { return }
        assets[currentIdx].ocrText = ocrText
        assets[currentIdx].tags = Array(merged.prefix(12))
        let updated = assets[currentIdx]
        CaptureFileMetadata.apply(
            to: fileURL,
            tags: updated.tags,
            createdAt: updated.createdAt,
            kind: updated.kind,
            sourceAppName: updated.sourceAppName,
            createdByClaippy: updated.createdByClaippy
        )
        saveAssets()
        onAssetUpdated?(updated)
    }

    public func deleteAsset(_ asset: CapturedAsset) {
        assets.removeAll { $0.id == asset.id }
        try? FileManager.default.removeItem(atPath: asset.filePath)
        saveAssets()
    }

    public func insertAsset(_ asset: CapturedAsset) {
        assets.removeAll { $0.id == asset.id }
        assets.insert(asset, at: 0)
        saveAssets()
        onAssetCaptured?(asset)
    }

    // MARK: - ScreenCaptureKit Helpers

    private func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            let nsErr = error as NSError
            captureLog.warning("SCShareableContent failed (domain=\(nsErr.domain, privacy: .public), code=\(nsErr.code)): \(nsErr.localizedDescription, privacy: .public)")
            // SCStreamError.userDeclined == -3801 (or TCC permission error)
            if nsErr.code == -3801 || nsErr.localizedDescription.lowercased().contains("declined") || nsErr.localizedDescription.lowercased().contains("permission") {
                _ = CGRequestScreenCaptureAccess()
                throw CaptureError.screenRecordingPermissionDenied
            }
            throw CaptureError.captureFailed(error.localizedDescription)
        }
    }

    private func captureScreenRect(_ cocoaRect: CGRect) async throws -> CGImage {
        let content = try await shareableContent()
        guard let (display, localSourceRect, scale) = resolveDisplayAndSourceRect(
            forCocoaRect: cocoaRect,
            displays: content.displays
        ) else {
            throw CaptureError.noDisplayFound
        }
        return try await captureDisplay(display, sourceRect: localSourceRect, scale: scale)
    }

    private func captureDisplay(
        _ display: SCDisplay,
        sourceRect: CGRect,
        scale: CGFloat = 2.0
    ) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = max(2, Int(sourceRect.width * scale))
        config.height = max(2, Int(sourceRect.height * scale))
        config.scalesToFit = true
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA

        if #available(macOS 14.0, *) {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
        } else {
            return try await withCheckedThrowingContinuation { continuation in
                let buffer = FrameBufferOutput(singleFrameContinuation: continuation)
                let stream = SCStream(filter: filter, configuration: config, delegate: nil)
                let queue = DispatchQueue(label: "com.claippy.capture.single", qos: .userInitiated)
                do {
                    try stream.addStreamOutput(buffer, type: .screen, sampleHandlerQueue: queue)
                    Task {
                        try? await stream.startCapture()
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        try? await stream.stopCapture()
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func resolveDisplayAndSourceRect(
        forCocoaRect cocoaRect: CGRect,
        displays: [SCDisplay]
    ) -> (SCDisplay, CGRect, CGFloat)? {
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.height ?? 0
        let center = CGPoint(x: cocoaRect.midX, y: cocoaRect.midY)

        let screen = screens.first { $0.frame.contains(center) } ?? NSScreen.main ?? screens.first
        guard let screen else { return nil }

        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let display = displays.first { $0.displayID == displayID } ?? displays.first
        guard let display else { return nil }

        // Convert Cocoa bottom-left screen rect into display-local top-left coordinates for SCStreamConfiguration.sourceRect
        let displayTopInCocoa = screen.frame.maxY
        let localX = max(0, cocoaRect.minX - screen.frame.minX)
        let localY = max(0, displayTopInCocoa - cocoaRect.maxY)
        let clampedW = min(cocoaRect.width, CGFloat(display.width) - localX)
        let clampedH = min(cocoaRect.height, CGFloat(display.height) - localY)
        let _ = primaryHeight

        return (
            display,
            CGRect(x: localX, y: localY, width: max(1, clampedW), height: max(1, clampedH)),
            screen.backingScaleFactor
        )
    }

    // MARK: - Persistence

    private func loadAssets() {
        guard let data = try? Data(contentsOf: metadataURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if var decoded = try? decoder.decode([CapturedAsset].self, from: data) {
            decoded = decoded.filter { FileManager.default.fileExists(atPath: $0.filePath) }
            var mutated = false
            for idx in decoded.indices where decoded[idx].tags.isEmpty {
                let autoTags = VisionOCRService.autoSuggestTags(
                    from: decoded[idx].ocrText,
                    sourceAppName: decoded[idx].sourceAppName,
                    kind: decoded[idx].kind,
                    visualLabels: [],
                    createdAt: decoded[idx].createdAt,
                    createdByClaippy: decoded[idx].createdByClaippy
                )
                decoded[idx].tags = autoTags
                CaptureFileMetadata.apply(
                    to: URL(fileURLWithPath: decoded[idx].filePath),
                    tags: autoTags,
                    createdAt: decoded[idx].createdAt,
                    kind: decoded[idx].kind,
                    sourceAppName: decoded[idx].sourceAppName,
                    createdByClaippy: decoded[idx].createdByClaippy
                )
                mutated = true
            }
            assets = decoded
            if mutated {
                saveAssets()
            }
        }
    }

    private func saveAssets() {
        try? FileManager.default.createDirectory(at: capturesDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(assets) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }
}
