import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct GIFFrame: @unchecked Sendable {
    public let image: CGImage
    public let delaySeconds: Double

    public init(image: CGImage, delaySeconds: Double) {
        self.image = image
        self.delaySeconds = max(0.02, delaySeconds)
    }
}

/// Pure native macOS ImageIO animated GIF encoder (zero external dependencies).
public enum GIFEncoder {
    public static func encode(
        frames: [GIFFrame],
        to destinationURL: URL,
        maxDimension: CGFloat = 1280,
        loopCount: Int = 0
    ) throws -> (width: Int, height: Int) {
        guard !frames.isEmpty else {
            throw CaptureError.noFramesRecorded
        }

        let dir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw CaptureError.encodingFailed("Could not initialize GIF destination.")
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: loopCount,
            ],
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        var outputWidth = frames[0].image.width
        var outputHeight = frames[0].image.height

        for (index, frame) in frames.enumerated() {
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

        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.encodingFailed("CGImageDestinationFinalize returned false.")
        }

        return (outputWidth, outputHeight)
    }

    public static func writePNG(_ image: CGImage, to destinationURL: URL) throws {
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

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.encodingFailed("Failed to finalize PNG.")
        }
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
