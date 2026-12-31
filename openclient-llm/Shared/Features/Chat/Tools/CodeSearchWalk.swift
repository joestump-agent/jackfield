//
//  CodeSearchWalk.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Walk rules shared by the `glob` and `grep` coding tools: the generated trees skipped by
/// default, `.gitignore` files honored while walking, and the opt-in `include_ignored` switch
/// that brings every skipped entry back.
nonisolated struct CodeSearchWalk: Sendable {
    /// Folders skipped unless `include_ignored` is set. `.claude/worktrees` is matched by path,
    /// because only the folder directly inside `.claude` counts.
    static let skippedDirectoryNames: [String] = [
        ".git", ".build", "DerivedData", "node_modules", ".venv", "__pycache__", "target",
        ".worktrees", ".swiftpm",
    ]

    let includeIgnored: Bool
    /// The coding folder the walk stays inside: the `.gitignore` files between an entry and this
    /// folder apply, so rules at the top of the folder also govern subfolder searches.
    let root: URL

    /// True when the walk skips this folder without descending into it.
    func skips(_ url: URL, isDirectory: Bool) -> Bool {
        guard isDirectory, !includeIgnored else { return false }
        let name = url.lastPathComponent
        if Self.skippedDirectoryNames.contains(name) { return true }
        return name == "worktrees" && url.deletingLastPathComponent().lastPathComponent == ".claude"
    }

    /// True when the walk skips this entry as a generated tree or a `.gitignore`-ignored one,
    /// telling the enumerator not to descend into a skipped folder.
    func skipsEntry(
        _ url: URL,
        isDirectory: Bool,
        enumerator: FileManager.DirectoryEnumerator,
        gitIgnoreCache: inout [String: GitIgnoreFile?]
    ) -> Bool {
        if skips(url, isDirectory: isDirectory) {
            enumerator.skipDescendants()
            return true
        }
        if isIgnored(url, isDirectory: isDirectory, cache: &gitIgnoreCache) {
            if isDirectory { enumerator.skipDescendants() }
            return true
        }
        return false
    }

    /// True when `.gitignore` rules hide this entry. The rules of every `.gitignore` between the
    /// coding folder and the entry apply, shallowest first, and the last matching rule wins, so a
    /// negated rule re-includes what an earlier rule ignored. `cache` keeps one parsed file per
    /// folder for the duration of the walk.
    private func isIgnored(
        _ url: URL,
        isDirectory: Bool,
        cache: inout [String: GitIgnoreFile?]
    ) -> Bool {
        guard !includeIgnored else { return false }
        var ignored = false
        for directory in ancestorDirectories(of: url) {
            guard let rules = Self.gitIgnoreFile(at: directory, cache: &cache) else { continue }
            let relativePath = Self.relativePath(of: url, to: directory)
            guard let match = rules.lastMatch(for: relativePath, isDirectory: isDirectory) else { continue }
            ignored = !match.isNegated
        }
        return ignored
    }

    /// The folders from the coding folder down to the entry's parent, shallowest first.
    private func ancestorDirectories(of url: URL) -> [URL] {
        var directories: [URL] = []
        var current = url.deletingLastPathComponent()
        while true {
            directories.append(current)
            if current.path == root.path { break }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return directories.reversed()
    }

    private static func gitIgnoreFile(at directory: URL, cache: inout [String: GitIgnoreFile?]) -> GitIgnoreFile? {
        if let cached = cache[directory.path] { return cached }
        let file = Self.gitIgnoreFile(at: directory)
        cache[directory.path] = file
        return file
    }

    private static func gitIgnoreFile(at directory: URL) -> GitIgnoreFile? {
        let url = directory.appending(path: ".gitignore")
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return GitIgnoreFile(contents: contents)
    }

    private static func relativePath(of url: URL, to directory: URL) -> String {
        guard url.path.hasPrefix(directory.path + "/") else { return url.lastPathComponent }
        return String(url.path.dropFirst(directory.path.count + 1))
    }
}

/// The rules of one `.gitignore` file, in file order. The last matching rule wins, so a negated
/// rule re-includes what an earlier rule ignored. Patterns match paths relative to the folder
/// that owns the file, like git: a pattern without a slash matches at any depth, a leading slash
/// anchors the pattern to that folder, and a trailing slash restricts the rule to folders.
nonisolated struct GitIgnoreFile: Sendable {
    struct Rule: Sendable {
        let isNegated: Bool
        let isDirectoryOnly: Bool
        let pattern: GlobPattern
    }

    private let rules: [Rule]

    init(contents: String) {
        var parsed: [Rule] = []
        for rawLine in contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            guard let rule = Self.rule(for: rawLine) else { continue }
            parsed.append(rule)
        }
        rules = parsed
    }

    /// The last rule that matches, or nil when no rule does.
    func lastMatch(for relativePath: String, isDirectory: Bool) -> Rule? {
        var match: Rule?
        for rule in rules {
            if rule.isDirectoryOnly, !isDirectory { continue }
            if rule.pattern.matches(relativePath: relativePath) { match = rule }
        }
        return match
    }

    private static func rule(for line: Substring) -> Rule? {
        var line = line
        var isNegated = false
        if line.hasPrefix("!") {
            isNegated = true
            line = line.dropFirst()
        }
        guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
        var isDirectoryOnly = false
        if line.hasSuffix("/") {
            isDirectoryOnly = true
            line = line.dropLast()
        }
        let text = unescape(line)
        guard !text.isEmpty, let pattern = try? GlobPattern(text) else { return nil }
        return Rule(isNegated: isNegated, isDirectoryOnly: isDirectoryOnly, pattern: pattern)
    }

    /// `\#`, `\!` and `\\` keep their escaped character literal, so an escaped hash or bang is
    /// part of the pattern instead of starting a comment or a negation.
    private static func unescape(_ text: Substring) -> String {
        var result = String()
        var iterator = text.makeIterator()
        while let character = iterator.next() {
            if character == "\\", let escaped = iterator.next() {
                result.append(escaped)
            } else {
                result.append(character)
            }
        }
        return result
    }
}
