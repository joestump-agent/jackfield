//
//  GitRepositoryLocation.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The kinds of Git host whose archive API the app can download a repository from.
nonisolated enum GitHostKind: String, CaseIterable, Equatable, Sendable {
    /// github.com or GitHub Enterprise Server.
    case github
    /// gitlab.com or a self-managed GitLab.
    case gitlab
    /// Gitea or Forgejo.
    case gitea
}

/// A repository on a Git host, parsed from the address a person enters.
nonisolated struct GitRepositoryLocation: Equatable, Sendable {
    nonisolated enum ParseError: LocalizedError, Equatable {
        case invalidURL
        case insecureScheme
        case missingRepository
        case invalidRef
        case invalidAccessToken

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                String(localized: "Enter a repository address such as https://github.com/owner/repository.")
            case .insecureScheme:
                String(localized: "The repository address must start with https://.")
            case .missingRepository:
                String(localized: "The address must name an owner and a repository.")
            case .invalidRef:
                String(localized: """
                    Enter a branch, tag, or commit without spaces, or leave it empty for the default branch.
                    """)
            case .invalidAccessToken:
                String(localized: "The access token must be one line of 8 to 4,096 characters without spaces.")
            }
        }
    }

    let host: String
    let port: Int?
    /// The owner and repository, or for GitLab the group path and project.
    let projectPath: [String]
    let kind: GitHostKind

    /// Parses an `https://` repository address, a host-relative address such as `gitea.example.com/owner/repo`,
    /// or the GitHub shorthand `owner/repo`. Path segments after the repository, such as `tree/main`, are ignored.
    /// `customKind` applies to hosts other than github.com and gitlab.com.
    init(parsing text: String, customKind: GitHostKind) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let address: String
        if trimmed.contains("://") {
            address = trimmed
        } else if Self.isGitHubShorthand(trimmed) {
            address = "https://github.com/\(trimmed)"
        } else {
            address = "https://\(trimmed)"
        }
        guard let components = URLComponents(string: address),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil else { throw ParseError.invalidURL }
        guard components.scheme?.lowercased() == "https" else { throw ParseError.insecureScheme }
        let kind = Self.knownKind(forHost: host) ?? customKind
        let segments = components.path.split(separator: "/").map(String.init)
        var project = kind == .gitlab ? Array(segments.prefix { $0 != "-" }) : Array(segments.prefix(2))
        if let last = project.last, last.hasSuffix(".git") {
            project[project.count - 1] = String(last.dropLast(4))
        }
        guard project.count >= 2, project.allSatisfy(Self.isValidSegment) else { throw ParseError.missingRepository }
        self.host = host
        self.port = components.port
        self.projectPath = project
        self.kind = kind
    }

    /// `github.com` and `gitlab.com` need no choice of host kind.
    static func knownKind(forHost host: String) -> GitHostKind? {
        switch host.lowercased() {
        case "github.com", "www.github.com": .github
        case "gitlab.com", "www.gitlab.com": .gitlab
        default: nil
        }
    }

    /// The host an address names, if it names one, so the screen can ask for the host kind.
    static func hostName(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGitHubShorthand(trimmed) else { return nil }
        let address = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        return URLComponents(string: address)?.host?.lowercased()
    }

    /// A branch, tag, or commit, or nil for the default branch.
    static func normalizedRef(_ text: String) throws -> String? {
        let ref = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ref.isEmpty else { return nil }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "?#\\~^:*[\""))
        guard ref.count <= 255, ref.unicodeScalars.allSatisfy({ !forbidden.contains($0) }),
              ref.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw ParseError.invalidRef }
        return ref
    }

    /// A token for one HTTP header: printable ASCII without spaces, or nil when none was entered.
    static func normalizedAccessToken(_ text: String) throws -> String? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }
        guard (8...4_096).contains(token.count),
              token.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) else {
            throw ParseError.invalidAccessToken
        }
        return token
    }

    /// The repository as people write it, such as `github.com/owner/repository`.
    var displayName: String {
        ([authority] + projectPath).joined(separator: "/")
    }

    /// Where the host serves a ZIP archive of the repository. Gitea needs a ref; the others default to the default
    /// branch without one.
    func archiveURL(ref: String?) -> URL? {
        let owner = Self.encoded(projectPath[0])
        let repository = Self.encoded(projectPath[projectPath.count - 1])
        switch kind {
        case .github:
            let base = host == "github.com" || host == "www.github.com" ? "https://api.github.com" : "\(origin)/api/v3"
            let suffix = ref.map { "/\(Self.encoded($0))" } ?? ""
            return URL(string: "\(base)/repos/\(owner)/\(repository)/zipball\(suffix)")
        case .gitlab:
            let project = Self.encoded(projectPath.joined(separator: "/"))
            var components = URLComponents(string: "\(origin)/api/v4/projects/\(project)/repository/archive.zip")
            if let ref { components?.queryItems = [URLQueryItem(name: "sha", value: ref)] }
            return components?.url
        case .gitea:
            guard let ref else { return nil }
            let encodedRef = ref.split(separator: "/").map { Self.encoded(String($0)) }.joined(separator: "/")
            return URL(string: "\(origin)/api/v1/repos/\(owner)/\(repository)/archive/\(encodedRef).zip")
        }
    }

    /// Gitea's repository record, which names the default branch.
    var giteaRepositoryURL: URL? {
        URL(string: "\(origin)/api/v1/repos/\(Self.encoded(projectPath[0]))/\(Self.encoded(projectPath[1]))")
    }

    /// The header each host reads an access token from.
    func authorizationHeader(token: String) -> (field: String, value: String) {
        switch kind {
        case .github: ("Authorization", "Bearer \(token)")
        case .gitlab: ("PRIVATE-TOKEN", token)
        case .gitea: ("Authorization", "token \(token)")
        }
    }
}

private nonisolated extension GitRepositoryLocation {
    var authority: String {
        port.map { "\(host):\($0)" } ?? host
    }

    var origin: String {
        "https://\(authority)"
    }

    static func isGitHubShorthand(_ text: String) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].contains(".") && !parts[0].contains(":")
            && parts.allSatisfy { isValidSegment(String($0)) }
    }

    static func isValidSegment(_ segment: String) -> Bool {
        guard !segment.isEmpty, segment != ".", segment != ".." else { return false }
        return segment.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "._-".unicodeScalars.contains(scalar))
        }
    }

    /// Percent-encodes one path segment, including any slash in it.
    static func encoded(_ segment: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }
}
