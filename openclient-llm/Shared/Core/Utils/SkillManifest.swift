//
//  SkillManifest.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The `name` and `description` a SKILL.md declares in its YAML front matter.
///
/// This reads the common YAML forms (plain, quoted and block scalars) the way LiteLLM's YAML loader does, trimmed
/// as LiteLLM trims them, to describe a skill before it is uploaded. LiteLLM parses the file again and has the final
/// word.
nonisolated struct SkillManifest: Equatable, Sendable {
    let name: String?
    let description: String?

    init(name: String? = nil, description: String? = nil) {
        self.name = name
        self.description = description
    }

    init(markdown: String) {
        let fields = Self.frontMatterFields(in: markdown)
        self.init(name: fields["name"], description: fields["description"])
    }

    /// LiteLLM's rule for a Skill Hub name: lowercase letters and digits in words joined by single hyphens,
    /// up to 64 characters.
    var hasValidName: Bool {
        guard let name, (1...64).contains(name.unicodeScalars.count) else { return false }
        return name.split(separator: "-", omittingEmptySubsequences: false).allSatisfy { word in
            !word.isEmpty && word.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        }
    }

    /// LiteLLM requires a description of up to 1,024 characters, counted as Python counts them: one per Unicode
    /// scalar, so an emoji with a skin tone counts as two.
    var hasValidDescription: Bool {
        guard let description else { return false }
        return (1...1_024).contains(description.unicodeScalars.count)
    }

    var isPublishable: Bool { hasValidName && hasValidDescription }
}

// MARK: - Front Matter

private nonisolated extension SkillManifest {
    static func frontMatterFields(in markdown: String) -> [String: String] {
        // LiteLLM decodes SKILL.md as `utf-8-sig`, which drops a leading byte order mark.
        let text = markdown.first == "\u{FEFF}" ? markdown.dropFirst() : Substring(markdown)
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let isDelimiter = { (line: String) in line.trimmingCharacters(in: .whitespaces) == "---" }
        guard let first = lines.first, isDelimiter(first),
              let end = lines.dropFirst().firstIndex(where: isDelimiter) else { return [:] }
        let block = lines[1..<end]
        var fields: [String: String] = [:]
        var index = block.startIndex
        while index < block.endIndex {
            let line = block[index]
            index += 1
            guard let firstCharacter = line.first, !firstCharacter.isWhitespace, firstCharacter != "#",
                  let colon = line.firstIndex(of: ":") else { continue }
            // Indented and blank lines after a key continue its value.
            var continuation: [String] = []
            while index < block.endIndex, block[index].first?.isWhitespace ?? true {
                continuation.append(block[index])
                index += 1
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if fields[key] == nil, let parsed = scalar(value, continuation: continuation) {
                fields[key] = parsed
            }
        }
        return fields
    }

    /// A value as YAML reads it, trimmed as LiteLLM trims it. A `|` block keeps its line breaks; a `>` block and
    /// a value over several lines fold them into spaces, keeping a line break for each blank line.
    static func scalar(_ value: String, continuation: [String]) -> String? {
        let text: String
        if let indicator = value.first, indicator == "|" || indicator == ">" {
            text = blockScalar(continuation, keepsLineBreaks: indicator == "|")
        } else {
            text = flowScalar(folded([value] + continuation.map { $0.trimmingCharacters(in: .whitespaces) }))
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The lines of a block scalar without the indentation of its first line.
    static func blockScalar(_ lines: [String], keepsLineBreaks: Bool) -> String {
        let indentation = lines.first { !isBlank($0) }.map { $0.prefix { $0 == " " }.count } ?? 0
        let content = lines.map { line in
            isBlank(line) ? "" : String(line.dropFirst(min(indentation, line.prefix { $0 == " " }.count)))
        }
        return keepsLineBreaks ? content.joined(separator: "\n") : folded(content)
    }

    /// Joins lines with spaces, and turns each blank line between them into a line break.
    static func folded(_ lines: [String]) -> String {
        var result = ""
        var blankLines = 0
        for line in lines {
            guard !line.isEmpty else {
                blankLines += 1
                continue
            }
            if !result.isEmpty {
                result += blankLines > 0 ? String(repeating: "\n", count: blankLines) : " "
            }
            result += line
            blankLines = 0
        }
        return result
    }

    static func flowScalar(_ text: String) -> String {
        if let quote = text.first, quote == "\"" || quote == "'" {
            return quotedValue(Array(text.dropFirst()), quote: quote)
        }
        // A plain scalar ends where a comment starts.
        guard !text.hasPrefix("#") else { return "" }
        guard let comment = text.range(of: " #") else { return text }
        return String(text[..<comment.lowerBound])
    }

    static func isBlank(_ line: String) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }

    /// The characters YAML's double-quoted escapes stand for; any other escaped character stands for itself.
    static let escapedCharacters: [Character: Character] = ["n": "\n", "t": "\t", "r": "\r", "0": "\0"]

    /// The text up to the closing quote. Double quotes take backslash escapes; single quotes double themselves.
    static func quotedValue(_ characters: [Character], quote: Character) -> String {
        var result = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if quote == "\"", character == "\\", let next {
                result.append(escapedCharacters[next] ?? next)
                index += 2
            } else if character == quote, quote == "'", next == "'" {
                result.append("'")
                index += 2
            } else if character == quote {
                break
            } else {
                result.append(character)
                index += 1
            }
        }
        return result
    }
}

// MARK: - Repository Skill

/// A folder of a repository archive that holds a SKILL.md.
nonisolated struct RepositorySkill: Equatable, Identifiable, Sendable {
    /// The folder holding SKILL.md, relative to the repository root. Empty for a skill at the root.
    let path: String
    let manifest: SkillManifest
    let fileCount: Int
    let unpackedBytes: Int
    let largestFileBytes: Int
    /// An upper bound for the size of this folder as its own archive.
    let packedBytes: Int

    var id: String { path }

    /// The skill's declared name, or its folder name when SKILL.md has none.
    var displayName: String {
        if let name = manifest.name { return name }
        return path.split(separator: "/").last.map(String.init) ?? String(localized: "Repository root")
    }

    /// Whether the folder fits LiteLLM's limits for one Skill Hub upload.
    var fitsSkillHub: Bool {
        fileCount <= SkillArchive.maximumEntries
            && unpackedBytes <= SkillArchive.maximumBytes
            && largestFileBytes <= SkillArchive.maximumFileBytes
            && packedBytes <= SkillArchive.maximumUploadBytes
    }
}
