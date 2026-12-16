//
//  SkillArchive.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Rewrites a skill `.zip` into the layout `POST /v1/skills` stores: one top-level folder holding SKILL.md.
///
/// LiteLLM's Skill Hub serves archives with SKILL.md at the root. Its skills store drops the first path
/// component of every nested file, so an unwrapped archive would lose its `scripts/` and `references/` folders.
/// Entries are copied as stored, without inflating them.
nonisolated enum SkillArchive {
    nonisolated enum ArchiveError: Error, Equatable {
        case unreadable
        case unsupported
        case missingManifest
        case tooLarge
    }

    static let manifestFileName = "SKILL.md"
    /// LiteLLM's own limits for a stored skill archive.
    static let maximumBytes = 50 * 1_024 * 1_024
    static let maximumEntries = 1_000

    // MARK: - Public

    /// Returns the archive with every entry inside `folderName`, or unchanged when it already has that layout.
    static func wrappedInFolder(_ archive: Data, named folderName: String) throws -> Data {
        guard archive.count <= maximumBytes else { throw ArchiveError.tooLarge }
        let bytes = [UInt8](archive)
        let entries = try readEntries(bytes)
        switch layout(of: entries.map(\.path)) {
        case .rootManifest:
            let prefix = Array("\(safeFolderName(folderName))/".utf8)
            return try write(entries, from: bytes, prefix: prefix)
        case .singleFolder:
            return archive
        case .unknown:
            throw ArchiveError.missingManifest
        }
    }

    /// The paths of every entry, as the central directory lists them.
    static func entryPaths(in archive: Data) throws -> [String] {
        guard archive.count <= maximumBytes else { throw ArchiveError.tooLarge }
        return try readEntries([UInt8](archive)).map(\.path)
    }

    /// A folder name made only of letters, digits, hyphens and underscores.
    static func safeFolderName(_ name: String) -> String {
        let mapped = name.unicodeScalars.map { scalar -> Character in
            let isAllowed = scalar.isASCII
                && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
            return isAllowed ? Character(scalar) : "-"
        }
        let trimmed = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "skill" : String(trimmed.prefix(64))
    }
}

// MARK: - Layout

private nonisolated extension SkillArchive {
    nonisolated enum Layout {
        case rootManifest
        case singleFolder
        case unknown
    }

    static func layout(of paths: [String]) -> Layout {
        let files = paths.filter { !$0.hasSuffix("/") && !isMacOSMetadata($0) }
        if files.contains(manifestFileName) { return .rootManifest }
        let roots = Set(files.compactMap { $0.split(separator: "/").first.map(String.init) })
        guard let root = roots.first, roots.count == 1,
              files.allSatisfy({ $0.contains("/") }),
              files.contains("\(root)/\(manifestFileName)") else { return .unknown }
        return .singleFolder
    }

    static func isMacOSMetadata(_ path: String) -> Bool {
        path.hasPrefix("__MACOSX/") || path.split(separator: "/").last == ".DS_Store"
    }
}

// MARK: - Reading

