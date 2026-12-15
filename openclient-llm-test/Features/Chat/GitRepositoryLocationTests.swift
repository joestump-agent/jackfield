//
//  GitRepositoryLocationTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class GitRepositoryLocationTests: XCTestCase {
    func test_initParsing_gitHubBrowserURL_keepsOwnerAndRepositoryOnly() throws {
        // When
        let location = try GitRepositoryLocation(
            parsing: " https://github.com/Owner/skills.git/tree/main/skills/pdf ",
            customKind: .gitea
        )

        // Then: github.com ignores the custom kind.
        XCTAssertEqual(location.kind, .github)
        XCTAssertEqual(location.projectPath, ["Owner", "skills"])
        XCTAssertEqual(location.displayName, "github.com/Owner/skills")
        XCTAssertEqual(
            location.archiveURL(ref: nil)?.absoluteString,
            "https://api.github.com/repos/Owner/skills/zipball"
        )
        XCTAssertEqual(
            location.archiveURL(ref: "feature/pdf")?.absoluteString,
            "https://api.github.com/repos/Owner/skills/zipball/feature%2Fpdf"
        )
    }

    func test_initParsing_shorthand_meansGitHub() throws {
        // When
        let location = try GitRepositoryLocation(parsing: "owner/skills", customKind: .gitlab)

        // Then
        XCTAssertEqual(location.host, "github.com")
        XCTAssertEqual(location.kind, .github)
        XCTAssertNil(GitRepositoryLocation.hostName(in: "owner/skills"))
    }

    func test_archiveURL_gitLabSubgroup_encodesTheProjectPath() throws {
        // Given
        let location = try GitRepositoryLocation(
            parsing: "https://gitlab.com/team/tools/skills/-/tree/main",
            customKind: .gitea
        )

        // Then
        XCTAssertEqual(location.kind, .gitlab)
        XCTAssertEqual(location.projectPath, ["team", "tools", "skills"])
        XCTAssertEqual(
            location.archiveURL(ref: "v1.2")?.absoluteString,
            "https://gitlab.com/api/v4/projects/team%2Ftools%2Fskills/repository/archive.zip?sha=v1.2"
        )
    }

    func test_archiveURL_giteaHost_needsARefAndUsesTheGiteaAPI() throws {
        // Given
        let location = try GitRepositoryLocation(parsing: "git.example.com:3000/owner/skills", customKind: .gitea)

        // Then
        XCTAssertNil(location.archiveURL(ref: nil))
        XCTAssertEqual(
            location.archiveURL(ref: "main")?.absoluteString,
            "https://git.example.com:3000/api/v1/repos/owner/skills/archive/main.zip"
        )
        XCTAssertEqual(
            location.giteaRepositoryURL?.absoluteString,
            "https://git.example.com:3000/api/v1/repos/owner/skills"
        )
        XCTAssertEqual(GitRepositoryLocation.hostName(in: "git.example.com:3000/owner/skills"), "git.example.com")
        XCTAssertNil(GitRepositoryLocation.knownKind(forHost: "git.example.com"))
    }

    func test_archiveURL_gitHubEnterpriseHost_usesTheV3API() throws {
        // Given
        let location = try GitRepositoryLocation(parsing: "https://ghe.example.com/owner/skills", customKind: .github)

        // Then
        XCTAssertEqual(
            location.archiveURL(ref: nil)?.absoluteString,
            "https://ghe.example.com/api/v3/repos/owner/skills/zipball"
        )
    }

    func test_initParsing_invalidAddresses_throwTheMatchingError() {
        XCTAssertThrowsError(try GitRepositoryLocation(parsing: "http://github.com/o/r", customKind: .gitea)) {
            XCTAssertEqual($0 as? GitRepositoryLocation.ParseError, .insecureScheme)
        }
        XCTAssertThrowsError(try GitRepositoryLocation(parsing: "https://github.com/owner", customKind: .gitea)) {
            XCTAssertEqual($0 as? GitRepositoryLocation.ParseError, .missingRepository)
        }
        XCTAssertThrowsError(try GitRepositoryLocation(parsing: "https://u:p@github.com/o/r", customKind: .gitea)) {
            XCTAssertEqual($0 as? GitRepositoryLocation.ParseError, .invalidURL)
        }
        XCTAssertThrowsError(try GitRepositoryLocation(parsing: "https://github.com/o/r%20x", customKind: .gitea)) {
            XCTAssertEqual($0 as? GitRepositoryLocation.ParseError, .missingRepository)
        }
    }

    func test_normalizedRef_emptyOrUnsafe_returnsNilOrThrows() throws {
        XCTAssertNil(try GitRepositoryLocation.normalizedRef("  "))
        XCTAssertEqual(try GitRepositoryLocation.normalizedRef(" release/1.0 "), "release/1.0")
        for ref in ["two words", "../main", "main?x", "a//b"] {
            XCTAssertThrowsError(try GitRepositoryLocation.normalizedRef(ref), ref) {
                XCTAssertEqual($0 as? GitRepositoryLocation.ParseError, .invalidRef)
            }
        }
    }

    func test_normalizedAccessToken_acceptsOneHeaderSafeLine() throws {
        XCTAssertNil(try GitRepositoryLocation.normalizedAccessToken(""))
        XCTAssertEqual(try GitRepositoryLocation.normalizedAccessToken(" token-12345 "), "token-12345")
        for token in ["short", "has a space in it", "line\nbreak-token"] {
            XCTAssertThrowsError(try GitRepositoryLocation.normalizedAccessToken(token)) {
                XCTAssertEqual($0 as? GitRepositoryLocation.ParseError, .invalidAccessToken)
            }
        }
    }

    func test_authorizationHeader_matchesEachHost() throws {
        let github = try GitRepositoryLocation(parsing: "github.com/o/r", customKind: .gitea)
        let gitlab = try GitRepositoryLocation(parsing: "gitlab.com/o/r", customKind: .gitea)
        let gitea = try GitRepositoryLocation(parsing: "git.example.com/o/r", customKind: .gitea)

        XCTAssertTrue(github.authorizationHeader(token: "t0ken-value") == ("Authorization", "Bearer t0ken-value"))
        XCTAssertTrue(gitlab.authorizationHeader(token: "t0ken-value") == ("PRIVATE-TOKEN", "t0ken-value"))
        XCTAssertTrue(gitea.authorizationHeader(token: "t0ken-value") == ("Authorization", "token t0ken-value"))
    }
}
