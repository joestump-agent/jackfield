//
//  GrepSearch.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Runs one validated `grep` search and formats its plain-text result. Every cap is reported
/// with a closing marker so the model knows the output is partial.
nonisolated struct GrepSearch {
    static let maxVisitedEntries = 10_000
    static let maxReportedLines = 200
    static let maxReportedFiles = 200
    static let maxFileBytes = 10 * 1_024 * 1_024
    static let binaryCheckBytes = 8 * 1_024
    static let maxLineCharacters = 500
    static let truncatedMarker = "[... more matches not shown ...]"

    struct Entry {
        let number: Int
        let text: String
        let isMatch: Bool
    }

    struct FileResult {
        let relativePath: String
        let entries: [Entry]
        let matchCount: Int
    }

    let root: URL
    let fileManager: FileManager

    func run(_ arguments: GrepArguments, at target: URL) -> String {
        let collector = FileCollector(root: root, fileManager: fileManager, globRegex: arguments.globRegex)
        let collected = collector.collect(from: target)
        var scanner = FileScanner(arguments: arguments, fileManager: fileManager, root: root)
        for file in collected.urls where !scanner.isFull {
            scanner.scan(file)
        }
        let isTruncated = collected.hitVisitCap || scanner.isTruncated
        return ResultFormatter(arguments: arguments).format(
            scanner.results,
            isTruncated: isTruncated
        )
    }

    // MARK: - Formatting

    private struct ResultFormatter {
        let arguments: GrepArguments

        func format(_ results: [FileResult], isTruncated: Bool) -> String {
            let shown = Array(results.prefix(GrepSearch.maxReportedFiles))
            let body: String
            switch arguments.outputMode {
            case .content: body = content(shown)
            case .files: body = shown.map(\.relativePath).joined(separator: "\n")
            case .count: body = counts(shown)
            }
            let bounded = Self.bounded(shown.isEmpty ? "No matches for \(arguments.pattern)." : body)
            guard isTruncated || bounded.wasCut else { return bounded.text + "\n" }
            let separator = bounded.text.isEmpty ? "" : "\n\n"
            return bounded.text + separator + GrepSearch.truncatedMarker + "\n"
        }

        /// `path:LINE: text` per match with `path-LINE- text` context lines, and a blank line
        /// between files.
        private func content(_ results: [FileResult]) -> String {
            var remaining = GrepSearch.maxReportedLines
            var blocks: [String] = []
            for result in results where remaining > 0 {
                let lines = result.entries.filter { !$0.isMatch || remaining > 0 }.map { entry in
                    remaining -= entry.isMatch ? 1 : 0
                    return Self.line(entry, in: result.relativePath)
                }
                blocks.append(lines.joined(separator: "\n"))
            }
            return blocks.joined(separator: "\n\n")
        }

        /// `path:COUNT`, the busiest files first and then by path.
        private func counts(_ results: [FileResult]) -> String {
            results
                .sorted { ($0.matchCount, $1.relativePath) > ($1.matchCount, $0.relativePath) }
                .map { "\($0.relativePath):\($0.matchCount)" }
                .joined(separator: "\n")
        }

        private static func line(_ entry: Entry, in path: String) -> String {
            let text = entry.text.count <= GrepSearch.maxLineCharacters
                ? entry.text
                : String(entry.text.prefix(GrepSearch.maxLineCharacters)) + "..."
            return entry.isMatch ? "\(path):\(entry.number): \(text)" : "\(path)-\(entry.number)- \(text)"
        }

        /// Cuts the text to the result limit on a line boundary, never mid-line.
        private static func bounded(_ text: String) -> (text: String, wasCut: Bool) {
            guard text.count > DesktopCodingTools.resultCharacterLimit else { return (text, false) }
            var lines = text.components(separatedBy: "\n")
            while lines.count > 1, lines.joined(separator: "\n").count > DesktopCodingTools.resultCharacterLimit {
                lines.removeLast()
            }
            var cut = lines.joined(separator: "\n")
            if cut.count > DesktopCodingTools.resultCharacterLimit {
                cut = String(cut.prefix(DesktopCodingTools.resultCharacterLimit))
            }
            return (cut, true)
        }
    }

    // MARK: - Collecting files

    private struct FileCollector {
        let root: URL
        let fileManager: FileManager
        let globRegex: NSRegularExpression?

        /// Files to search, in path order. A file target is searched on its own; a folder is
        /// walked without descending into `.git`.
        func collect(from target: URL) -> (urls: [URL], hitVisitCap: Bool) {
            if !isDirectory(target) { return ([target], false) }
            guard let enumerator = fileManager.enumerator(at: target, includingPropertiesForKeys: nil) else {
                return ([], false)
            }
            var urls: [URL] = []
            var visited = 0
            for case let url as URL in enumerator {
                visited += 1
                if visited > GrepSearch.maxVisitedEntries {
                    return (sorted(urls), true)
                }
                if isDirectory(url) {
                    if url.lastPathComponent == ".git" { enumerator.skipDescendants() }
                    continue
                }
                if matchesName(url.lastPathComponent) { urls.append(url) }
            }
            return (sorted(urls), false)
        }

        private func sorted(_ urls: [URL]) -> [URL] {
            urls.sorted { $0.path < $1.path }
        }

        private func matchesName(_ name: String) -> Bool {
            guard let globRegex else { return true }
            return globRegex.firstMatch(in: name, range: GrepSearch.fullRange(name)) != nil
        }

        private func isDirectory(_ url: URL) -> Bool {
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
    }

    // MARK: - Scanning files

    private struct FileScanner {
        let arguments: GrepArguments
        let fileManager: FileManager
        let root: URL

        private(set) var results: [FileResult] = []
        private(set) var isTruncated = false
        private(set) var isFull = false

        mutating func scan(_ url: URL) {
            guard let text = GrepSearch.readableText(at: url, fileManager: fileManager) else { return }
            // A trailing newline ends the last line; it does not start an empty one.
            var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
            if lines.last?.isEmpty == true { lines.removeLast() }
            var matches: [Entry] = []
            for (index, line) in lines.enumerated() {
                guard arguments.regex.firstMatch(in: line, range: GrepSearch.fullRange(line)) != nil else { continue }
                if arguments.outputMode == .content, matches.count + reportedLines >= GrepSearch.maxReportedLines {
                    isTruncated = true
                    isFull = true
                    break
                }
                matches.append(Entry(number: index + 1, text: line, isMatch: true))
            }
            guard !matches.isEmpty else { return }
            if arguments.outputMode != .content, results.count >= GrepSearch.maxReportedFiles {
                isTruncated = true
                isFull = true
                return
            }
            let context = arguments.outputMode == .content ? withContext(matches, lines) : []
            results.append(FileResult(
                relativePath: GrepSearch.relativePath(of: url, root: root),
                entries: context,
                matchCount: matches.count
            ))
        }

        private var reportedLines: Int {
            results.reduce(0) { $0 + $1.entries.filter(\.isMatch).count }
        }

        private func withContext(_ matches: [Entry], _ lines: [String]) -> [Entry] {
            let matchNumbers = Set(matches.map(\.number))
            let wanted = Set(matches.flatMap { match in
                (match.number - arguments.contextLines...match.number + arguments.contextLines)
                    .filter { $0 >= 1 && $0 <= lines.count }
            })
            return wanted.sorted().map { number in
                Entry(number: number, text: lines[number - 1], isMatch: matchNumbers.contains(number))
            }
        }
    }

    // MARK: - Reading files

    /// Nil for files over the size limit, files with a NUL byte near the start, and files that
    /// are not valid UTF-8.
    private static func readableText(at url: URL, fileManager: FileManager) -> String? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.intValue <= maxFileBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        guard !data.prefix(binaryCheckBytes).contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func relativePath(of url: URL, root: URL) -> String {
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(root.path + "/") else { return url.lastPathComponent }
        return String(path.dropFirst(root.path.count + 1))
    }

    private static func fullRange(_ string: String) -> NSRange {
        NSRange(location: 0, length: string.utf16.count)
    }
}
