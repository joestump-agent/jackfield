//
//  SkillArchiveFixture.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Compression
import Foundation

/// Builds and reads small `.zip` archives for skill tests.
enum SkillArchiveFixture {
    private static let localHeaderSignature: UInt32 = 0x0403_4B50
    private static let dataDescriptorFlag: UInt16 = 0x0008

    /// With `usesDataDescriptors`, sizes follow each entry instead of sitting in its local header,
    /// as a streamed archive writes them. With `deflates`, entries are compressed as Git hosts serve them.
    static func make(
        _ entries: [(path: String, contents: String)],
        usesDataDescriptors: Bool = false,
        deflates: Bool = false
    ) -> Data {
        var output: [UInt8] = []
        var directory: [UInt8] = []
        let flags: UInt16 = usesDataDescriptors ? 0x0800 | dataDescriptorFlag : 0x0800
        for entry in entries {
            let name = Array(entry.path.utf8)
            let contents = Array(entry.contents.utf8)
            let stored = deflates ? deflate(contents) : contents
            let sizes = Sizes(
                method: deflates ? 8 : 0,
                checksum: crc32(contents),
                compressed: UInt32(stored.count),
                uncompressed: UInt32(contents.count)
            )
            let offset = UInt32(output.count)
            append(localHeaderSignature, to: &output)
            append(UInt16(20), to: &output)
            appendSharedFields(flags: flags, sizes: usesDataDescriptors ? sizes.withoutValues : sizes, to: &output)
            append(UInt16(name.count), to: &output)
            append(UInt16(0), to: &output)
            output += name
            output += stored
            if usesDataDescriptors {
                append(UInt32(0x0807_4B50), to: &output)
                append(sizes.checksum, to: &output)
                append(sizes.compressed, to: &output)
                append(sizes.uncompressed, to: &output)
            }

            append(UInt32(0x0201_4B50), to: &directory)
            append(UInt16(20), to: &directory)
            append(UInt16(20), to: &directory)
            appendSharedFields(flags: flags, sizes: sizes, to: &directory)
            appendDirectoryTail(name: name, offset: offset, to: &directory)
        }
        let directoryOffset = UInt32(output.count)
        output += directory
        append(UInt32(0x0605_4B50), to: &output)
        append(UInt16(0), to: &output)
        append(UInt16(0), to: &output)
        append(UInt16(entries.count), to: &output)
        append(UInt16(entries.count), to: &output)
        append(UInt32(directory.count), to: &output)
        append(directoryOffset, to: &output)
        append(UInt16(0), to: &output)
        return Data(output)
    }

    /// Reads every entry through its local header alone, as a streaming reader would.
    static func contentsByPath(in archive: Data) -> [String: String] {
        let bytes = [UInt8](archive)
        var contentsByPath: [String: String] = [:]
        var cursor = 0
        while cursor + 30 <= bytes.count, readUInt32(bytes, at: cursor) == localHeaderSignature {
            guard readUInt16(bytes, at: cursor + 6) & dataDescriptorFlag == 0 else { break }
            let size = Int(readUInt32(bytes, at: cursor + 18))
            let nameStart = cursor + 30
            let nameEnd = nameStart + Int(readUInt16(bytes, at: cursor + 26))
            let contentsStart = nameEnd + Int(readUInt16(bytes, at: cursor + 28))
            guard contentsStart + size <= bytes.count else { break }
            if let path = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) {
                contentsByPath[path] = String(bytes: bytes[contentsStart..<contentsStart + size], encoding: .utf8)
            }
            cursor = contentsStart + size
        }
        return contentsByPath
    }

    /// The name length, four empty fields, the attributes, and where the entry starts.
    private static func appendDirectoryTail(name: [UInt8], offset: UInt32, to directory: inout [UInt8]) {
        append(UInt16(name.count), to: &directory)
        for _ in 0..<4 {
            append(UInt16(0), to: &directory)
        }
        append(UInt32(0), to: &directory)
        append(offset, to: &directory)
        directory += name
    }

    private struct Sizes {
        let method: UInt16
        let checksum: UInt32
        let compressed: UInt32
        let uncompressed: UInt32

        /// A streamed local header leaves the checksum and sizes at zero.
        var withoutValues: Sizes {
            Sizes(method: method, checksum: 0, compressed: 0, uncompressed: 0)
        }
    }

    private static func appendSharedFields(flags: UInt16, sizes: Sizes, to output: inout [UInt8]) {
        append(flags, to: &output)
        append(sizes.method, to: &output)
        // A modification date of 1 January 1980.
        append(UInt16(0), to: &output)
        append(UInt16(33), to: &output)
        append(sizes.checksum, to: &output)
        append(sizes.compressed, to: &output)
        append(sizes.uncompressed, to: &output)
    }

    /// Raw DEFLATE, the format of a compressed ZIP entry.
    private static func deflate(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        guard let filter = try? OutputFilter(.compress, using: .zlib, writingTo: { chunk in
            if let chunk { output += chunk }
        }) else { return bytes }
        try? filter.write(Data(bytes))
        try? filter.finalize()
        return output
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var checksum: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            checksum ^= UInt32(byte)
            for _ in 0..<8 {
                checksum = checksum & 1 == 1 ? (checksum >> 1) ^ 0xEDB8_8320 : checksum >> 1
            }
        }
        return ~checksum
    }

    private static func append(_ value: UInt16, to output: inout [UInt8]) {
        output.append(UInt8(truncatingIfNeeded: value))
        output.append(UInt8(truncatingIfNeeded: value >> 8))
    }

    private static func append(_ value: UInt32, to output: inout [UInt8]) {
        append(UInt16(truncatingIfNeeded: value), to: &output)
        append(UInt16(truncatingIfNeeded: value >> 16), to: &output)
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(readUInt16(bytes, at: offset)) | UInt32(readUInt16(bytes, at: offset + 2)) << 16
    }
}
