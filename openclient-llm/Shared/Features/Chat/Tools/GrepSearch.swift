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
    /// Longest line, in characters, that the regular expression is applied to.
    static let maxMatchedLineCharacters = 10_000
    static let timeBudget = Duration.seconds(10)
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

    /// Runs the search off the main actor. Throws when the caller cancels; a search that runs out of
    /// its time budget ends early and says so with the truncation marker. A walk cut short by the
    /// visited cap also reports truncation, so a search that reached no match yet warns instead of
    /// claiming there are none.
    @concurrent
    func run(_ arguments: GrepArguments, at target: URL) async throws -> String {
        let realRoot = Self.realPath(of: root)
        let collector = FileCollector(
            realRoot: realRoot,
            globRegex: arguments.globRegex,
            walk: CodeSearchWalk(includeIgnored: arguments.includeIgnored, root: root)
        )
        var scanner = FileScanner(arguments: arguments, realRoot: realRoot, deadline: ContinuousClock.now + GrepSearch.timeBudget)
        let collected = collector.collect(from: target)
        for file in collected.files where !scanner.isFull {
            try Task.checkCancellation()
            scanner.scan(file)
        }
        let isTruncated = scanner.isTruncated || collected.isTruncated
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
            guard !shown.isEmpty else {
                // The walk or scan stopped early, so "No matches" would claim more than the
                // search saw; warn about the partial coverage instead.
                let escapedPattern = ToolOutputEscaping.escapingControls(in: arguments.pattern)
                let text = isTruncated
                    ? "The search stopped before visiting every file, so matches for \(escapedPattern) " +
                        "may exist in files it did not reach."
                    : "No matches for \(escapedPattern)."
                return Self.bounded(text).text + "\n"
            }
            let body: String
            switch arguments.outputMode {
            case .content: body = content(shown)
            case .files: body = shown.map { ToolOutputEscaping.escapingControls(in: $0.relativePath) }
                .joined(separator: "\n")
            case .count: body = counts(shown)
            }
            let bounded = Self.bounded(body)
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
                var lines: [String] = []
                for entry in result.entries {
                    if entry.isMatch {
                        guard remaining > 0 else { break }
                        remaining -= 1
                    }
                    lines.append(Self.line(entry, in: result.relativePath))
                }
                blocks.append(lines.joined(separator: "\n"))
            }
            return blocks.joined(separator: "\n\n")
        }

        /// `path:COUNT`, the busiest files first and then by path.
        private func counts(_ results: [FileResult]) -> String {
            results
                .sorted { ($0.matchCount, $1.relativePath) > ($1.matchCount, $0.relativePath) }
                .map { "\(ToolOutputEscaping.escapingControls(in: $0.relativePath)):\($0.matchCount)" }
                .joined(separator: "\n")
        }

        private static func line(_ entry: Entry, in path: String) -> String {
            let text = ToolOutputEscaping.escapingControls(in: entry.text.count <= GrepSearch.maxLineCharacters
                ? entry.text
                : String(entry.text.prefix(GrepSearch.maxLineCharacters)) + "...")
            let shownPath = ToolOutputEscaping.escapingControls(in: path)
            return entry.isMatch ? "\(shownPath):\(entry.number): \(text)" : "\(shownPath)-\(entry.number)- \(text)"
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
        let realRoot: String
        let globRegex: NSRegularExpression?
        let walk: CodeSearchWalk

        /// Files to search, in path order, skipping every symbolic link: a link to a file outside
        /// the folder would otherwise be read and returned, with no approval, because `grep` is
        /// always allowed. A folder is walked without descending into the generated trees or the
        /// `.gitignore`-ignored folders. `isTruncated` reports the visited cap cutting the walk
        /// short, so the result can say the search is partial instead of complete.
        func collect(from target: URL) -> (files: [URL], isTruncated: Bool) {
            if !isDirectory(target) { return (isSymbolicLink(target) ? [] : [target], false) }
            guard let enumerator = FileManager.default.enumerator(
                at: target, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey], options: []
            ) else { return ([], false) }
            var urls: [URL] = []
            var visited = 0
            var isTruncated = false
            var gitIgnoreCache: [String: GitIgnoreFile?] = [:]
            for case let url as URL in enumerator {
                visited += 1
                if visited > GrepSearch.maxVisitedEntries {
                    isTruncated = true
                    break
                }
                if isSymbolicLink(url) { continue }
                let entryIsDirectory = isDirectory(url)
                if walk.skipsEntry(
                    url, isDirectory: entryIsDirectory, enumerator: enumerator, gitIgnoreCache: &gitIgnoreCache
                ) {
                    continue
                }
                if !entryIsDirectory, matchesName(url.lastPathComponent) { urls.append(url) }
            }
            return (sorted(urls), isTruncated)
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

        private func isSymbolicLink(_ url: URL) -> Bool {
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        }
    }

    // MARK: - Scanning files

    private struct FileScanner {
        let arguments: GrepArguments
        let realRoot: String
        let deadline: ContinuousClock.Instant

        private(set) var results: [FileResult] = []
        private(set) var isTruncated = false
        private(set) var isFull = false

        mutating func scan(_ url: URL) {
            guard let text = GrepSearch.readableText(at: url, realRoot: realRoot) else { return }
            // A trailing newline ends the last line; it does not start an empty one.
            var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
            if lines.last?.isEmpty == true { lines.removeLast() }
            var matches: [Entry] = []
            for (index, line) in lines.enumerated() {
                if index % 256 == 0 {
                    guard ContinuousClock.now < deadline else {
                        isTruncated = true
                        isFull = true
                        break
                    }
                }
                let matched = line.count <= GrepSearch.maxMatchedLineCharacters
                    ? line
                    : String(line.prefix(GrepSearch.maxMatchedLineCharacters))
                guard arguments.regex.firstMatch(in: matched, range: GrepSearch.fullRange(matched)) != nil else { continue }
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
                relativePath: GrepSearch.relativePath(of: url, realRoot: realRoot),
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

    /// Nil for files whose real path leaves the folder, files over the size limit, files with a NUL
    /// byte near the start, and files that are not valid UTF-8. A file is read only up to the limit
    /// plus one byte, so a larger file is never buffered.
    private static func readableText(at url: URL, realRoot: String) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber,
              size.int64Value > 0, size.int64Value <= Int64(maxFileBytes),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxFileBytes + 1),
              data.count <= maxFileBytes,
              !data.prefix(binaryCheckBytes).contains(0) else { return nil }
        let path = realPath(of: url)
        guard path == realRoot || path.hasPrefix(realRoot + "/") else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func relativePath(of url: URL, realRoot: String) -> String {
        let path = realPath(of: url)
        guard path.hasPrefix(realRoot + "/") else { return url.lastPathComponent }
        return String(path.dropFirst(realRoot.count + 1))
    }

    private static func realPath(of url: URL) -> String {
        url.path.withCString { pointer in
            guard let resolved = realpath(pointer, nil) else { return url.path }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    private static func fullRange(_ string: String) -> NSRange {
        NSRange(location: 0, length: string.utf16.count)
    }
}
