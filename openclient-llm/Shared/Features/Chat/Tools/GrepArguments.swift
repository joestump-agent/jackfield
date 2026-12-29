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
        "pattern", "path", "glob", "output_mode", "ignore_case", "context_lines"
    ]

    let pattern: String
    let path: String?
    let glob: String?
    let outputMode: OutputMode
    let ignoreCase: Bool
    let contextLines: Int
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
        ignoreCase = try Self.optionalBoolean(object["ignore_case"]) ?? false
        contextLines = try Self.optionalInteger(object["context_lines"]) ?? 0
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

    private static func optionalBoolean(_ value: Any?) throws -> Bool? {
        guard let value else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw GrepTool.ExecutionError.invalidArgument("ignore_case")
        }
        return number.boolValue
    }

    /// Accepts whole numbers only, so `2.5`, `"2"`, and booleans are the wrong type.
    private static func optionalInteger(_ value: Any?) throws -> Int? {
        guard let value else { return nil }
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == number.doubleValue.rounded(),
              abs(number.doubleValue) < 1_000_000 else {
            throw GrepTool.ExecutionError.invalidArgument("context_lines")
        }
        return number.intValue
    }

    /// A quantifier on a group that itself holds a quantifier, such as `(a+)+`, can backtrack for
    /// minutes on one short line and no check can interrupt it, so it is refused up front.
    static func hasNestedQuantifier(_ pattern: String) -> Bool {
        var depth = 0
        var quantifiedAtDepth: [Int] = []
        var groupIsQuantified: [Bool] = []
        var escaped = false
        var previousWasAtom = false
        for character in pattern {
            if escaped {
                escaped = false
                previousWasAtom = true
                continue
            }
            switch character {
            case "\\":
                escaped = true
            case "(":
                depth += 1
                groupIsQuantified.append(false)
                previousWasAtom = false
            case ")":
                if let inner = groupIsQuantified.popLast(), inner { quantifiedAtDepth.append(depth) }
                depth -= 1
                previousWasAtom = true
            case "*", "+", "?", "{":
                if previousWasAtom, depth > 0, quantifiedAtDepth.last == depth { return true }
                if depth > 0 { quantifiedAtDepth.removeAll { $0 > depth }; groupIsQuantified[groupIsQuantified.count - 1] = true }
                previousWasAtom = false
            case "|":
                previousWasAtom = false
            default:
                previousWasAtom = true
            }
        }
        return false
    }
}

/// Matches file names against a glob of literal text, `*` (any run of characters) and `?` (one
/// character). Names only: neither wildcard crosses a path separator and `**` is rejected.
nonisolated enum GrepFileNameGlob {
    static func regularExpression(for glob: String) throws -> NSRegularExpression {
        guard !glob.isEmpty, !glob.contains("**"), !glob.contains("/") else { throw GrepTool.ExecutionError.invalidGlob }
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