private nonisolated extension SkillArchive {
    nonisolated struct Entry {
        let versionMadeBy: UInt16
        let versionNeeded: UInt16
        let flags: UInt16
        let method: UInt16
        let modificationTime: UInt16
        let modificationDate: UInt16
        let checksum: UInt32
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let internalAttributes: UInt16
        let externalAttributes: UInt32
        let localHeaderOffset: UInt32
        let name: [UInt8]

        var path: String { String(bytes: name, encoding: .utf8) ?? "" }
    }

    nonisolated enum Signature {
        static let localHeader: UInt32 = 0x0403_4B50
        static let centralDirectory: UInt32 = 0x0201_4B50
        static let endOfCentralDirectory: UInt32 = 0x0605_4B50
    }

    nonisolated enum Size {
        static let localHeader = 30
        static let centralDirectory = 46
        static let endOfCentralDirectory = 22
    }

    nonisolated enum Flag {
        static let encrypted: UInt16 = 0x0001
        static let dataDescriptor: UInt16 = 0x0008
    }

    static func readEntries(_ bytes: [UInt8]) throws -> [Entry] {
        guard let end = endOfCentralDirectoryOffset(in: bytes) else { throw ArchiveError.unreadable }
        let count = readUInt16(bytes, at: end + 10)
        let directorySize = readUInt32(bytes, at: end + 12)
        let directoryOffset = readUInt32(bytes, at: end + 16)
        // Split archives and ZIP64 are out of scope for a skill, which LiteLLM caps well below 4 GiB.
        guard readUInt16(bytes, at: end + 4) == 0, readUInt16(bytes, at: end + 6) == 0,
              readUInt16(bytes, at: end + 8) == count,
              count != UInt16.max, directorySize != UInt32.max, directoryOffset != UInt32.max else {
            throw ArchiveError.unsupported
        }
        guard count <= maximumEntries else { throw ArchiveError.tooLarge }
        guard count > 0, Int(directoryOffset) + Int(directorySize) <= end else { throw ArchiveError.unreadable }
        var entries: [Entry] = []
        var cursor = Int(directoryOffset)
        for _ in 0..<count {
            let entry = try readEntry(bytes, at: cursor, limit: end)
            cursor += Size.centralDirectory + entry.length
            entries.append(entry.value)
        }
        return entries
    }

    static func readEntry(_ bytes: [UInt8], at cursor: Int, limit: Int) throws -> (value: Entry, length: Int) {
        guard cursor + Size.centralDirectory <= limit,
              readUInt32(bytes, at: cursor) == Signature.centralDirectory else { throw ArchiveError.unreadable }
        let nameLength = Int(readUInt16(bytes, at: cursor + 28))
        let trailingLength = Int(readUInt16(bytes, at: cursor + 30)) + Int(readUInt16(bytes, at: cursor + 32))
        let nameStart = cursor + Size.centralDirectory
        guard nameStart + nameLength + trailingLength <= limit else { throw ArchiveError.unreadable }
        let entry = Entry(
            versionMadeBy: readUInt16(bytes, at: cursor + 4),
            versionNeeded: readUInt16(bytes, at: cursor + 6),
            flags: readUInt16(bytes, at: cursor + 8),
            method: readUInt16(bytes, at: cursor + 10),
            modificationTime: readUInt16(bytes, at: cursor + 12),
            modificationDate: readUInt16(bytes, at: cursor + 14),
            checksum: readUInt32(bytes, at: cursor + 16),
            compressedSize: readUInt32(bytes, at: cursor + 20),
            uncompressedSize: readUInt32(bytes, at: cursor + 24),
            internalAttributes: readUInt16(bytes, at: cursor + 36),
            externalAttributes: readUInt32(bytes, at: cursor + 38),
            localHeaderOffset: readUInt32(bytes, at: cursor + 42),
            name: Array(bytes[nameStart..<nameStart + nameLength])
        )
        guard entry.flags & Flag.encrypted == 0, entry.compressedSize != UInt32.max,
              entry.uncompressedSize != UInt32.max, entry.localHeaderOffset != UInt32.max else {
            throw ArchiveError.unsupported
        }
        guard isSafe(entry.path) else { throw ArchiveError.unreadable }
        return (entry, nameLength + trailingLength)
    }

    /// The record sits at the end, before an optional comment of up to 65,535 bytes.
    static func endOfCentralDirectoryOffset(in bytes: [UInt8]) -> Int? {
        let last = bytes.count - Size.endOfCentralDirectory
        guard last >= 0 else { return nil }
        let first = max(0, last - Int(UInt16.max))
        return stride(from: last, through: first, by: -1).first { offset in
            readUInt32(bytes, at: offset) == Signature.endOfCentralDirectory
                && offset + Size.endOfCentralDirectory + Int(readUInt16(bytes, at: offset + 20)) <= bytes.count
        }
    }

    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return false }
        return !path.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(readUInt16(bytes, at: offset)) | UInt32(readUInt16(bytes, at: offset + 2)) << 16
    }
}

