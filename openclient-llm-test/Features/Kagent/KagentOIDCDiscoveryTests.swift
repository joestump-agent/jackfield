//
//  KagentOIDCDiscoveryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentOIDCDiscoveryTests: XCTestCase {
    // MARK: - Properties

    private var session: URLSession!
    private static let issuer = url("https://id.example.com")
    private static let documentURL = "https://id.example.com/.well-known/openid-configuration"

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubOIDCURLProtocol.self] + (configuration.protocolClasses ?? [])
        session = URLSession(configuration: configuration)
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        session = nil
        StubOIDCURLProtocol.responses = [:]
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_metadataURLs_appendsOpenIDConfigurationAndTriesRFC8414() throws {
        // Given
        let issuer = try XCTUnwrap(URL(string: "https://id.example.com/tenant"))

        // When
        let urls = KagentOIDCDiscovery.metadataURLs(issuer: issuer).map(\.absoluteString)

        // Then
        XCTAssertEqual(urls, [
            "https://id.example.com/tenant/.well-known/openid-configuration",
            "https://id.example.com/.well-known/oauth-authorization-server/tenant"
        ])
    }

    func test_discoverConfiguration_documentAtIssuer_returnsEndpoints() async throws {
        // Given
        StubOIDCURLProtocol.responses[Self.documentURL] = (200, Self.document)
        let sut = KagentOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(issuer: Self.issuer)

        // Then
        XCTAssertEqual(configuration, KagentOIDCConfiguration(
            issuer: Self.issuer,
            authorizationEndpoint: Self.url("https://id.example.com/authorize"),
            tokenEndpoint: Self.url("https://id.example.com/api/oidc/token"),
            revocationEndpoint: Self.url("https://id.example.com/api/oidc/revoke")
        ))
    }

    func test_discoverConfiguration_missingDocument_throwsDiscoveryFailed() async {
        // Given
        StubOIDCURLProtocol.responses[Self.documentURL] = (404, "")
        let sut = KagentOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(issuer: Self.issuer)
            XCTFail("Expected discovery to fail")
        } catch {
            XCTAssertEqual(error as? KagentAuthError, .discoveryFailed)
        }
    }

    func test_discoverConfiguration_offline_keepsTransportError() async {
        // Given
        let sut = KagentOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(issuer: Self.issuer)
            XCTFail("Expected discovery to fail")
        } catch {
            XCTAssertTrue(error is URLError)
        }
    }

    func test_discoverConfiguration_untrustedEndpoints_throwsDiscoveryFailed() async {
        // Given
        StubOIDCURLProtocol.responses[Self.documentURL] = (
            200,
            #"{"issuer":"https://id.example.com","authorization_endpoint":"javascript:alert(1)","#
                + #""token_endpoint":"https://id.example.com/token"}"#
        )
        let sut = KagentOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(issuer: Self.issuer)
            XCTFail("Expected discovery to reject the document")
        } catch {
            XCTAssertEqual(error as? KagentAuthError, .discoveryFailed)
        }
    }

    func test_discoverConfiguration_documentIssuerDiffersFromRequested_throwsIssuerMismatch() async {
        // Given: a document served from the requested issuer that names another party's issuer.
        StubOIDCURLProtocol.responses[Self.documentURL] = (
            200,
            #"{"issuer":"https://other.example.com","authorization_endpoint":"https://other.example.com/authorize","#
                + #""token_endpoint":"https://other.example.com/token"}"#
        )
        let sut = KagentOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(issuer: Self.issuer)
            XCTFail("Expected discovery to reject the mismatched issuer")
        } catch {
            XCTAssertEqual(error as? KagentAuthError, .issuerMismatch)
        }
    }

    func test_discoverConfiguration_documentIssuerWithTrailingSlash_stillMatches() async throws {
        // Given: an issuer identifier whose trailing slash carries no meaning.
        StubOIDCURLProtocol.responses[Self.documentURL] = (
            200,
            #"{"issuer":"https://id.example.com/","authorization_endpoint":"https://id.example.com/authorize","#
                + #""token_endpoint":"https://id.example.com/token"}"#
        )
        let sut = KagentOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(issuer: Self.issuer)

        // Then
        XCTAssertEqual(configuration.authorizationEndpoint, Self.url("https://id.example.com/authorize"))
        XCTAssertEqual(configuration.tokenEndpoint, Self.url("https://id.example.com/token"))
    }

    func test_issuersMatch_differentIssuerIdentifiers_doesNotMatch() throws {
        // Given
        let requested = try XCTUnwrap(URL(string: "https://id.example.com"))
        let documented = try XCTUnwrap(URL(string: "https://other.example.com"))

        // When / Then
        XCTAssertFalse(KagentOIDCDiscovery.issuersMatch(requested, documented))
    }

    // MARK: - Private

    private static func url(_ value: String) -> URL {
        guard let url = URL(string: value) else { preconditionFailure("Invalid fixture URL \(value)") }
        return url
    }

    private static let document = """
        {"issuer":"https://id.example.com","authorization_endpoint":"https://id.example.com/authorize",\
        "token_endpoint":"https://id.example.com/api/oidc/token",\
        "revocation_endpoint":"https://id.example.com/api/oidc/revoke"}
        """
}

// MARK: - StubOIDCURLProtocol

/// Answers discovery requests from a fixed URL table. The table is only written by the
/// `@MainActor` test class between requests.
private nonisolated final class StubOIDCURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [String: (Int, String)] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let (status, body) = Self.responses[url.absoluteString],
              let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
              ), let data = body.data(using: .utf8) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
