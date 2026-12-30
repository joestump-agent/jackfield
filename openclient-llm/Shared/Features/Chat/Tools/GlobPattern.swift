//
//  GlobPattern.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// A glob pattern matched against `/`-separated relative paths. `*` and `?` stay inside one segment,
/// `[abc]`, `[a-z]` and `[!abc]` are character classes, and a `**` segment matches zero or more
/// whole segments. Matching is case-sensitive and never touches the file system.
nonisolated struct GlobPattern: Sendable {
    static let maxLength = 1_024

    private let segments: [Segment]

    init(_ pattern: String) throws {
        guard !pattern.isEmpty, pattern.count <= Self.maxLength, !pattern.contains("\\") else {
            throw PatternError.invalidPattern
        }
        let parts = pattern.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty else { throw PatternError.invalidPattern }
        var segments = try parts.map { try Segment(String($0)) }
        // Like common coding harnesses, a bare file name matches at any depth.
        if !pattern.contains("/") {
            segments.insert(.anyDepth, at: 0)
        }
        self.segments = segments
    }

    func matches(relativePath: String) -> Bool {
        let pathSegments = relativePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var memo: [Int: Bool] = [:]

        // Memoized so a pattern with many `**` segments matches each (pattern, path) pair once.
        func isMatch(_ patternIndex: Int, _ pathIndex: Int) -> Bool {
            let key = patternIndex * (pathSegments.count + 1) + pathIndex
            if let cached = memo[key] { return cached }
            let result: Bool
            if patternIndex >= segments.count {
                result = pathIndex == pathSegments.count
            } else if case .anyDepth = segments[patternIndex] {
                result = isMatch(patternIndex + 1, pathIndex)
                    || (pathIndex < pathSegments.count && isMatch(patternIndex, pathIndex + 1))
            } else if pathIndex < pathSegments.count, segments[patternIndex].matches(pathSegments[pathIndex]) {
                result = isMatch(patternIndex + 1, pathIndex + 1)
            } else {
                result = false
            }
            memo[key] = result
            return result
        }

        return isMatch(0, 0)
    }

    // MARK: - Segments

    private enum Segment: Sendable {
        case anyDepth
        case tokens([Token])

        init(_ text: String) throws {
            if text.count > 1, text.allSatisfy({ $0 == "*" }) {
                self = .anyDepth
            } else {
                self = .tokens(try Token.tokens(for: text))
            }
        }

        func matches(_ text: String) -> Bool {
            switch self {
            case .anyDepth: true
            case .tokens(let tokens): Token.matches(tokens, Array(text))
            }
        }
    }

    private enum Token: Sendable {
        case star
        case question
        case characterClass(CharacterClass)
        case literal(Character)

        var isStar: Bool {
            if case .star = self { true } else { false }
        }

        func matches(_ character: Character) -> Bool {
            switch self {
            case .star: false
            case .question: true
            case .characterClass(let characterClass): characterClass.contains(character)
            case .literal(let literal): literal == character
            }
        }

        static func tokens(for text: String) throws -> [Token] {
            let characters = Array(text)
            var tokens: [Token] = []
            var index = 0
            while index < characters.count {
                let character = characters[index]
                switch character {
                case "*":
                    tokens.append(.star)
                    index += 1
                case "?":
                    tokens.append(.question)
                    index += 1
                case "[":
                    let (characterClass, next) = try CharacterClass.parse(characters, from: index + 1)
                    tokens.append(.characterClass(characterClass))
                    index = next
                default:
                    tokens.append(.literal(character))
                    index += 1
                }
            }
            return tokens
        }

        /// Iterative wildcard match with a single backtracking point; `*` is the only token that
        /// can consume a varying number of characters.
        static func matches(_ tokens: [Token], _ text: [Character]) -> Bool {
            var tokenIndex = 0
            var textIndex = 0
            var starIndex: Int?
            var starTextIndex = 0
            while textIndex < text.count {
                if tokenIndex < tokens.count, tokens[tokenIndex].matches(text[textIndex]) {
                    tokenIndex += 1
                    textIndex += 1
                } else if tokenIndex < tokens.count, tokens[tokenIndex].isStar {
                    starIndex = tokenIndex
                    starTextIndex = textIndex
                    tokenIndex += 1
                } else if let starIndex {
                    tokenIndex = starIndex + 1
                    starTextIndex += 1
                    textIndex = starTextIndex
                } else {
                    return false
                }
            }
            while tokenIndex < tokens.count, tokens[tokenIndex].isStar {
                tokenIndex += 1
            }
            return tokenIndex == tokens.count
        }
    }

    private struct CharacterClass: Sendable {
        let isNegated: Bool
        let members: Set<Character>
        let ranges: [ClosedRange<Character>]

        func contains(_ character: Character) -> Bool {
            let isMember = members.contains(character) || ranges.contains { $0.contains(character) }
            return isNegated ? !isMember : isMember
        }

        /// Parses `abc]`, `a-z]` or `!abc]`, starting after the opening bracket.
        static func parse(_ characters: [Character], from start: Int) throws -> (CharacterClass, Int) {
            var index = start
            guard index < characters.count else { throw PatternError.invalidPattern }
            let isNegated = characters[index] == "!" || characters[index] == "^"
            if isNegated { index += 1 }
            var members: Set<Character> = []
            var ranges: [ClosedRange<Character>] = []
            var isClosed = false
            while index < characters.count, !isClosed {
                let character = characters[index]
                if character == "]" {
                    isClosed = true
                } else if index + 2 < characters.count, characters[index + 1] == "-", characters[index + 2] != "]" {
                    guard character <= characters[index + 2] else { throw PatternError.invalidPattern }
                    ranges.append(character...characters[index + 2])
                    index += 3
                } else {
                    members.insert(character)
                    index += 1
                }
                if isClosed { index += 1 }
            }
            guard isClosed, !members.isEmpty || !ranges.isEmpty else { throw PatternError.invalidPattern }
            return (CharacterClass(isNegated: isNegated, members: members, ranges: ranges), index)
        }
    }

    nonisolated enum PatternError: Error, Equatable {
        case invalidPattern
    }
}
