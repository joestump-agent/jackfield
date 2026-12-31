//
//  GrepArguments.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The validated arguments of one `grep` call. Building it checks every argument, including
/// compiling the regular expression, before the tool touches the file system.
nonisolated struct GrepArguments {
    enum OutputMode: String {
        case content
        case files
        case count
    }

    static let maxPatternLength = 1_000
    static let maxContextLines = 5

    private static let maxArgumentsLength = 8_000
    private static let allowedKeys: Set<String> = [
        "pattern", "path", "glob", "output_mode", "ignore_case", "context_lines", "include_ignored"
    ]

    let pattern: String
    let path: String?
    let glob: String?
    let outputMode: OutputMode
    let ignoreCase: Bool
    let contextLines: Int
    let includeIgnored: Bool
    let regex: NSRegularExpression
    let globRegex: NSRegularExpression?

    init(arguments: String) throws {
        guard arguments.utf8.count <= Self.maxArgumentsLength,
              let jsonObject = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) else {
            throw GrepTool.ExecutionError.invalidArguments
        }
        guard let object = jsonObject as? [String: Any] else {
            throw GrepTool.ExecutionError.invalidArguments
        }
        try self.init(object: object)
    }

    private init(object: [String: Any]) throws {
        guard Set(object.keys).isSubset(of: Self.allowedKeys) else {
            throw GrepTool.ExecutionError.unknownArgument
        }
        guard let pattern = object["pattern"] as? String else {
            throw GrepTool.ExecutionError.invalidArgument("pattern")
        }
        self.pattern = pattern
        path = try Self.optionalString(object["path"], "path")
        glob = try Self.optionalString(object["glob"], "glob")
        ignoreCase = try Self.optionalBoolean(object["ignore_case"], "ignore_case") ?? false
        contextLines = try Self.optionalInteger(object["context_lines"]) ?? 0
        includeIgnored = try Self.optionalBoolean(object["include_ignored"], "include_ignored") ?? false
        guard !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GrepTool.ExecutionError.blankPattern
        }
        guard pattern.count <= Self.maxPatternLength else {
            throw GrepTool.ExecutionError.patternTooLong
        }
        guard (0...Self.maxContextLines).contains(contextLines) else {
            throw GrepTool.ExecutionError.invalidContextLines
        }
        let modeName = try Self.optionalString(object["output_mode"], "output_mode")
        if modeName == nil {
            outputMode = .content
        } else if let mode = OutputMode(rawValue: modeName ?? "") {
            outputMode = mode
        } else {
            throw GrepTool.ExecutionError.invalidOutputMode
        }
        do {
            guard !Self.hasNestedQuantifier(pattern) else {
                throw GrepTool.ExecutionError.unsafeRegex(pattern)
            }
            regex = try NSRegularExpression(pattern: pattern, options: ignoreCase ? .caseInsensitive : [])
            globRegex = try glob.map { try GrepFileNameGlob.regularExpression(for: $0) }
        } catch let error as GrepTool.ExecutionError {
            throw error
        } catch {
            throw GrepTool.ExecutionError.invalidRegex(pattern)
        }
    }

    private static func optionalString(_ value: Any?, _ name: String) throws -> String? {
        guard let value else { return nil }
        guard let string = value as? String else { throw GrepTool.ExecutionError.invalidArgument(name) }
        return string
    }

    private static func optionalBoolean(_ value: Any?, _ name: String) throws -> Bool? {
        guard let value else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw GrepTool.ExecutionError.invalidArgument(name)
        }
        return number.boolValue
    }

    /// Accepts whole numbers only, so `2.5`, `"2"`, and booleans are the wrong type.
    private static func optionalInteger(_ value: Any?) throws -> Int? {
        guard let value else { return nil }
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(number),
              abs(number.doubleValue) < 1_000_000 else {
            throw GrepTool.ExecutionError.invalidArgument("context_lines")
        }
        return number.intValue
    }

    /// A quantifier on a group that itself holds a quantifier, such as `(a+)+` or `(ab*){2,3}`,
    /// can backtrack for minutes on one short line and no check can interrupt it, so it is
    /// refused up front, before any file is read.
    static func hasNestedQuantifier(_ pattern: String) -> Bool {
        var scanner = NestedQuantifierScanner(characters: Array(pattern))
        return scanner.scan()
    }

    private struct NestedQuantifierScanner {
        let characters: [Character]
        var openGroups: [Bool] = []
        var index = 0
        var inCharacterClass = false

        mutating func scan() -> Bool {
            while index < characters.count {
                let character = characters[index]
                if character == "\\" {
                    index += 2
                } else if inCharacterClass {
                    inCharacterClass = character != "]"
                    index += 1
                } else if handles(character) {
                    return true
                } else {
                    index += 1
                }
            }
            return false
        }

        /// True when `character` closes a quantified group that contains a quantifier.
        private mutating func handles(_ character: Character) -> Bool {
            switch character {
            case "[":
                inCharacterClass = true
            case "(":
                openGroups.append(false)
            case ")":
                let containsQuantifier = openGroups.popLast() ?? false
                let quantifierLength = repetitionLength(after: index)
                index += quantifierLength ?? 0
                return containsQuantifier && quantifierLength != nil
            case "*", "+":
                markQuantified()
            case "?":
                // A `?` right after `(` is group syntax, not a quantifier.
                if index == 0 || characters[index - 1] != "(" {
                    markQuantified()
                }
            case "{":
                if let length = repetitionLength(after: index - 1) {
                    markQuantified()
                    index += length - 1
                }
            default:
                break
            }
            return false
        }

        private mutating func markQuantified() {
            for position in openGroups.indices {
                openGroups[position] = true
            }
        }

        /// The length of the quantifier that starts right after `position`, or nil when there is none.
        private func repetitionLength(after position: Int, unboundedOnly: Bool = false) -> Int? {
            guard position + 1 < characters.count else { return nil }
            let next = characters[position + 1]
            if next == "*" || next == "+" {
                return position + 2 < characters.count && characters[position + 2] == "?" ? 2 : 1
            }
            if unboundedOnly, next == "?" {
                return nil
            }
            guard next == "{", let close = characters[(position + 2)...].firstIndex(of: "}") else { return nil }
            let parts = characters[(position + 2)..<close].split(separator: ",", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
            guard !unboundedOnly || (parts.count == 2 && parts[1].isEmpty) else { return nil }
            return close - position
        }
    }
}

/// Matches file names against a glob of literal text, `*` (any run of characters) and `?` (one
/// character). Names only: neither wildcard crosses a path separator and `**` is rejected.
nonisolated enum GrepFileNameGlob {
    static func regularExpression(for glob: String) throws -> NSRegularExpression {
        guard !glob.isEmpty, !glob.contains("**"), !glob.contains("/") else {
            throw GrepTool.ExecutionError.invalidGlob
        }
        var pattern = "^"
        for character in glob {
            switch character {
            case "*": pattern += "[^/]*"
            case "?": pattern += "[^/]"
            default: pattern += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        return try NSRegularExpression(pattern: pattern + "$")
    }
}
