//
//  MCPServerIconReference.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - MCPServerIconSource

nonisolated enum MCPServerIconSource: String, CaseIterable, Codable, Hashable, Sendable {
    case automatic
    case simpleIcons
    case selfhSt
    case off
}

extension MCPServerIconSource {
    nonisolated var title: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .simpleIcons: String(localized: "Simple Icons")
        case .selfhSt: String(localized: "selfh.st Icons")
        case .off: String(localized: "Off")
        }
    }
}

// MARK: - MCPServerIconLibrary

nonisolated enum MCPServerIconLibrary: Hashable, Sendable {
    case simpleIcons
    case selfhSt
}

extension MCPServerIconLibrary {
    nonisolated func url(for slug: String) -> URL? {
        let string: String
        switch self {
        case .simpleIcons:
            string = "https://cdn.simpleicons.org/\(slug)"
        case .selfhSt:
            string = "https://cdn.jsdelivr.net/gh/selfhst/icons@main/png/\(slug).png"
        }
        guard let url = URL(string: string), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }
}

// MARK: - MCPServerIconRequest

nonisolated struct MCPServerIconRequest: Hashable, Sendable {
    let library: MCPServerIconLibrary
    let slug: String
    let url: URL
}

// MARK: - MCPServerIconReference

/// Resolves an MCP server's display name to public brand icons. Icon slugs are the lowercased
/// name, so a server named "GitHub" or "github" matches the `github` icon.
nonisolated struct MCPServerIconReference: Hashable, Sendable {
    let source: MCPServerIconSource
    let name: String

    init?(source: MCPServerIconSource, name: String) {
        guard source != .off, let name = Self.normalizedName(name) else { return nil }
        self.source = source
        self.name = name
    }

    /// Trims, lowercases, and collapses whitespace. Returns `nil` when the name holds anything other
    /// than letters, digits, spaces, and hyphens, or has no icon-worthy characters.
    nonisolated static func normalizedName(_ name: String) -> String? {
        let lowered = name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !lowered.isEmpty, lowered.count <= 80 else { return nil }
        let isAllowed = lowered.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == " " || scalar == "-"
        }
        let hasSlugCharacter = lowered.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
        guard isAllowed, hasSlugCharacter else { return nil }
        return lowered
    }

    /// Slugs to try for each icon library, most likely first. Libraries name the same brand
    /// differently, e.g. Simple Icons uses `googlechrome` while selfh.st Icons uses `google-chrome`.
    nonisolated var slugs: [String] {
        let compact = name.replacingOccurrences(of: " ", with: "")
        let hyphenated = name
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
            .replacingOccurrences(of: "--", with: "-")
        var seen: Set<String> = []
        return [compact, hyphenated].filter { seen.insert($0).inserted }
    }

    nonisolated var requests: [MCPServerIconRequest] {
        let libraries: [MCPServerIconLibrary]
        switch source {
        case .automatic: libraries = [.simpleIcons, .selfhSt]
        case .simpleIcons: libraries = [.simpleIcons]
        case .selfhSt: libraries = [.selfhSt]
        case .off: libraries = []
        }
        var requests: [MCPServerIconRequest] = []
        for library in libraries {
            for slug in slugs {
                guard let url = library.url(for: slug) else { continue }
                requests.append(MCPServerIconRequest(library: library, slug: slug, url: url))
            }
        }
        return requests
    }
}
