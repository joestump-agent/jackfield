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
}
