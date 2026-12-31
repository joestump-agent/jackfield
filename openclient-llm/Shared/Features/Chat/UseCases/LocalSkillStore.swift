//
//  LocalSkillStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// One skill discovered on disk: its mapped `SkillInfo` and the folder that holds it.
nonisolated struct LocalSkill: Sendable, Equatable {
    let info: SkillInfo
    let directory: URL
}

/// Discovers skills in the local skill folders and maps them into `SkillInfo`.
///
/// Each root is scanned for direct subfolders holding a `SKILL.md`; earlier roots win when the same
/// folder name appears more than once. Without an attached folder there are no roots: the user's own
/// skill folders are read only in a chat the user attached a folder to. The home directory is
/// injectable so tests run against a temporary directory.
nonisolated struct LocalSkillStore: Sendable {
    let homeDirectory: URL
    let workspaceDirectory: URL?

    init(
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
        workspaceDirectory: URL? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.workspaceDirectory = workspaceDirectory
    }

    /// Skill folders to scan, in precedence order: the shared agent folder, the Claude folder, and
    /// the workspace's agent folder. Empty when the chat has no folder attached.
    var roots: [URL] {
        guard let workspaceDirectory else { return [] }
        return [
            homeDirectory.appending(path: ".agents/skills", directoryHint: .isDirectory),
            homeDirectory.appending(path: ".claude/skills", directoryHint: .isDirectory),
            workspaceDirectory.appending(path: ".agents/skills", directoryHint: .isDirectory)
        ]
    }

    /// Scans every root for direct subfolders with a `SKILL.md` and maps each into a `LocalSkill`.
    /// Missing roots yield nothing, and neither does a chat without an attached folder.
    /// A folder in the workspace has to stay inside the workspace once its symlinks are resolved: a
    /// checked-out repository does not get to point a skill at the rest of the disk.
    func discover(fileManager: FileManager = .default) -> [LocalSkill] {
        var skillsByID: [String: LocalSkill] = [:]
        var orderedIDs: [String] = []
        for root in roots {
            guard let folders = try? fileManager.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
                      isAllowed(folder, in: root),
                      let skill = Self.skill(in: folder),
                      skillsByID[skill.info.id] == nil else { continue }
                skillsByID[skill.info.id] = skill
                orderedIDs.append(skill.info.id)
            }
        }
        return orderedIDs.compactMap { skillsByID[$0] }
    }

    /// `discover()` off the caller's actor, because it reads every skill's `SKILL.md`.
    @concurrent
    func loadSkills() async -> [LocalSkill] {
        discover()
    }

    private func isAllowed(_ folder: URL, in root: URL) -> Bool {
        guard let workspaceDirectory, root == roots.last else { return true }
        return (try? DesktopWorkspace(root: workspaceDirectory).resolve(folder.path)) != nil
    }

    /// Maps one skill folder into a `LocalSkill`, or nil when it has no readable `SKILL.md`.
    /// The file goes through the same confinement and size limit as a model's read.
    private static func skill(in folder: URL) -> LocalSkill? {
        guard let skillFile = try? SkillFileReader.resolve(path: "SKILL.md", in: folder),
              let text = try? SkillFileReader.readText(from: skillFile) else { return nil }
        let frontMatter = SkillFrontMatter.parse(text)
        let folderName = folder.lastPathComponent
        let name = frontMatter.name ?? folderName
        let info = SkillInfo(
            id: folderName,
            displayTitle: name == folderName ? nil : name,
            description: frontMatter.description ?? Self.fallbackDescription(in: text),
            latestVersion: nil,
            source: "local",
            type: nil,
            createdAt: nil,
            updatedAt: nil,
            searchScore: nil
        )
        return LocalSkill(
            info: info, directory: folder.resolvingSymlinksInPath().standardizedFileURL
        )
    }

    /// The first non-heading, non-empty body line doubles as the description when the front matter
    /// has none.
    private static func fallbackDescription(in text: String) -> String? {
        var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard !lines.isEmpty else { return nil }
        lines[0] = lines[0].hasPrefix("\u{FEFF}") ? String(lines[0].dropFirst()) : lines[0]
        var index = 0
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty { index += 1 }
        if index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) == "---" {
            index += 1
            while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) != "---" { index += 1 }
            index += 1
        }
        for line in lines.dropFirst(index) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            return trimmed
        }
        return nil
    }
}

// MARK: - Front matter

/// A tolerant reader of the YAML front matter block at the top of a `SKILL.md`: a `---`-delimited
/// block of `key: value` lines with quoted, folded (`>`), and literal (`|`) values.
nonisolated enum SkillFrontMatter {
    nonisolated struct Values: Sendable, Equatable {
        let name: String?
        let description: String?
    }

    static func parse(_ text: String) -> Values {
        var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard !lines.isEmpty else { return Values(name: nil, description: nil) }
        lines[0] = lines[0].hasPrefix("\u{FEFF}") ? String(lines[0].dropFirst()) : lines[0]
        var index = 0
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty { index += 1 }
        guard index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) == "---" else {
            return Values(name: nil, description: nil)
        }
        index += 1

        var name: String?
        var description: String?
        var blockKey: String?
        var blockLines: [String] = []
        var blockIsFolded = true
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { break }
            if let (key, value) = Self.entry(in: line) {
                if let activeKey = blockKey {
                    let blockValue = Self.joined(blockLines, folded: blockIsFolded)
                    store(&name, description: &description, key: activeKey, value: blockValue)
                }
                if value.first == ">" || value.first == "|" {
                    // A block scalar header: collect the lines below it.
                    blockKey = key
                    blockLines = []
                    blockIsFolded = value.first == ">"
                } else {
                    blockKey = nil
                    store(&name, description: &description, key: key, value: Self.unquote(value))
                }
            } else if blockKey != nil {
                blockLines.append(trimmed)
            }
            index += 1
        }
        if let blockKey {
            let blockValue = Self.joined(blockLines, folded: blockIsFolded)
            store(&name, description: &description, key: blockKey, value: blockValue)
        }
        return Values(name: name, description: description)
    }

    // MARK: - Private

    /// Matches a top-level `key: value` line. The key holds letters, digits, `_`, and `-`.
    private static func entry(in line: String) -> (key: String, value: String)? {
        guard !line.isEmpty, !line.hasPrefix(" "), !line.hasPrefix("\t"),
              let colon = line.firstIndex(of: ":") else { return nil }
        let key = String(line[line.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else {
            return nil
        }
        let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        return (key.lowercased(), value)
    }

    private static func store(_ name: inout String?, description: inout String?, key: String, value: String) {
        let cleaned = value.trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return }
        switch key {
        case "name" where name == nil: name = cleaned
        case "description" where description == nil: description = cleaned
        default: break
        }
    }

    /// Joins block scalar lines: folded blocks join with spaces, literal blocks keep newlines.
    private static func joined(_ lines: [String], folded: Bool) -> String {
        var trimmed = lines
        while let last = trimmed.last, last.isEmpty { trimmed.removeLast() }
        if folded {
            return trimmed.filter { !$0.isEmpty }.joined(separator: " ")
        }
        return trimmed.joined(separator: "\n")
    }

    /// Strips one layer of matching quotes from a scalar value.
    private static func unquote(_ value: String) -> String {
        guard value.count >= 2, let first = value.first, first == "\"" || first == "'" else { return value }
        guard value.last == first else { return value }
        return String(value.dropFirst().dropLast())
    }
}
