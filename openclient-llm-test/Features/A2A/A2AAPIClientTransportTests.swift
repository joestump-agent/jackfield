//
//  A2AAPIClientTransportTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AAPIClientTransportTests: XCTestCase {
    private var transport: MockA2ATransport!
    private var client: A2AAPIClient!

    override func setUp() async throws {
        transport = MockA2ATransport()
        client = A2AAPIClient(endpoint: A2AFixtures.endpoint, tenant: A2AFixtures.tenant, transport: transport)
    }

    func test_agentCard_usesInjectedTransport() async throws {
        // Given
        let cardURL = try A2AServerAddress.cardURL(from: "https://agent.example.com")
        transport.respond(to: "GET", with: .json(body: A2AFixtures.specificationCard))

        // When
        let card = try await client.agentCard(at: cardURL)

        // Then
        XCTAssertEqual(card.name, "GeoSpatial Route Planner Agent")
        XCTAssertEqual(transport.requests(forPath: "/.well-known/agent-card.json").count, 1)
    }

    func test_sendMessage_usesInjectedTransport() async throws {
        // Given
        transport.respond(to: "SendMessage", with: .json(body: A2AFixtures.result(A2AFixtures.messageResult)))
        let request = A2AWire.SendParameters(
            tenant: nil,
            message: A2AWire.Message(A2AMessage(messageID: "m1", contextID: "c1", text: "Hello")),
            configuration: nil,
            metadata: nil
        )

        // When
        _ = try await client.sendMessage(request)

        // Then
        XCTAssertEqual(transport.requests(for: "SendMessage").count, 1)
    }

    func test_sendStreamingMessage_usesInjectedTransport() async throws {
        // Given
        transport.respond(
            to: "SendStreamingMessage", with: .stream(events: A2AFixtures.streamFrames.map(A2AFixtures.result))
        )
        let request = A2AWire.SendParameters(
            tenant: nil,
            message: A2AWire.Message(A2AMessage(messageID: "m1", contextID: "c1", text: "Hello")),
            configuration: nil,
            metadata: nil
        )

        // When
        let stream = try await client.sendStreamingMessage(request)
        var count = 0
        for await item in stream.events {
            if case .result = item { count += 1 }
        }

        // Then
        XCTAssertEqual(count, A2AFixtures.streamFrames.count)
        XCTAssertEqual(transport.requests(for: "SendStreamingMessage").count, 1)
    }
}
