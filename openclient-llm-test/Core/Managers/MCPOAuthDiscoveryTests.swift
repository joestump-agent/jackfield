//
//  MCPOAuthDiscoveryTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MCPOAuthDiscoveryTests: XCTestCase {
    // MARK: - Metadata discovery

    func test_discoverEndpoints_oauthOnlyMetadata_doesNotRequireOpenIDFields() async throws {
        // Given
        let sut = makeSUT(routes: [
            "/.well-known/oauth-authorization-server": .json(Self.metadata(host: "plain.test"))
        ])

        // When
        let endpoints = try await sut.discoverEndpoints(serverURL: url("https://plain.test/mcp"))

        // Then
        XCTAssertEqual(endpoints.authorizationEndpoint.absoluteString, "https://plain.test/authorize")
        XCTAssertEqual(endpoints.tokenEndpoint.absoluteString, "https://plain.test/token")
        XCTAssertEqual(endpoints.registrationEndpoint?.absoluteString, "https://plain.test/register")
    }

    func test_discoverEndpoints_challengeResourceMetadata_usesAnnouncedAuthorizationServer() async throws {
        // Given
        let challenge = #"Bearer resource_metadata="https://api.test/custom-metadata", scope="read""#
        let sut = makeSUT(routes: [
            "/mcp": OAuthFixtureResponse(status: 401, headers: ["WWW-Authenticate": challenge]),
            "/custom-metadata": .json(#"{"authorization_servers":["https://auth.test/tenant"]}"#),
            "/.well-known/oauth-authorization-server/tenant": .json(Self.metadata(host: "auth.test"))
        ])

        // When
        let endpoints = try await sut.discoverEndpoints(serverURL: url("https://api.test/mcp"))

        // Then
        XCTAssertEqual(endpoints.tokenEndpoint.absoluteString, "https://auth.test/token")
    }

    func test_discoverEndpoints_withoutChallenge_usesWellKnownResourceMetadata() async throws {
        // Given
        let sut = makeSUT(routes: [
            "/.well-known/oauth-protected-resource/mcp": .json(#"{"authorization_servers":["https://auth.test"]}"#),
            "/.well-known/oauth-authorization-server": .json(Self.metadata(host: "auth.test"))
        ])

        // When
        let endpoints = try await sut.discoverEndpoints(serverURL: url("https://api.test/mcp"))

        // Then
        XCTAssertEqual(endpoints.tokenEndpoint.absoluteString, "https://auth.test/token")
    }

    func test_discoverEndpoints_nonWebAuthorizationEndpoint_throwsDiscoveryFailed() async {
        // Given
        let sut = makeSUT(routes: [
            "/.well-known/oauth-authorization-server": .json(
                #"{"authorization_endpoint":"file:///etc/hosts","token_endpoint":"https://plain.test/token"}"#
            )
        ])

        // When
        do {
            _ = try await sut.discoverEndpoints(serverURL: url("https://plain.test/mcp"))
            XCTFail("Expected discovery to fail")
        } catch {
            // Then
            XCTAssertEqual(error as? MCPOAuthError, .discoveryFailed)
        }
    }

    // MARK: - Challenge parsing

    func test_resourceMetadataURL_parsesParameterInAnyPosition() {
        let expected = "https://api.test/.well-known/oauth-protected-resource"
        let challenges = [
            "Bearer resource_metadata=\"\(expected)\"",
            "Bearer realm=\"OAuth\", resource_metadata=\"\(expected)\", scope=\"read write\"",
            "Bearer resource_metadata=\(expected), error=\"invalid_token\""
        ]

        for challenge in challenges {
            XCTAssertEqual(
                MCPOAuthDiscovery.resourceMetadataURL(fromChallenge: challenge)?.absoluteString, expected, challenge
            )
        }
        XCTAssertNil(MCPOAuthDiscovery.resourceMetadataURL(fromChallenge: "Bearer realm=\"OAuth\""))
    }

    // MARK: - Helpers

    private func makeSUT(routes: [String: OAuthFixtureResponse]) -> MCPOAuthDiscovery {
        OAuthFixtureURLProtocol.routes.replace(with: routes)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OAuthFixtureURLProtocol.self]
        return MCPOAuthDiscovery(session: URLSession(configuration: configuration))
    }

    private func url(_ value: String) throws -> URL {
        try XCTUnwrap(URL(string: value))
    }

    private static func metadata(host: String) -> String {
        """
        {"issuer":"https://\(host)","authorization_endpoint":"https://\(host)/authorize",\
        "token_endpoint":"https://\(host)/token","registration_endpoint":"https://\(host)/register",\
        "response_types_supported":["code"],"code_challenge_methods_supported":["S256"]}
        """
    }
}

// MARK: - Fixtures

private nonisolated struct OAuthFixtureResponse: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var body = ""

    static func json(_ body: String) -> OAuthFixtureResponse {
        OAuthFixtureResponse(headers: ["Content-Type": "application/json"], body: body)
    }
}

// Safety: every access to `routes` is guarded by the lock.
private nonisolated final class OAuthFixtureRoutes: @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [String: OAuthFixtureResponse] = [:]

    func replace(with newRoutes: [String: OAuthFixtureResponse]) {
        lock.withLock { routes = newRoutes }
    }

    func response(for path: String) -> OAuthFixtureResponse {
        lock.withLock { routes[path] ?? OAuthFixtureResponse(status: 404) }
    }
}

private nonisolated final class OAuthFixtureURLProtocol: URLProtocol {
    static let routes = OAuthFixtureRoutes()

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let fixture = Self.routes.response(for: url.path)
        guard let response = HTTPURLResponse(
            url: url, statusCode: fixture.status, httpVersion: "HTTP/1.1", headerFields: fixture.headers
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(fixture.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
