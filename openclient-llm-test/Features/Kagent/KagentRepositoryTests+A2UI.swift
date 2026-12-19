//
//  KagentRepositoryTests+A2UI.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// The A2UI renderer capabilities on the messages `ConnectKagentRepository` sends.
@MainActor
final class KagentRepositoryA2UITests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "token")

    // MARK: - Tests

    func test_streamTurn_namesTheExtensionAndCarriesTheRendererCapabilities() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [KagentTurnFixtures.statusUpdate(.completed)])
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(
            sessionID: "s-1", agentID: "kagent/coder", text: "Show me the dashboard", messageID: "m-1"
        )
        for await _ in turn.events {}

        // Then
        let sent = try sentMessage(http)
        XCTAssertEqual(sent.extensions, [KagentTurnEventMapper.a2uiExtensionURI])
        XCTAssertEqual(sent.metadata, Self.rendererMetadata)
        XCTAssertEqual(sent.parts.map(\.text), ["Show me the dashboard"])
    }

    func test_answerQuestion_carriesTheRendererCapabilitiesBesideTheAnswer() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [KagentTurnFixtures.statusUpdate(.completed)])
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.answerQuestion(
            sessionID: KagentTurnFixtures.sessionID,
            agentID: KagentTurnFixtures.agentID,
            request: KagentTurnFixtures.request,
            answers: [.answered(["green"]), .skipped]
        )
        for await _ in turn.events {}

        // Then: the answer keeps its own extension and payload, and offers A2UI for the turn it resumes.
        let sent = try sentMessage(http)
        XCTAssertEqual(sent.extensions, [
            KagentTurnEventMapper.humanInputExtensionURI, KagentTurnEventMapper.a2uiExtensionURI
        ])
        XCTAssertNotNil(sent.metadata.fields[KagentTurnEventMapper.humanInputExtensionURI])
        XCTAssertEqual(
            sent.metadata.fields[KagentTurnEventMapper.a2uiRendererCapabilitiesKey],
            Self.rendererMetadata.fields[KagentTurnEventMapper.a2uiRendererCapabilitiesKey]
        )
    }

    // MARK: - Private

    private static var rendererMetadata: Google_Protobuf_Struct {
        KagentTurnEventMapper.a2uiRendererMetadata(catalogIDs: JackfieldCatalog.catalogIDs)
    }

    private func makeRepository(http: any HTTPClientInterface) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: try KagentAPIClient(
            serverURL: KagentTransportFixtures.serverURL,
            tokenProvider: provider,
            httpClient: http
        ))
    }

    private func sentMessage(_ http: KagentTurnTransportHTTPClient) throws -> Lf_A2a_V1_Message {
        let request = try Lf_A2a_V1_SendMessageRequest(serializedBytes: http.recordedFrames[0].dropFirst(5))
        return request.message
    }
}
