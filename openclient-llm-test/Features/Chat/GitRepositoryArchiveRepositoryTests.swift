//
//  GitRepositoryArchiveRepositoryTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class GitRepositoryArchiveRepositoryTests: XCTestCase {
    private let archive = Data("zip bytes".utf8)

    func test_downloadArchive_gitHubRedirect_sendsTheTokenOnlyToTheAPIHost() async throws {
        // Given: GitHub answers with a redirect to a download host that needs no token.
        let apiHost = uniqueHost("ghe")
        let downloadHost = uniqueHost("codeload")
        let location = try GitRepositoryLocation(parsing: "https://\(apiHost)/owner/skills", customKind: .github)
        MockGitHostURLProtocol.stub(
            "https://\(apiHost)/api/v3/repos/owner/skills/zipball/main",
            status: 302,
            headers: ["Location": "https://\(downloadHost)/owner/skills/zip/main"]
        )
        MockGitHostURLProtocol.stub("https://\(downloadHost)/owner/skills/zip/main", body: archive)
        let sut = makeSUT()

        // When
        let result = try await sut.downloadArchive(of: location, ref: "main", accessToken: "token-12345")

        // Then
        XCTAssertEqual(result, GitRepositoryArchive(data: archive, ref: "main"))
        let apiRequest = MockGitHostURLProtocol.recordedRequests(host: apiHost).first
        XCTAssertEqual(apiRequest?.headers["Authorization"], "Bearer token-12345")
        XCTAssertEqual(apiRequest?.headers["X-GitHub-Api-Version"], "2022-11-28")
        let downloadRequest = MockGitHostURLProtocol.recordedRequests(host: downloadHost).first
        XCTAssertNotNil(downloadRequest)
        XCTAssertNil(downloadRequest?.headers["Authorization"])
    }

    func test_downloadArchive_giteaWithoutRef_readsTheDefaultBranchFirst() async throws {
        // Given
        let host = uniqueHost("gitea")
        let location = try GitRepositoryLocation(parsing: "\(host)/owner/skills", customKind: .gitea)
        MockGitHostURLProtocol.stub(
            "https://\(host)/api/v1/repos/owner/skills",
            body: Data(#"{"default_branch": "trunk", "name": "skills"}"#.utf8)
        )
        MockGitHostURLProtocol.stub("https://\(host)/api/v1/repos/owner/skills/archive/trunk.zip", body: archive)
        let sut = makeSUT()

        // When
        let result = try await sut.downloadArchive(of: location, ref: nil, accessToken: "token-12345")

        // Then
        XCTAssertEqual(result, GitRepositoryArchive(data: archive, ref: "trunk"))
        let requests = MockGitHostURLProtocol.recordedRequests(host: host)
        XCTAssertEqual(requests.map(\.url.path), [
            "/api/v1/repos/owner/skills",
            "/api/v1/repos/owner/skills/archive/trunk.zip"
        ])
        XCTAssertEqual(requests.map { $0.headers["Authorization"] }, ["token token-12345", "token token-12345"])
    }

    func test_downloadArchive_errorStatuses_mapToReadableErrors() async throws {
        // Given
        let host = uniqueHost("gitlab")
        let location = try GitRepositoryLocation(parsing: "https://\(host)/team/skills", customKind: .gitlab)
        let sut = makeSUT()
        let url = "https://\(host)/api/v4/projects/team%2Fskills/repository/archive.zip?sha="
        let cases = [
            StatusCase(ref: "missing", status: 404, token: nil, error: .notFound),
            StatusCase(ref: "private", status: 401, token: nil, error: .accessDenied),
            StatusCase(ref: "revoked", status: 403, token: "token-12345", error: .tokenRejected),
            StatusCase(ref: "busy", status: 429, token: nil, error: .rateLimited),
            StatusCase(ref: "broken", status: 500, token: nil, error: .unexpectedStatus(500))
        ]
        for testCase in cases {
            MockGitHostURLProtocol.stub(url + testCase.ref, status: testCase.status)
        }

        for testCase in cases {
            // When
            do {
                _ = try await sut.downloadArchive(of: location, ref: testCase.ref, accessToken: testCase.token)
                XCTFail("Expected \(testCase.error) for \(testCase.ref)")
            } catch {
                // Then
                XCTAssertEqual(error as? GitRepositoryDownloadError, testCase.error, testCase.ref)
            }
        }
        let requests = MockGitHostURLProtocol.recordedRequests(host: host)
        XCTAssertEqual(requests.compactMap { $0.headers["PRIVATE-TOKEN"] }, ["token-12345"])
    }

    func test_redirect_otherOrigin_dropsCredentialHeaders() throws {
        // Given
        let source = try XCTUnwrap(URL(string: "https://api.github.com/repos/o/r/zipball"))
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://codeload.github.com/o/r/zip/main")))
        request.setValue("Bearer token-12345", forHTTPHeaderField: "Authorization")
        request.setValue("token-12345", forHTTPHeaderField: "PRIVATE-TOKEN")
        request.setValue("application/zip", forHTTPHeaderField: "Accept")

        // When
        let redirected = GitArchiveRedirectDelegate.redirect(request, from: source)

        // Then
        XCTAssertNil(redirected?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(redirected?.value(forHTTPHeaderField: "PRIVATE-TOKEN"))
        XCTAssertEqual(redirected?.value(forHTTPHeaderField: "Accept"), "application/zip")
    }

    func test_redirect_sameOriginKeepsTheTokenAndPlainHTTPIsRefused() throws {
        // Given
        let source = try XCTUnwrap(URL(string: "https://git.example.com/api/v1/repos/o/r/archive/main.zip"))
        var sameOrigin = URLRequest(url: try XCTUnwrap(URL(string: "https://git.example.com/o/r/archive/main.zip")))
        sameOrigin.setValue("token token-12345", forHTTPHeaderField: "Authorization")
        let plainHTTP = URLRequest(url: try XCTUnwrap(URL(string: "http://git.example.com/o/r/archive/main.zip")))

        // Then
        XCTAssertEqual(
            GitArchiveRedirectDelegate.redirect(sameOrigin, from: source)?.value(forHTTPHeaderField: "Authorization"),
            "token token-12345"
        )
        XCTAssertNil(GitArchiveRedirectDelegate.redirect(plainHTTP, from: source))
    }

    // MARK: - Helpers

    private struct StatusCase {
        let ref: String
        let status: Int
        let token: String?
        let error: GitRepositoryDownloadError
    }

    private func makeSUT() -> GitRepositoryArchiveRepository {
        let session = MockGitHostURLProtocol.makeSession()
        addTeardownBlock { session.invalidateAndCancel() }
        return GitRepositoryArchiveRepository(session: session)
    }

    private func uniqueHost(_ name: String) -> String {
        let host = "\(name)-\(UUID().uuidString.prefix(8).lowercased()).example.invalid"
        addTeardownBlock { MockGitHostURLProtocol.removeStubs(host: host) }
        return host
    }
}
