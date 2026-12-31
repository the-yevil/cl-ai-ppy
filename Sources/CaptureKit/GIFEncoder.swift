import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct GIFFrame: @unchecked Sendable {
    public let image: CGImage
    public var delaySeconds: Double
    public let fingerprint: UInt64

    public init(image: CGImage, delaySeconds: Double, fingerprint: UInt64? = nil) {
        self.image = image
        self.delaySeconds = max(0.02, delaySeconds)
        self.fingerprint = fingerprint ?? GIFEncoder.frameFingerprint(image)
    }

    public var estimatedMemoryBytes: Int {
        image.bytesPerRow * image.height
    }
}

/// Pure native macOS ImageIO animated GIF & PNG encoder with idle-frame deduplication
/// and low-memory thumbnail downsampling (zero external dependencies).
public enum GIFEncoder {
    public static func encode(
        frames: [GIFFrame],
        to destinationURL: URL,
        maxDimension: CGFloat = 1280,
        loopCount: Int = 0,
        createdAt: Date = Date(),
        description: String? = nil
    ) throws -> (width: Int, height: Int) {
        guard !frames.isEmpty else {
            throw CaptureError.noFramesRecorded
        }

        let compactFrames = deduplicateConsecutiveFrames(frames)

        let dir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            compactFrames.count,
            nil
        ) else {
            throw CaptureError.encodingFailed("Could not initialize GIF destination.")
        }

        let exifTimestamp = exifDateString(for: createdAt)
        var tiffDict: [CFString: Any] = [
            kCGImagePropertyTIFFSoftware: "cl(AI)ppy",
            kCGImagePropertyTIFFDateTime: exifTimestamp,
        ]
        if let description, !description.isEmpty {
            tiffDict[kCGImagePropertyTIFFImageDescription] = description
        }
        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: loopCount,
            ],
            kCGImagePropertyTIFFDictionary: tiffDict,
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        var outputWidth = compactFrames[0].image.width
        var outputHeight = compactFrames[0].image.height

        for (index, frame) in compactFrames.enumerated() {
            autoreleasepool {
                let scaled = scaleIfNeeded(frame.image, maxDimension: maxDimension)
                if index == 0 {
                    outputWidth = scaled.width
                    outputHeight = scaled.height
                }

                let frameProperties: [CFString: Any] = [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFDelayTime: frame.delaySeconds,
                        kCGImagePropertyGIFUnclampedDelayTime: frame.delaySeconds,
                    ],
                ]
                CGImageDestinationAddImage(destination, scaled, frameProperties as CFDictionary)
            }
        }

        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.encodingFailed("CGImageDestinationFinalize returned false.")
        }

        return (outputWidth, outputHeight)
    }

    /// Collapses identical consecutive frames by accumulating delay time (Gifox-style).
    public static func deduplicateConsecutiveFrames(
        _ frames: [GIFFrame],
        maxSingleFrameDelay: Double = 2.0
    ) -> [GIFFrame] {
        guard !frames.isEmpty else { return [] }
        var result: [GIFFrame] = []
        result.reserveCapacity(frames.count)

        for frame in frames {
            if let lastIdx = result.indices.last,
               result[lastIdx].fingerprint == frame.fingerprint,
               result[lastIdx].delaySeconds + frame.delaySeconds <= maxSingleFrameDelay {
                result[lastIdx].delaySeconds += frame.delaySeconds
            } else {
                result.append(frame)
            }
        }
        return result
    }

    /// Fast 16x16 grayscale perceptual fingerprint (<0.1ms) used to skip idle duplicate GIF frames.
    public static func frameFingerprint(_ image: CGImage) -> UInt64 {
        let gridSize = 16
        var pixels = [UInt8](repeating: 0, count: gridSize * gridSize)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: gridSize,
            height: gridSize,
            bitsPerComponent: 8,
            bytesPerRow: gridSize,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return UInt64(image.width) &<< 32 | UInt64(image.height)
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: gridSize, height: gridSize))

        // Quantize luma to 6-bit buckets to ignore minor subpixel jitter, then FNV-1a hash.
        var hash: UInt64 = 14695981039346656037
        for px in pixels {
            hash ^= UInt64(px >> 2)
            hash = hash &* 1099511628211
        }
        return hash
    }

    /// Computes hardware capture pixel dimensions capped to maxDimension (even dimensions for video/GPU alignment).
    public static func computeCapturePixelDimensions(
        logicalSize: CGSize,
        backingScale: CGFloat,
        maxDimension: CGFloat,
        isGIF: Bool
    ) -> (width: Int, height: Int) {
        // GIFs are 256-color; 1x logical resolution (capped to maxDimension) saves 4x GPU & RAM vs 2x Retina.
        let effectiveScale: CGFloat = isGIF ? min(backingScale, 1.0) : backingScale
        let rawW = max(2, logicalSize.width * effectiveScale)
        let rawH = max(2, logicalSize.height * effectiveScale)
        let longest = max(rawW, rawH)
        let downscale = longest > maxDimension ? (maxDimension / longest) : 1.0

        let w = max(2, Int(floor(rawW * downscale)) & ~1)
        let h = max(2, Int(floor(rawH * downscale)) & ~1)
        return (w, h)
    }

    /// Decodes a memory-efficient downsampled thumbnail directly via ImageIO without loading full bitmaps into GPU RAM.
    public static func downsampleThumbnail(at url: URL, maxPixelSize: CGFloat) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(32, maxPixelSize)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }

    public static func writePNG(
        _ image: CGImage,
        to destinationURL: URL,
        createdAt: Date = Date(),
        description: String? = nil
    ) throws {
        let dir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw CaptureError.encodingFailed("Could not initialize PNG destination.")
        }

        let exifTimestamp = exifDateString(for: createdAt)
        var pngDict: [CFString: Any] = [
            kCGImagePropertyPNGSoftware: "cl(AI)ppy",
            kCGImagePropertyPNGCreationTime: exifTimestamp,
            kCGImagePropertyPNGAuthor: "cl(AI)ppy",
        ]
        if let description, !description.isEmpty {
            pngDict[kCGImagePropertyPNGDescription] = description
        }
        let imageProperties: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: pngDict,
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFSoftware: "cl(AI)ppy",
                kCGImagePropertyTIFFDateTime: exifTimestamp,
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: exifTimestamp,
                kCGImagePropertyExifDateTimeDigitized: exifTimestamp,
            ],
        ]

        CGImageDestinationAddImage(destination, image, imageProperties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.encodingFailed("Failed to finalize PNG.")
        }
    }

    private static func exifDateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.string(from: date)
    }

    public static func scaleIfNeeded(_ image: CGImage, maxDimension: CGFloat) -> CGImage {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let longest = max(width, height)
        guard longest > maxDimension, longest > 0 else { return image }

        let scale = maxDimension / longest
        let newWidth = max(1, Int(floor(width * scale)))
        let newHeight = max(1, Int(floor(height * scale)))

        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }

        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return ctx.makeImage() ?? image
    }
}
