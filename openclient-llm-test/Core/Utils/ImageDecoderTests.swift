//
//  ImageDecoderTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import openclient_llm

@MainActor
final class ImageDecoderTests: XCTestCase {
    func test_decode_full_keepsEveryPixel() throws {
        // Given
        let data = try TestImage.data(width: 400, height: 300)

        // When
        let image = try XCTUnwrap(ImageDecoder.decode(data, target: .full))

        // Then
        XCTAssertEqual(image.cgImage.width, 400)
        XCTAssertEqual(image.cgImage.height, 300)
        XCTAssertEqual(image.scale, 1)
        XCTAssertTrue(image.isFullSize)
    }

    func test_decode_fill_coversTheSquareWithTheShortSide() throws {
        // Given
        let data = try TestImage.data(width: 400, height: 300)

        // When
        let image = try XCTUnwrap(ImageDecoder.decode(data, target: .fill(side: 60)))

        // Then
        XCTAssertEqual(image.cgImage.width, 80)
        XCTAssertEqual(image.cgImage.height, 60)
        XCTAssertEqual(image.scale, 0.2, accuracy: 0.001)
        XCTAssertFalse(image.isFullSize)
    }

    func test_decode_quarterTurnOrientation_isUpright() throws {
        // Given
        let data = try TestImage.data(width: 400, height: 200, orientation: .right)

        // When
        let full = try XCTUnwrap(ImageDecoder.decode(data, target: .full))
        let narrow = try XCTUnwrap(ImageDecoder.decode(data, target: .width(100)))

        // Then
        XCTAssertEqual([full.cgImage.width, full.cgImage.height], [200, 400])
        XCTAssertEqual([narrow.cgImage.width, narrow.cgImage.height], [100, 200])
    }

    func test_decode_smallImage_isNotEnlarged() throws {
        // Given
        let data = try TestImage.data(width: 40, height: 30)

        // When
        let image = try XCTUnwrap(ImageDecoder.decode(data, target: .fill(side: 500)))

        // Then
        XCTAssertEqual(image.cgImage.width, 40)
        XCTAssertTrue(image.isFullSize)
    }

    func test_decode_notAnImage_returnsNil() {
        XCTAssertNil(ImageDecoder.decode(Data(), target: .full))
        XCTAssertNil(ImageDecoder.decode(Data("<html></html>".utf8), target: .width(100)))
    }

    func test_longestSide_extremeAspectRatio_isBounded() {
        XCTAssertEqual(ImageDecodeTarget.fill(side: 100).longestSide(width: 20_000, height: 200), 400)
        XCTAssertEqual(ImageDecodeTarget.width(1_000).longestSide(width: 1_000, height: 90_000), 8_192)
    }
}

// MARK: - TestImage

/// A synthetic JPEG with a solid color.
@MainActor
enum TestImage {
    static func data(
        width: Int,
        height: Int,
        orientation: CGImagePropertyOrientation = .up
    ) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        let properties = [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
