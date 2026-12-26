//
//  A2AAuthenticatedTransportTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AAuthenticatedTransportTests: XCTestCase {
    func test_data_apiKeyAddsItsHeader() async throws {
        let base = MockA2ATransport(baseURL: URL(string: "https://agent.example.com")!)
        base.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: "https://agent.example.com",
            headerProvider: { A2ARequestHeader(name: "X-API-Key", value: "secret") }
        )
        var request = URLRequest(url: URL(string: "https://agent.example.com/.well-known/agent-card.json")!)
        request.httpMethod = "GET"

        _ = try await transport.data(for: request)

        XCTAssertEqual(base.requests.first?.header("X-API-Key"), "secret")
    }

    func test_data_bearerTokenAddsAuthorizationHeader() async throws {
        let base = MockA2ATransport(baseURL: URL(string: "https://agent.example.com")!)
        base.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: "https://agent.example.com",
            headerProvider: { A2ARequestHeader(name: "Authorization", value: "Bearer token") }
        )
        var request = URLRequest(url: URL(string: "https://agent.example.com/.well-known/agent-card.json")!)
        request.httpMethod = "GET"

        _ = try await transport.data(for: request)

        XCTAssertEqual(base.requests.first?.header("Authorization"), "Bearer token")
    }

    func test_data_apiKeyInQueryTravelsAsAQueryItem() async throws {
        let base = MockA2ATransport(baseURL: URL(string: "https://agent.example.com")!)
        base.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: "https://agent.example.com",
            headerProvider: { A2ARequestHeader(name: "key", value: "secret", location: .query) }
        )
        var request = URLRequest(url: URL(string: "https://agent.example.com/.well-known/agent-card.json")!)
        request.httpMethod = "GET"

        _ = try await transport.data(for: request)

        let sent = try XCTUnwrap(base.requests.first)
        XCTAssertEqual(sent.url.query, "key=secret")
        XCTAssertNil(sent.header("key"))
    }

    func test_data_apiKeyInCookieTravelsAsACookieHeader() async throws {
        let base = MockA2ATransport(baseURL: URL(string: "https://agent.example.com")!)
        base.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: "https://agent.example.com",
            headerProvider: { A2ARequestHeader(name: "session", value: "secret", location: .cookie) }
        )
        var request = URLRequest(url: URL(string: "https://agent.example.com/.well-known/agent-card.json")!)
        request.httpMethod = "GET"

        _ = try await transport.data(for: request)

        XCTAssertEqual(base.requests.first?.header("Cookie"), "session=secret")
    }

    func test_data_apiKeyWithPlus_travelsAsPercent2BInQuery() async throws {
        // Given: a key holding `+`, which a server reading the query as form-encoded reads as
        // a space.
        let base = MockA2ATransport(baseURL: URL(string: "https://agent.example.com")!)
        base.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: "https://agent.example.com",
            headerProvider: { A2ARequestHeader(name: "key", value: "sec+ret", location: .query) }
        )
        var request = URLRequest(url: URL(string: "https://agent.example.com/.well-known/agent-card.json")!)
        request.httpMethod = "GET"

        // When
        _ = try await transport.data(for: request)

        // Then
        let sent = try XCTUnwrap(base.requests.first)
        XCTAssertEqual(sent.url.query, "key=sec%2Bret")
    }

    func test_data_apiKeyInCookieWithSemicolon_encodesTheValue() async throws {
        // Given: a key holding `;`, which would end the cookie early if sent as is.
        let base = MockA2ATransport(baseURL: URL(string: "https://agent.example.com")!)
        base.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: "https://agent.example.com",
            headerProvider: { A2ARequestHeader(name: "session", value: "sec;ret", location: .cookie) }
        )
        var request = URLRequest(url: URL(string: "https://agent.example.com/.well-known/agent-card.json")!)
        request.httpMethod = "GET"

        // When
        _ = try await transport.data(for: request)

        // Then
        XCTAssertEqual(base.requests.first?.header("Cookie"), "session=sec%3Bret")
    }

    func test_data_crossOriginRequestIsRefused() async {
        let base = MockA2ATransport(baseURL: URL(string: "https://agent.example.com")!)
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: "https://agent.example.com",
            headerProvider: { A2ARequestHeader(name: "Authorization", value: "Bearer token") }
        )
        var request = URLRequest(url: URL(string: "https://other.example.com/rpc")!)
        request.httpMethod = "POST"

        do {
            _ = try await transport.data(for: request)
            XCTFail("Expected refusal")
        } catch let error as A2AError {
            XCTAssertEqual(error, .authenticationRequired)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func test_origin_defaultPortMatchesTheSameAuthority() {
        let withPort = URL(string: "HTTPS://AGENT.EXAMPLE.COM:443/rpc")!
        let withoutPort = URL(string: "https://agent.example.com/rpc")!

        XCTAssertEqual(
            A2AAgentOrigin.originString(from: withPort),
            A2AAgentOrigin.originString(from: withoutPort)
        )
    }

    func test_client_missingCredential_reachesTheCallerAsAuthenticationRequired() async {
        // Given: an agent the device holds no credential for, reached through the API client.
        let base = MockA2ATransport()
        let transport = A2AAuthenticatedTransport(
            base: base,
            origin: A2AAgentOrigin.originString(from: A2AFixtures.endpoint),
            headerProvider: { throw A2AError.authenticationRequired }
        )
        let client = A2AAPIClient(endpoint: A2AFixtures.endpoint, tenant: A2AFixtures.tenant, transport: transport)
        let request = A2AWire.SendParameters(
            tenant: nil,
            message: A2AWire.Message(A2AMessage(messageID: "m1", contextID: "c1", text: "Hello")),
            configuration: nil,
            metadata: nil
        )

        // When / Then
        do {
            _ = try await client.sendMessage(request)
            XCTFail("Expected the send to be refused")
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired)
        }
        XCTAssertTrue(base.requests.isEmpty)
    }
}
