//
//  A2AAgentCardTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AAgentCardTests: XCTestCase {
    // MARK: - Tests — Decoding

    func test_decode_specificationSampleCard_readsEveryField() throws {
        // When
        let card = try A2AAgentCard.decode(Data(A2AFixtures.specificationCard.utf8))

        // Then
        XCTAssertEqual(card.name, "GeoSpatial Route Planner Agent")
        XCTAssertEqual(card.version, "1.2.0")
        XCTAssertEqual(card.supportedInterfaces.count, 3)
        XCTAssertEqual(
            card.capabilities,
            A2AAgentCapabilities(streaming: true, pushNotifications: true, extendedAgentCard: true)
        )
        XCTAssertEqual(card.defaultInputModes, ["application/json", "text/plain"])
        XCTAssertEqual(card.defaultOutputModes, ["application/json", "image/png"])
        XCTAssertEqual(card.skills.map(\.id), ["route-optimizer-traffic"])
        XCTAssertEqual(card.iconURL?.absoluteString, "https://georoute-agent.example.com/icon.png")
        XCTAssertEqual(
            card.documentationURL?.absoluteString,
            "https://docs.examplegeoservices.com/georoute-agent/api"
        )
        XCTAssertEqual(
            card.securitySchemes["google"],
            .openIDConnect(
                description: "",
                openIDConnectURL: "https://accounts.google.com/.well-known/openid-configuration"
            )
        )
        // The specification's sample writes `security`; its field table names `securityRequirements`.
        XCTAssertEqual(
            card.securityRequirements,
            [A2ASecurityRequirement(scheme: "google", scopes: ["openid", "profile", "email"])]
        )
    }

    func test_decode_cardWithSecurityRequirementsField_readsIt() throws {
        // When
        let card = try A2AAgentCard.decode(Data(A2AFixtures.bareCard.utf8))

        // Then
        XCTAssertEqual(
            card.securityRequirements,
            [A2ASecurityRequirement(scheme: "bearer", scopes: [])]
        )
    }

    func test_decode_everySecuritySchemeKind_readsItsFields() throws {
        // When
        let card = try A2AAgentCard.decode(Data(A2AFixtures.bareCard.utf8))

        // Then
        XCTAssertEqual(
            card.securitySchemes["key"],
            .apiKey(description: "A key", location: "header", name: "X-Api-Key")
        )
        XCTAssertEqual(card.securitySchemes["bearer"], .http(description: "", scheme: "bearer", bearerFormat: "JWT"))
        XCTAssertEqual(
            card.securitySchemes["oauth"],
            .oauth2(description: "", metadataURL: "https://example.com/.well-known/oauth-authorization-server")
        )
        XCTAssertEqual(card.securitySchemes["mtls"], .mutualTLS(description: "A client certificate"))
    }

    func test_decode_unknownSecurityScheme_fails() {
        // Then
        XCTAssertThrowsError(try A2AAgentCard.decode(Data(A2AFixtures.cardWithUnknownSecurityScheme.utf8)))
    }

    func test_decode_absentOptionalFields_readAsEmpty() throws {
        // When
        let card = try A2AAgentCard.decode(Data(A2AFixtures.bareCard.utf8))

        // Then
        XCTAssertEqual(card.capabilities, A2AAgentCapabilities(streaming: false))
        XCTAssertEqual(card.capabilities.extensions, [])
        XCTAssertNil(card.iconURL)
        XCTAssertNil(card.documentationURL)
    }

    func test_decode_capabilityExtensions_readsRequiredFlag() throws {
        // Given
        let json = """
            {
              "name": "Agent", "description": "Uses extensions", "version": "1.0.0",
              "supportedInterfaces": [], "defaultInputModes": [], "defaultOutputModes": [], "skills": [],
              "capabilities": {
                "extensions": [
                  {"uri": "https://example.com/extensions/geolocation/v1", "required": true},
                  {"uri": "https://standards.org/extensions/citations/v1", "description": "Citations"}
                ]
              }
            }
            """

        // When
        let card = try A2AAgentCard.decode(Data(json.utf8))

        // Then
        XCTAssertEqual(card.capabilities.extensions, [
            A2AAgentExtension(uri: "https://example.com/extensions/geolocation/v1", description: "", isRequired: true),
            A2AAgentExtension(
                uri: "https://standards.org/extensions/citations/v1", description: "Citations", isRequired: false
            )
        ])
    }

    func test_decode_bodyThatIsNotACard_throws() {
        // Given
        let body = #"{"jsonrpc": "2.0", "error": {"code": -32601, "message": "Method not found"}}"#

        // Then
        XCTAssertThrowsError(try A2AAgentCard.decode(Data(body.utf8)))
    }

    // MARK: - Tests — Interface selection

    func test_interface_sampleCard_returnsFirstJSONRPCEntryInPreferenceOrder() throws {
        // Given
        let card = try A2AAgentCard.decode(Data(A2AFixtures.specificationCard.utf8))

        // When
        let entry = try XCTUnwrap(card.interface())

        // Then
        XCTAssertEqual(entry.url, "https://georoute-agent.example.com/a2a/v1")
        XCTAssertEqual(entry.protocolBinding, "JSONRPC")
        XCTAssertEqual(entry.tenant, "")
        XCTAssertEqual(entry.protocolVersion, "1.0")
    }

    func test_interface_bindingNameComparedWithoutCase_isAccepted() throws {
        // Given
        let card = try A2AAgentCard.decode(Data(A2AFixtures.bareCard.utf8))

        // When
        let entry = try XCTUnwrap(card.interface())

        // Then
        XCTAssertEqual(entry.url, "https://bare.example.com/a2a")
        XCTAssertEqual(entry.tenant, "acme")
    }

    func test_interface_otherProtocolVersion_isSkipped() throws {
        // Given
        let json = """
            {
              "name": "Agent", "description": "Speaks other versions", "version": "1.0.0",
              "supportedInterfaces": [
                {"url": "https://legacy.example.com/a2a", "protocolBinding": "JSONRPC", "protocolVersion": "0.3"},
                {"url": "https://newer.example.com/a2a", "protocolBinding": "JSONRPC", "protocolVersion": "1.1"}
              ],
              "capabilities": {}, "defaultInputModes": [], "defaultOutputModes": [], "skills": []
            }
            """
        let card = try A2AAgentCard.decode(Data(json.utf8))

        // Then
        XCTAssertNil(card.interface())
    }

    func test_interface_earlierJSONRPCEntryWinsOverALaterOne() throws {
        // Given
        let json = """
            {
              "name": "Agent", "description": "Two JSON-RPC interfaces", "version": "1.0.0",
              "supportedInterfaces": [
                {"url": "https://grpc.example.com/a2a", "protocolBinding": "GRPC", "protocolVersion": "1.0"},
                {"url": "https://first.example.com/a2a", "protocolBinding": "JSONRPC", "protocolVersion": "1.0"},
                {"url": "https://second.example.com/a2a", "protocolBinding": "JSONRPC", "protocolVersion": "1.0"}
              ],
              "capabilities": {}, "defaultInputModes": [], "defaultOutputModes": [], "skills": []
            }
            """
        let card = try A2AAgentCard.decode(Data(json.utf8))

        // When
        let entry = try XCTUnwrap(card.interface())

        // Then
        XCTAssertEqual(entry.url, "https://first.example.com/a2a")
    }

    func test_interface_cardWithoutSupportedBinding_returnsNil() throws {
        // Given
        let card = try A2AAgentCard.decode(Data(A2AFixtures.grpcOnlyCard.utf8))

        // Then
        XCTAssertNil(card.interface())
    }

    // MARK: - Tests — Endpoint

    func test_selectEndpoint_usesTheInterfacesURLTenantAndStreams() throws {
        // Given
        let card = try A2AAgentCard.decode(Data(A2AFixtures.bareCard.utf8))

        // When
        let endpoint = try A2AAgentEndpoint.select(from: card)

        // Then
        XCTAssertEqual(endpoint.url.absoluteString, "https://bare.example.com/a2a")
        XCTAssertEqual(endpoint.tenant, "acme")
        XCTAssertFalse(endpoint.supportsStreaming)
    }

    func test_selectEndpoint_cardThatStreams_setsSupportsStreaming() throws {
        // Given
        let card = try A2AAgentCard.decode(Data(A2AFixtures.specificationCard.utf8))

        // When
        let endpoint = try A2AAgentEndpoint.select(from: card)

        // Then
        XCTAssertTrue(endpoint.supportsStreaming)
        XCTAssertEqual(endpoint.tenant, "")
    }

    func test_selectEndpoint_noSupportedInterface_throwsUnsupportedInterface() throws {
        // Given
        let card = try A2AAgentCard.decode(Data(A2AFixtures.grpcOnlyCard.utf8))

        // Then
        XCTAssertThrowsError(try A2AAgentEndpoint.select(from: card)) { error in
            XCTAssertEqual(error as? A2AError, .unsupportedInterface)
        }
    }

    func test_selectEndpoint_interfaceURLThatCannotBeUsed_throwsInvalidURL() throws {
        // Given
        let addresses = ["", "ftp://agent.example.com/a2a", "https:///", "agent.example.com"]
        for address in addresses {
            let json = """
                {
                  "name": "Agent", "description": "A bad address", "version": "1.0.0",
                  "supportedInterfaces": [
                    {"url": "\(address)", "protocolBinding": "JSONRPC", "protocolVersion": "1.0"}
                  ],
                  "capabilities": {}, "defaultInputModes": [], "defaultOutputModes": [], "skills": []
                }
                """
            let card = try A2AAgentCard.decode(Data(json.utf8))

            // Then
            XCTAssertThrowsError(try A2AAgentEndpoint.select(from: card), "\"\(address)\"") { error in
                XCTAssertEqual(error as? A2AError, .invalidURL)
            }
        }
    }

    // MARK: - Tests — Card address

    func test_cardURL_serverAddress_usesWellKnownPathAtItsRoot() throws {
        // When
        let plain = try A2AServerAddress.cardURL(from: "https://agent.example.com")
        let withPath = try A2AServerAddress.cardURL(from: " https://agent.example.com/a2a/v1/ ")
        let local = try A2AServerAddress.cardURL(from: "http://localhost:8080")

        // Then
        XCTAssertEqual(plain.absoluteString, "https://agent.example.com/.well-known/agent-card.json")
        XCTAssertEqual(withPath.absoluteString, "https://agent.example.com/.well-known/agent-card.json")
        XCTAssertEqual(local.absoluteString, "http://localhost:8080/.well-known/agent-card.json")
    }

    func test_cardURL_cardAddress_isKeptAsItIs() throws {
        // When
        let card = try A2AServerAddress.cardURL(from: "https://example.com/agents/7/Agent-Card.JSON?x=1")

        // Then
        XCTAssertEqual(card.absoluteString, "https://example.com/agents/7/Agent-Card.JSON?x=1")
    }

    func test_cardURL_invalidAddresses_throwInvalidURL() {
        // Given
        let addresses = [
            "", "   ", "agent.example.com", "ftp://agent.example.com", "https://",
            "https://user:secret@agent.example.com", "https://user@agent.example.com/a b"
        ]

        // Then
        for address in addresses {
            XCTAssertThrowsError(try A2AServerAddress.cardURL(from: address), "\"\(address)\"") { error in
                XCTAssertEqual(error as? A2AError, .invalidURL)
            }
        }
    }
}
