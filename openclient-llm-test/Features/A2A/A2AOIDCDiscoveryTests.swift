//
//  A2AOIDCDiscoveryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AOIDCDiscoveryTests: XCTestCase {
    private var session: URLSession!

    override func setUp() async throws {
        try await super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubOIDCDiscoveryURLProtocol.self] + (configuration.protocolClasses ?? [])
        session = URLSession(configuration: configuration)
        StubOIDCDiscoveryURLProtocol.responses = [:]
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        session = nil
        StubOIDCDiscoveryURLProtocol.responses = [:]
        try await super.tearDown()
    }

    // MARK: - Fetch as given

    func test_discoverConfiguration_fetchesTheCardURLAsGiven() async throws {
        // Given: the card's openIdConnectUrl is already the discovery document's URL, so a client
        // that appended the well-known path again would fetch a doubled path and find nothing.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200, Self.document
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(
            discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
        )

        // Then: the document's endpoints come back, and the issuer is the fetch prefix.
        XCTAssertEqual(configuration.issuer, try url("https://id.example.com"))
        XCTAssertEqual(configuration.authorizationEndpoint, try url("https://id.example.com/authorize"))
        XCTAssertEqual(configuration.tokenEndpoint, try url("https://id.example.com/token"))
        XCTAssertEqual(configuration.revocationEndpoint, try url("https://id.example.com/revoke"))
    }

    func test_discoverConfiguration_readsTheScopesTheProviderLists() async throws {
        let document = Self.document.replacingOccurrences(
            of: "{\"issuer\"", with: "{\"scopes_supported\":[\"openid\",\"groups\"],\"issuer\""
        )
        XCTAssertNotEqual(document, Self.document)
        let discoveryURL = try url("https://id.example.com/.well-known/openid-configuration")
        let sut = A2AOIDCDiscovery(session: session)

        StubOIDCDiscoveryURLProtocol.responses[discoveryURL.absoluteString] = (200, document)
        let listed = try await sut.discoverConfiguration(discoveryURL: discoveryURL)
        StubOIDCDiscoveryURLProtocol.responses[discoveryURL.absoluteString] = (200, Self.document)
        let unlisted = try await sut.discoverConfiguration(discoveryURL: discoveryURL)

        XCTAssertEqual(listed.scopesSupported, ["openid", "groups"])
        XCTAssertEqual(unlisted.scopesSupported, [])
    }

    // MARK: - OpenID Connect Discovery §4.3

    func test_discoverConfiguration_documentIssuerIsTheFetchPrefix() async throws {
        // Given: §4.3 requires the document's issuer to be identical to the issuer URL used as the
        // prefix to /.well-known/openid-configuration to retrieve it.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200, Self.document
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(
            discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
        )

        // Then
        XCTAssertEqual(configuration.issuer.absoluteString, "https://id.example.com")
    }

    func test_discoverConfiguration_issuerMismatch_throwsInvalidResponse() async {
        // Given: a document served for one issuer that names another party's issuer.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"https://other.example.com","authorization_endpoint":"https://other.example.com/authorize",\
            "token_endpoint":"https://other.example.com/token"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(
                discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
            )
            XCTFail("Expected the mismatched issuer to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .invalidResponse)
        }
    }

    func test_discoverConfiguration_issuerWithTrailingSlash_stillMatches() async throws {
        // Given: an issuer identifier whose trailing slash carries no meaning.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"https://id.example.com/","authorization_endpoint":"https://id.example.com/authorize",\
            "token_endpoint":"https://id.example.com/token"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(
            discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
        )

        // Then
        XCTAssertEqual(configuration.authorizationEndpoint, try url("https://id.example.com/authorize"))
        XCTAssertEqual(configuration.tokenEndpoint, try url("https://id.example.com/token"))
    }

    // MARK: - Endpoint scheme checks

    func test_discoverConfiguration_nonWebAuthorizationEndpoint_throwsInvalidResponse() async {
        // Given
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"https://id.example.com","authorization_endpoint":"javascript:alert(1)",\
            "token_endpoint":"https://id.example.com/token"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(
                discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
            )
            XCTFail("Expected the non-web endpoint to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .invalidResponse)
        }
    }

    func test_discoverConfiguration_httpDiscoveryURLOnRemoteHost_throwsInvalidURL() async {
        // Given: a card whose OpenID Connect URL is plain http on a remote host, so the tokens
        // would travel in clear text.
        StubOIDCDiscoveryURLProtocol.responses["http://id.example.com/.well-known/openid-configuration"] = (
            200, Self.document
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(
                discoveryURL: url("http://id.example.com/.well-known/openid-configuration")
            )
            XCTFail("Expected the plain-http discovery URL to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .invalidURL)
        }
    }

    func test_discoverConfiguration_httpDiscoveryURLOnLoopback_isAccepted() async throws {
        // Given: a local testing server on loopback over plain http.
        StubOIDCDiscoveryURLProtocol.responses["http://localhost:8080/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"http://localhost:8080","authorization_endpoint":"http://localhost:8080/authorize",\
            "token_endpoint":"http://localhost:8080/token",\
            "revocation_endpoint":"http://localhost:8080/revoke"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(
            discoveryURL: url("http://localhost:8080/.well-known/openid-configuration")
        )

        // Then
        XCTAssertEqual(configuration.issuer.absoluteString, "http://localhost:8080")
        XCTAssertEqual(configuration.tokenEndpoint.absoluteString, "http://localhost:8080/token")
        XCTAssertEqual(configuration.revocationEndpoint?.absoluteString, "http://localhost:8080/revoke")
    }

    func test_discoverConfiguration_httpTokenEndpointOnRemoteHost_throwsInvalidResponse() async {
        // Given: a document whose token endpoint is plain http on a remote host.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"https://id.example.com","authorization_endpoint":"https://id.example.com/authorize",\
            "token_endpoint":"http://id.example.com/token"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(
                discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
            )
            XCTFail("Expected the plain-http token endpoint to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .invalidResponse)
        }
    }

    func test_discoverConfiguration_httpRevocationEndpointOnRemoteHost_throwsInvalidResponse() async {
        // Given: a document whose revocation endpoint is plain http on a remote host.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"https://id.example.com","authorization_endpoint":"https://id.example.com/authorize",\
            "token_endpoint":"https://id.example.com/token",\
            "revocation_endpoint":"http://id.example.com/revoke"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(
                discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
            )
            XCTFail("Expected the plain-http revocation endpoint to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .invalidResponse)
        }
    }

    func test_discoverConfiguration_httpLoopbackEndpoints_areAccepted() async throws {
        // Given: a document served over https whose endpoints sit on loopback over plain http.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"https://id.example.com","authorization_endpoint":"http://127.0.0.1:9090/authorize",\
            "token_endpoint":"http://127.0.0.1:9090/token"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(
            discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
        )

        // Then
        XCTAssertEqual(configuration.authorizationEndpoint.absoluteString, "http://127.0.0.1:9090/authorize")
        XCTAssertEqual(configuration.tokenEndpoint.absoluteString, "http://127.0.0.1:9090/token")
    }

    func test_isSecureTransport_httpLoopbackHosts_areAccepted() throws {
        XCTAssertTrue(A2AOIDCDiscovery.isSecureTransport(try url("http://localhost/token")))
        XCTAssertTrue(A2AOIDCDiscovery.isSecureTransport(try url("http://localhost.:8080/token")))
        XCTAssertTrue(A2AOIDCDiscovery.isSecureTransport(try url("http://[::1]:8080/token")))
        XCTAssertTrue(A2AOIDCDiscovery.isSecureTransport(try url("http://127.0.0.1/token")))
        XCTAssertTrue(A2AOIDCDiscovery.isSecureTransport(try url("http://127.255.255.254:9090/token")))
    }

    func test_isSecureTransport_httpLookalikeHosts_areRejected() throws {
        // Given: hostnames that merely start with 127. but are not IPv4 loopback literals.
        XCTAssertFalse(A2AOIDCDiscovery.isSecureTransport(try url("http://127.evil.example/token")))
        XCTAssertFalse(A2AOIDCDiscovery.isSecureTransport(try url("http://127.0.0.1.evil.example/token")))
        XCTAssertFalse(A2AOIDCDiscovery.isSecureTransport(try url("http://id.example.com/token")))
    }

    func test_isSecureTransport_httpsIsAcceptedAnywhere() throws {
        XCTAssertTrue(A2AOIDCDiscovery.isSecureTransport(try url("https://id.example.com/token")))
    }

    func test_discoverConfiguration_httpLookalikeLoopbackEndpoint_throwsInvalidResponse() async {
        // Given: a document whose token endpoint sits on a hostname that merely starts with 127.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"https://id.example.com","authorization_endpoint":"https://id.example.com/authorize",\
            "token_endpoint":"http://127.evil.example/token"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(
                discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
            )
            XCTFail("Expected the lookalike hostname to be rejected")
        } catch {
            XCTAssertEqual(error as? A2AError, .invalidResponse)
        }
    }

    func test_discoverConfiguration_httpLoopbackIPv4DiscoveryURL_isAccepted() async throws {
        // Given: a discovery URL on the IPv4 loopback address.
        StubOIDCDiscoveryURLProtocol.responses["http://127.0.0.1:8080/.well-known/openid-configuration"] = (
            200,
            """
            {"issuer":"http://127.0.0.1:8080","authorization_endpoint":"http://127.0.0.1:8080/authorize",\
            "token_endpoint":"http://127.0.0.1:8080/token"}
            """
        )
        let sut = A2AOIDCDiscovery(session: session)

        // When
        let configuration = try await sut.discoverConfiguration(
            discoveryURL: url("http://127.0.0.1:8080/.well-known/openid-configuration")
        )

        // Then
        XCTAssertEqual(configuration.issuer.absoluteString, "http://127.0.0.1:8080")
        XCTAssertEqual(configuration.tokenEndpoint.absoluteString, "http://127.0.0.1:8080/token")
    }

    func test_discoverConfiguration_missingDocument_throwsAuthenticationRequired() async {
        // Given: a non-200 from the discovery URL.
        StubOIDCDiscoveryURLProtocol.responses["https://id.example.com/.well-known/openid-configuration"] = (404, "")
        let sut = A2AOIDCDiscovery(session: session)

        // When / Then
        do {
            _ = try await sut.discoverConfiguration(
                discoveryURL: url("https://id.example.com/.well-known/openid-configuration")
            )
            XCTFail("Expected discovery to fail")
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired)
        }
    }

    // MARK: - Issuer comparison normalization

    func test_urlsMatch_schemeAndHostCompareWithoutCase() throws {
        XCTAssertTrue(A2AOIDCDiscovery.urlsMatch(
            try url("https://ID.example.com"), try url("https://id.example.com")
        ))
        XCTAssertTrue(A2AOIDCDiscovery.urlsMatch(
            try url("HTTPS://id.example.com"), try url("https://id.example.com")
        ))
    }

    func test_urlsMatch_explicitDefaultPortMatches() throws {
        XCTAssertTrue(A2AOIDCDiscovery.urlsMatch(
            try url("https://id.example.com:443"), try url("https://id.example.com")
        ))
        XCTAssertTrue(A2AOIDCDiscovery.urlsMatch(
            try url("http://id.example.com:80"), try url("http://id.example.com")
        ))
        XCTAssertFalse(A2AOIDCDiscovery.urlsMatch(
            try url("https://id.example.com:8443"), try url("https://id.example.com")
        ))
    }

    func test_urlsMatch_oneTrailingSlashCarriesNoMeaning() throws {
        XCTAssertTrue(A2AOIDCDiscovery.urlsMatch(
            try url("https://id.example.com/"), try url("https://id.example.com")
        ))
        XCTAssertFalse(A2AOIDCDiscovery.urlsMatch(
            try url("https://id.example.com//"), try url("https://id.example.com")
        ))
    }

    func test_urlsMatch_pathCaseStaysSignificant() throws {
        XCTAssertFalse(A2AOIDCDiscovery.urlsMatch(
            try url("https://id.example.com/Tenant"), try url("https://id.example.com/tenant")
        ))
        XCTAssertTrue(A2AOIDCDiscovery.urlsMatch(
            try url("https://ID.example.com/Tenant"), try url("https://id.example.com/Tenant")
        ))
    }

    // MARK: - Helpers

    private func url(_ value: String) throws -> URL {
        try XCTUnwrap(URL(string: value))
    }

    private static let document = """
        {"issuer":"https://id.example.com","authorization_endpoint":"https://id.example.com/authorize",\
        "token_endpoint":"https://id.example.com/token",\
        "revocation_endpoint":"https://id.example.com/revoke"}
        """
}

// MARK: - StubOIDCDiscoveryURLProtocol

/// Answers discovery requests from a fixed URL table keyed by the full request URL.
private nonisolated final class StubOIDCDiscoveryURLProtocol: URLProtocol {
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
