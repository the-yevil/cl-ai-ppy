import CaptureKit
import CoreGraphics
import Foundation
import ImageIO
import LauncherCore
import Testing

private func makeSolidImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(red: red, green: green, blue: blue, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

private final class StubOCR: OCRRecognizing, Sendable {
    let text: String
    init(_ text: String) { self.text = text }
    func recognizeText(in cgImage: CGImage) async -> String { text }
}

@Suite("CaptureKit")
@MainActor
struct CaptureTests {
    @Test("GIFEncoder writes a valid multi-frame animated GIF and scales large frames")
    func gifEncoderWritesAnimatedGIF() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gif-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let frames = [
            GIFFrame(image: makeSolidImage(width: 400, height: 200, red: 1, green: 0, blue: 0), delaySeconds: 0.1),
            GIFFrame(image: makeSolidImage(width: 400, height: 200, red: 0, green: 1, blue: 0), delaySeconds: 0.1),
            GIFFrame(image: makeSolidImage(width: 400, height: 200, red: 0, green: 0, blue: 1), delaySeconds: 0.1),
        ]

        let outputURL = tempDir.appendingPathComponent("demo.gif")
        let dims = try GIFEncoder.encode(frames: frames, to: outputURL, maxDimension: 200, loopCount: 0)

        #expect(dims.width == 200)
        #expect(dims.height == 100)

        let data = try Data(contentsOf: outputURL)
        #expect(String(data: data.prefix(6), encoding: .ascii)?.hasPrefix("GIF8") == true)

        let source = try #require(CGImageSourceCreateWithURL(outputURL as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 3)
    }

    @Test("VisionOCRService auto-suggests semantic tags and default labels")
    func ocrTaggingAndLabelSuggestion() {
        let ocr = """
        Fatal error: Unexpectedly found nil while unwrapping
        func fetchUser() async -> String
        https://localhost:41923/v1/health
        """
        let tags = VisionOCRService.autoSuggestTags(from: ocr, sourceAppName: "Xcode")
        #expect(tags.contains("xcode"))
        #expect(tags.contains("error"))
        #expect(tags.contains("code"))
        #expect(tags.contains("url"))

        let label = VisionOCRService.suggestDefaultLabel(from: ocr, sourceAppName: "Xcode", kind: .screenshot)
        #expect(label.contains("Fatal error"))
    }

    @Test("CaptureManager persists, updates labels/tags, and removes captured assets")
    func captureManagerPersistenceAndTagging() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-mgr-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pngURL = tempDir.appendingPathComponent("sample.png")
        try GIFEncoder.writePNG(makeSolidImage(width: 64, height: 64, red: 0.2, green: 0.4, blue: 0.9), to: pngURL)

        let manager = CaptureManager(capturesDirectory: tempDir, ocrService: StubOCR("Pricing Table Q4"))
        var capturedCallbackCount = 0
        var updatedCallbackCount = 0
        manager.onAssetCaptured = { _ in capturedCallbackCount += 1 }
        manager.onAssetUpdated = { _ in updatedCallbackCount += 1 }

        let asset = CapturedAsset(
            kind: .screenshot,
            filePath: pngURL.path,
            label: "Pricing Table Q4",
            tags: ["finance"],
            ocrText: "Pricing Table Q4",
            sourceAppName: "Safari",
            pixelWidth: 64,
            pixelHeight: 64
        )
        manager.insertAsset(asset)
        #expect(capturedCallbackCount == 1)
        #expect(manager.assets.count == 1)

        manager.updateAsset(id: asset.id, label: "Q4 Enterprise Pricing", tags: ["pricing", "sales"])
        #expect(updatedCallbackCount == 1)
        #expect(manager.assets.first?.label == "Q4 Enterprise Pricing")
        #expect(manager.assets.first?.tags == ["pricing", "sales"])

        // Reload from disk to confirm metadata persistence
        let reloaded = CaptureManager(capturesDirectory: tempDir, ocrService: StubOCR(""))
        #expect(reloaded.assets.count == 1)
        #expect(reloaded.assets.first?.label == "Q4 Enterprise Pricing")

        reloaded.deleteAsset(reloaded.assets[0])
        #expect(reloaded.assets.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: pngURL.path))
    }

    @Test("CaptureCommandProvider exposes screenshot and GIF actions")
    func captureCommandProviderSearch() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-provider-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = CaptureManager(capturesDirectory: tempDir, ocrService: StubOCR(""))
        let provider = CaptureCommandProvider(
            captureManager: manager,
            onCaptureArea: {},
            onCaptureFullScreen: {},
            onToggleGIFRecording: {},
            onOpenVisualMemory: {}
        )

        let gifMatches = await provider.results(for: "gifox")
        #expect(gifMatches.contains { $0.id == "capture.gif" })

        let shotMatches = await provider.results(for: "screenshot")
        #expect(shotMatches.contains { $0.id == "capture.area" })
    }

    @Test("GIFEncoder deduplicates idle frames, caps Retina GIF dimensions, and downsamples thumbnails")
    func performanceDeduplicationAndThumbnailDownsampling() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("perf-cap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Consecutive identical frames collapse into one frame with accumulated delay
        let imgA = makeSolidImage(width: 120, height: 80, red: 0.2, green: 0.6, blue: 0.8)
        let imgB = makeSolidImage(width: 120, height: 80, red: 0.9, green: 0.1, blue: 0.1)
        let rawFrames = [
            GIFFrame(image: imgA, delaySeconds: 0.1),
            GIFFrame(image: imgA, delaySeconds: 0.1),
            GIFFrame(image: imgA, delaySeconds: 0.1),
            GIFFrame(image: imgA, delaySeconds: 0.1),
            GIFFrame(image: imgB, delaySeconds: 0.1),
        ]
        let compact = GIFEncoder.deduplicateConsecutiveFrames(rawFrames)
        #expect(compact.count == 2)
        #expect(abs(compact[0].delaySeconds - 0.4) < 0.001)

        // 2. GIF capture dimensions cap to 1x logical and maxDimension with even pixel alignment
        let dims = GIFEncoder.computeCapturePixelDimensions(
            logicalSize: CGSize(width: 1800, height: 1000),
            backingScale: 2.0,
            maxDimension: 1280,
            isGIF: true
        )
        #expect(dims.width == 1280)
        #expect(dims.width % 2 == 0)
        #expect(dims.height % 2 == 0)
        #expect(dims.height <= 720)

        // 3. ImageIO thumbnail downsampling produces bounded bitmap dimensions
        let pngURL = tempDir.appendingPathComponent("large.png")
        try GIFEncoder.writePNG(makeSolidImage(width: 600, height: 300, red: 0.3, green: 0.3, blue: 0.7), to: pngURL)
        let thumb = try #require(GIFEncoder.downsampleThumbnail(at: pngURL, maxPixelSize: 120))
        #expect(max(thumb.width, thumb.height) <= 120)
    }

    @Test("Auto-tagging tags screenshots & GIFs with kind, claippy origin, creation date, OCR, visual labels, and Finder tags")
    func autoTaggingAndCreationMetadata() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("autotag-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 31
        comps.hour = 14
        comps.minute = 45
        comps.second = 10
        let fixedDate = Calendar(identifier: .gregorian).date(from: comps)!

        let shotTags = VisionOCRService.autoSuggestTags(
            from: "git push origin main\nhttps://github.com/the-yevil/cl-ai-ppy",
            sourceAppName: "Terminal",
            kind: .screenshot,
            visualLabels: ["text", "chart"],
            createdAt: fixedDate,
            createdByClaippy: true
        )
        #expect(shotTags.contains("screenshot"))
        #expect(shotTags.contains("claippy"))
        #expect(shotTags.contains("2026-12-31"))
        #expect(shotTags.contains("terminal"))
        #expect(shotTags.contains("git"))
        #expect(shotTags.contains("url"))
        #expect(shotTags.contains("chart"))

        let gifTags = VisionOCRService.autoSuggestTags(
            from: "Invoice total $299 USD",
            sourceAppName: "Safari",
            kind: .gif,
            visualLabels: ["document"],
            createdAt: fixedDate,
            createdByClaippy: true
        )
        #expect(gifTags.contains("gif"))
        #expect(gifTags.contains("claippy"))
        #expect(gifTags.contains("2026-12-31"))
        #expect(gifTags.contains("safari"))
        #expect(gifTags.contains("finance"))
        #expect(gifTags.contains("document"))

        // Verify PNG embeds creation metadata + Finder tags are written cleanly
        let pngURL = tempDir.appendingPathComponent("clAIppy-screenshot-\(CapturedAsset.filenameTimestamp(for: fixedDate))-test.png")
        try GIFEncoder.writePNG(
            makeSolidImage(width: 64, height: 64, red: 0.1, green: 0.5, blue: 0.8),
            to: pngURL,
            createdAt: fixedDate,
            description: "Created via cl(AI)ppy"
        )
        CaptureFileMetadata.apply(
            to: pngURL,
            tags: shotTags,
            createdAt: fixedDate,
            kind: .screenshot,
            sourceAppName: "Terminal",
            createdByClaippy: true
        )

        let source = try #require(CGImageSourceCreateWithURL(pngURL as CFURL, nil))
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let pngDict = props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let exifDict = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect((pngDict?[kCGImagePropertyPNGSoftware] as? String) == "cl(AI)ppy")
        let embeddedDate = (pngDict?[kCGImagePropertyPNGCreationTime] as? String)
            ?? (exifDict?[kCGImagePropertyExifDateTimeOriginal] as? String)
        #expect(embeddedDate?.hasPrefix("2026:12:31") == true)

        let finderTags = CaptureFileMetadata.readFinderTags(at: pngURL)
        #expect(finderTags.contains("claippy"))
        #expect(finderTags.contains("screenshot"))
        #expect(finderTags.contains("2026-12-31"))
    }
}
