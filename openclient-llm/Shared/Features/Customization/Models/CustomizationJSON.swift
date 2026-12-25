//
//  CustomizationJSON.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization JSON Parsing
//
// Tolerant parsing of customization answers. Models wrap their JSON in code fences or
// surrounding prose, so the parser walks the balanced JSON objects in the reply and
// takes the first one that decodes as an answer. Field values are sanitized afterwards:
// control characters are stripped, oversized fields are rejected, and single-line fields
// are collapsed. The transcript, tag, project and agent-card text inside an answer is
// untrusted data and is only ever read as data.
//
// @joestump 12/20/2026 - Added with the customization model setting and generator.
// @joestump 12/22/2026 - Skip stray braces in prose instead of stopping at the first object.

nonisolated enum CustomizationJSON {
    // MARK: - Extraction

    /// The first balanced JSON object in `text` that `interpret` accepts. Prose can hold
    /// braces of its own ("use {name} as a placeholder") before the answer, so a candidate
    /// that does not interpret as an answer is skipped rather than ending the search.
    static func firstAnswer<Answer>(in text: String, interpret: (Data) -> Answer?) -> Answer? {
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            guard characters[index] == "{" else {
                index += 1
                continue
            }
            if let object = balancedObject(startingAt: index, in: characters),
               let answer = interpret(object) {
                return answer
            }
            index += 1
        }
        return nil
    }

    // MARK: - Sanitizing

    /// Strips control characters and collapses the value to a single trimmed line.
    static func singleLine(_ value: String) -> String {
        collapseNewlines(stripControlCharacters(value))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strips control characters, keeping newlines so multi-line excerpts survive.
    static func stripControlCharacters(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.map { scalar in
            // Keep printable scalars plus tab, newline and carriage return.
            if scalar == "\t" || scalar == "\n" || scalar == "\r" { return scalar }
            if scalar.properties.generalCategory == .control { return " " }
            return scalar
        }))
    }

    /// True when the value passes the shared length rule for generated fields.
    static func withinCharacterLimit(_ value: String, limit: Int) -> Bool {
        !value.isEmpty && value.count <= limit
    }

    // MARK: - Private

    private static func collapseNewlines(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func balancedObject(startingAt start: Int, in characters: [Character]) -> Data? {
        var depth = 0
        var insideString = false
        var escaped = false
        var index = start
        while index < characters.count {
            let character = characters[index]
            if insideString {
                if escaped {
                    escaped = false
                } else if character == #"\"# {
                    escaped = true
                } else if character == "\"" {
                    insideString = false
                }
            } else {
                switch character {
                case "\"":
                    insideString = true
                case "{":
                    depth += 1
                case "}":
                    depth -= 1
                    if depth == 0 {
                        let objectText = String(characters[start...index])
                        return objectText.data(using: .utf8)
                    }
                default:
                    break
                }
            }
            index += 1
        }
        return nil
    }
}