// MARK: - Writing

private nonisolated extension SkillArchive {
    static func write(_ entries: [Entry], from bytes: [UInt8], prefix: [UInt8]) throws -> Data {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count + entries.count * prefix.count * 2)
        var directory: [UInt8] = []
        for entry in entries {
            let name = prefix + entry.name
            let contents = try contentsRange(of: entry, in: bytes)
            guard let nameLength = UInt16(exactly: name.count),
                  let offset = UInt32(exactly: output.count) else { throw ArchiveError.unsupported }
            // Sizes come from the central directory, so a trailing data descriptor is no longer needed.
            let flags = entry.flags & ~Flag.dataDescriptor
            append(Signature.localHeader, to: &output)
            append(entry.versionNeeded, to: &output)
            appendSharedFields(of: entry, flags: flags, to: &output)
            append(nameLength, to: &output)
            append(UInt16(0), to: &output)
            output += name
            output += bytes[contents]

            append(Signature.centralDirectory, to: &directory)
            append(entry.versionMadeBy, to: &directory)
            append(entry.versionNeeded, to: &directory)
            appendSharedFields(of: entry, flags: flags, to: &directory)
            append(nameLength, to: &directory)
            // No extra field, comment or disk number.
            append(UInt16(0), to: &directory)
            append(UInt16(0), to: &directory)
            append(UInt16(0), to: &directory)
            append(entry.internalAttributes, to: &directory)
            append(entry.externalAttributes, to: &directory)
            append(offset, to: &directory)
            directory += name
        }
        guard let count = UInt16(exactly: entries.count),
              let directorySize = UInt32(exactly: directory.count),
              let directoryOffset = UInt32(exactly: output.count) else { throw ArchiveError.unsupported }
        output += directory
        append(Signature.endOfCentralDirectory, to: &output)
        append(UInt16(0), to: &output)
        append(UInt16(0), to: &output)
        append(count, to: &output)
        append(count, to: &output)
        append(directorySize, to: &output)
        append(directoryOffset, to: &output)
        append(UInt16(0), to: &output)
        return Data(output)
    }

    static func contentsRange(of entry: Entry, in bytes: [UInt8]) throws -> Range<Int> {
        let header = Int(entry.localHeaderOffset)
        guard header + Size.localHeader <= bytes.count,
              readUInt32(bytes, at: header) == Signature.localHeader else { throw ArchiveError.unreadable }
        let start = header + Size.localHeader
            + Int(readUInt16(bytes, at: header + 26)) + Int(readUInt16(bytes, at: header + 28))
        let end = start + Int(entry.compressedSize)
        guard end <= bytes.count else { throw ArchiveError.unreadable }
        return start..<end
    }

    /// The fields a local header and a central directory record hold in the same order.
    static func appendSharedFields(of entry: Entry, flags: UInt16, to output: inout [UInt8]) {
        append(flags, to: &output)
        append(entry.method, to: &output)
        append(entry.modificationTime, to: &output)
        append(entry.modificationDate, to: &output)
        append(entry.checksum, to: &output)
        append(entry.compressedSize, to: &output)
        append(entry.uncompressedSize, to: &output)
    }

    static func append(_ value: UInt16, to output: inout [UInt8]) {
        output.append(UInt8(truncatingIfNeeded: value))
        output.append(UInt8(truncatingIfNeeded: value >> 8))
    }

    static func append(_ value: UInt32, to output: inout [UInt8]) {
        append(UInt16(truncatingIfNeeded: value), to: &output)
        append(UInt16(truncatingIfNeeded: value >> 16), to: &output)
    }
}
