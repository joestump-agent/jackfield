//
//  GeneratedImageDecoder.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 10/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum GeneratedImageDecoder {
    static let maximumBytes = 25 * 1_024 * 1_024

    /// `decode(dataURL:)` for callers on the main actor: an image can be 25 MiB of base64 text.
    @concurrent
    static func decodeInBackground(dataURL: String) async throws -> GeneratedImage {
        try decode(dataURL: dataURL)
    }

    /// The bytes of a dedicated image reply, away from the caller's actor. Nil when the text is not base64.
    @concurrent
    static func dataInBackground(base64: String) async -> Data? {
        WorkCounter.record(.generatedImageDecode)
        return Data(base64Encoded: base64)
    }

    static func decode(dataURL: String) throws -> GeneratedImage {
        let maximumEncodedBytes = ((maximumBytes + 2) / 3) * 4
        guard dataURL.utf8.count <= maximumEncodedBytes + 128,
              let comma = dataURL.firstIndex(of: ",") else { throw APIError.invalidResponse }
        let header = dataURL[..<comma]
        guard header.hasPrefix("data:image/"), header.hasSuffix(";base64") else {
            throw APIError.invalidResponse
        }
        let encoded = dataURL[dataURL.index(after: comma)...]
        let count = encoded.utf8.count
        let padding = encoded.hasSuffix("==") ? 2 : (encoded.hasSuffix("=") ? 1 : 0)
        // Bound decoded allocation before constructing Data, including the final padded quartet.
        guard count > 0, count <= maximumEncodedBytes, count.isMultiple(of: 4),
              count / 4 * 3 - padding <= maximumBytes,
              let data = Data(base64Encoded: String(encoded)) else { throw APIError.invalidResponse }
        return try decode(data: data)
    }

    /// `decode(data:)` for callers on the main actor.
    @concurrent
    static func decodeInBackground(data: Data) async throws -> GeneratedImage {
        try decode(data: data)
    }

    static func decode(data: Data) throws -> GeneratedImage {
        WorkCounter.record(.generatedImageDecode)
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image),
              let mimeType = type.preferredMIMEType else { throw APIError.invalidResponse }
        return GeneratedImage(data: data, mimeType: mimeType, revisedPrompt: nil)
    }
}
