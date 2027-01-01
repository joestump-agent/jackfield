//
//  SkillFileReader.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Reads files from a skill directory with path confinement and typed failures.
nonisolated enum SkillFileReader {
    /// Cap on the UTF-8 text of one skill file.
    nonisolated static let maximumTextByteCount = 256 * 1_024
    nonisolated static let maximumPathLength = 4_096

    /// Resolves `path` inside the skill directory. Relative paths stay inside the folder even
    /// through symlinks; `..`, absolute paths, and backslashes are rejected.
    static func resolve(path: String, in skillDirectory: URL) throws -> URL {
        guard path.utf8.count <= maximumPathLength, !path.contains("\0"), !path.contains("\\") else {
            throw SkillReadError.invalidPath(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !components.isEmpty, !components.contains(".."), !path.hasPrefix("/") else {
            throw SkillReadError.invalidPath(path)
        }
        let workspace = DesktopWorkspace(root: skillDirectory)
        do {
            return try workspace.resolve(components.joined(separator: "/"))
        } catch {
            throw SkillReadError.invalidPath(path)
        }
    }

    /// `readText(from:)` off the caller's actor.
    @concurrent
    nonisolated static func loadText(from url: URL) async throws -> String {
        try readText(from: url)
    }

    /// Reads one regular file as UTF-8 text, bounded by `maximumTextByteCount`.
    static func readText(from url: URL) throws -> String {
        let fileManager = FileManager.default
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try fileManager.attributesOfItem(atPath: url.path)
        } catch {
            throw SkillReadError.fileNotFound(url.lastPathComponent)
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw SkillReadError.notReadable(url.lastPathComponent)
        }
        guard let size = attributes[.size] as? NSNumber, size.intValue <= maximumTextByteCount else {
            throw SkillReadError.tooLarge(url.lastPathComponent)
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw SkillReadError.notReadable(url.lastPathComponent)
        }
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumTextByteCount + 1) ?? Data()
        guard data.count <= maximumTextByteCount else { throw SkillReadError.tooLarge(url.lastPathComponent) }
        return Self.decodeText(data)
    }

    /// Decodes UTF-8 and replaces each invalid sequence with U+FFFD, as `String(decoding:as:)` would.
    private nonisolated static func decodeText(_ data: Data) -> String {
        var decoder = Unicode.UTF8()
        var iterator = data.makeIterator()
        var scalars: [Unicode.Scalar] = []
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar): scalars.append(scalar)
            case .emptyInput: return String(String.UnicodeScalarView(scalars))
            case .error: scalars.append("\u{FFFD}")
            }
        }
    }
}

// MARK: - Errors

nonisolated enum SkillReadError: LocalizedError, Equatable, Sendable {
    case skillNotFound(String)
    case invalidPath(String)
    case fileNotFound(String)
    case notReadable(String)
    case tooLarge(String)
    case onlyMainFileAvailable(String)
    case offsetPastEnd(lineCount: Int)

    var errorDescription: String? {
        switch self {
        case let .skillNotFound(name):
            "No skill named \"\(name)\" is installed. Use a skill name from the supplied skills."
        case let .invalidPath(path):
            "\"\(path)\" is not a valid path inside the skill folder. Use a relative path such as SKILL.md."
        case let .fileNotFound(name):
            "File \"\(name)\" was not found in the skill folder."
        case let .notReadable(name):
            "\"\(name)\" is not a readable file in the skill folder."
        case let .tooLarge(name):
            "\"\(name)\" is larger than 256 KB and cannot be read."
        case let .onlyMainFileAvailable(name):
            "\"\(name)\" is a server skill, and only its SKILL.md can be read. Leave out `path`."
        case let .offsetPastEnd(lineCount):
            "The file has only \(lineCount) \(lineCount == 1 ? "line" : "lines")."
        }
    }
}
