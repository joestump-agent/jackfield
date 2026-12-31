//
//  ImageDecoder.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import CoreGraphics
import Foundation
import ImageIO
#if canImport(AppKit)
import AppKit
#endif

// MARK: - DecodedImage

/// A decoded bitmap, already rotated upright.
nonisolated struct DecodedImage: Sendable {
    let cgImage: CGImage
    /// Pixels per point that give the bitmap the point size its original would have at one pixel per point.
    let scale: CGFloat
    /// Whether the bitmap has every pixel of the original, so that a larger target gains nothing.
    let isFullSize: Bool

    var byteCount: Int { cgImage.bytesPerRow * cgImage.height }
}

// MARK: - ImageDecodeTarget

/// The size, in pixels, that an image is decoded for. Images are never enlarged.
nonisolated enum ImageDecodeTarget: Equatable, Sendable {
    /// Every pixel of the original.
    case full
    /// Covers a square with this side, as `scaledToFill` does.
    case fill(side: Int)
    /// As wide as this.
    case width(Int)

    /// A very long image would need a huge bitmap to cover a small square, so its long side stops at this many sides.
    static let maximumFillAspectRatio = 4
    /// Bounds the bitmap of a very tall image, whatever its width.
    static let maximumLongestSide = 8_192

    /// The longest side to decode for an upright original of `width` by `height`, both greater than zero.
    func longestSide(width: Int, height: Int) -> Int {
        let longest = max(width, height)
        let wanted: Double
        switch self {
        case .full:
            return longest
        case .fill(let side):
            let covering = Double(side) * Double(longest) / Double(min(width, height))
            wanted = min(covering, Double(side * Self.maximumFillAspectRatio))
        case .width(let target):
            wanted = min(Double(target) * Double(longest) / Double(width), Double(Self.maximumLongestSide))
        }
        return max(1, min(longest, Int(wanted.rounded(.up))))
    }
}

// MARK: - ImageDecoder

/// Decodes images with ImageIO, straight to the size they are shown at.
nonisolated enum ImageDecoder {
    static func decode(_ data: Data, target: ImageDecodeTarget) -> DecodedImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let size = uprightSize(of: source) else {
            return decodeWithSystemImage(data, target: target)
        }
        let longestSide = target.longestSide(width: size.width, height: size.height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let originalLongestSide = max(size.width, size.height)
        return DecodedImage(
            cgImage: image,
            scale: CGFloat(max(image.width, image.height)) / CGFloat(originalLongestSide),
            isFullSize: longestSide == originalLongestSide
        )
    }
}

// MARK: - Private

nonisolated private extension ImageDecoder {
    /// EXIF orientations from here on turn the image by a quarter, which swaps its sides.
    static let firstQuarterTurnOrientation = 5

    static func uprightSize(of source: CGImageSource) -> (width: Int, height: Int)? {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= firstQuarterTurnOrientation ? (height, width) : (width, height)
    }

    /// `NSImage` also reads vector formats such as SVG, which ImageIO does not.
    static func decodeWithSystemImage(_ data: Data, target: ImageDecodeTarget) -> DecodedImage? {
        #if os(macOS)
        guard let image = NSImage(data: data), image.size.width >= 1, image.size.height >= 1 else { return nil }
        let size = image.size
        let wanted: Double = switch target {
        case .full: 1
        case .fill(let side): Double(side) / min(size.width, size.height)
        case .width(let width): Double(width) / size.width
        }
        // A vector image has no pixels of its own, so it may be enlarged, but its declared size is not trusted.
        let limit = Double(ImageDecodeTarget.maximumLongestSide) / max(size.width, size.height)
        let scale = min(wanted, limit)
        let rect = CGRect(
            x: 0,
            y: 0,
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )
        // Drawing into a bitmap of our own fixes its size; `NSImage` would multiply it by the screen's scale.
        guard let context = CGContext(
            data: nil,
            width: Int(rect.width),
            height: Int(rect.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: rect)
        return context.makeImage().map { DecodedImage(cgImage: $0, scale: scale, isFullSize: false) }
        #else
        return nil
        #endif
    }
}
