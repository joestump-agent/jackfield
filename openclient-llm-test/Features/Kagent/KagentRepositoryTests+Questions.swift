//
//  KagentRepositoryTests+Questions.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// Answering the questions of a parked turn through `ConnectKagentRepository`, and the A2A
/// extensions every A2A call activates.
@MainActor
final class KagentRepositoryQuestionTests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "access-1")
    private let extensions = ["https://kagent.dev/extensions/hitl/v1, https://kagent.dev/extensions/usage/v1"]

    // MARK: - Answering

    func test_answerQuestion_sendsTheAnswerToTheTaskThatAsked_andStreamsWhatFollows() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.askUserResult()], artifactID: "result"),
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.textPart("Green it is.")], artifactID: "reply"),
            KagentTurnFixtures.statusUpdate(.completed)
        ])
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.answerQuestion(
            sessionID: KagentTurnFixtures.sessionID,
            agentID: KagentTurnFixtures.agentID,
            request: KagentTurnFixtures.request,
            answers: [.answered(["green"]), .skipped]
        )
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }

        // Then: the answer is a message of the waiting task, under the extension.
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertTrue(request.url.path.hasSuffix("A2AService/SendStreamingMessage"))
        XCTAssertEqual(request.headers["a2a-extensions"], extensions)
        let sent = try Lf_A2a_V1_SendMessageRequest(serializedBytes: http.recordedFrames[0].dropFirst(5))
        XCTAssertEqual(sent.tenant, KagentTurnFixtures.agentID)
        XCTAssertEqual(sent.message.contextID, KagentTurnFixtures.sessionID)
        XCTAssertEqual(sent.message.taskID, KagentTurnFixtures.taskID)
        XCTAssertEqual(sent.message.role, .user)
        XCTAssertEqual(sent.message.extensions, [
            KagentTurnEventMapper.humanInputExtensionURI, KagentTurnEventMapper.a2uiExtensionURI
        ])
        XCTAssertEqual(sent.message.parts.map(\.text), ["green\nSkipped"])
        // The answer's payload rides beside the renderer capabilities every message carries.
        XCTAssertEqual(
            sent.message.metadata.fields[KagentTurnEventMapper.humanInputExtensionURI],
            KagentTurnEventMapper.answerMetadata(
                requestID: KagentTurnFixtures.requestID,
                answers: [["green"], [KagentQuestionAnswer.skippedAnswer]]
            ).fields[KagentTurnEventMapper.humanInputExtensionURI]
        )
        XCTAssertEqual(
            sent.message.metadata.fields[KagentTurnEventMapper.a2uiRendererCapabilitiesKey],
            KagentTurnEventMapper.a2uiRendererMetadata(catalogIDs: JackfieldCatalog.catalogIDs)
                .fields[KagentTurnEventMapper.a2uiRendererCapabilitiesKey]
        )
        XCTAssertEqual(events.last, .finished(.completed))
        XCTAssertTrue(events.contains(.textReplaced(id: "reply", text: "Green it is.")))
    }

    func test_answerQuestion_withoutAnAnswerForEveryQuestion_sendsNothing() async throws {
        // Given: kagent pairs answers with questions by position.
        let http = KagentTurnTransportHTTPClient()
        let repository = try makeRepository(http: http)

        // When / Then
        do {
            _ = try await repository.answerQuestion(
                sessionID: KagentTurnFixtures.sessionID,
                agentID: KagentTurnFixtures.agentID,
                request: KagentTurnFixtures.request,
                answers: [.answered(["green"])]
            )
            XCTFail("Expected the answer to be refused")
        } catch {
            XCTAssertEqual(error as? KagentError, .unknown(code: .invalidArgument))
        }
        XCTAssertTrue(http.recordedRequests.isEmpty)
    }

    // MARK: - Extensions

    func test_everyA2ACall_activatesTheExtensionsTheClientReads() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [KagentTurnFixtures.statusUpdate(.completed)])
        http.answering("A2AService/CancelTask", with: [
            MockKagentHTTPClient.grpcWebOK(KagentTurnFixtures.task(state: .canceled))
        ])
        http.answering("A2AService/ListTasks", with: [MockKagentHTTPClient.grpcWebOK(Lf_A2a_V1_ListTasksResponse())])
        let repository = try makeRepository(http: http)

        // When
        let turn = try await repository.streamTurn(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            text: "Hello", messageID: KagentTurnFixtures.messageID
        )
        for await _ in turn.events {}
        try await repository.cancelTurn(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            taskID: KagentTurnFixtures.taskID
        )
        _ = try await repository.loadTranscript(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID
        )

        // Then: a turn sent without the human-in-the-loop extension parks with no request to answer.
        XCTAssertEqual(http.recordedRequests.count, 3)
        for request in http.recordedRequests {
            XCTAssertEqual(request.headers["a2a-version"], ["1.0"], request.url.path)
            XCTAssertEqual(request.headers["a2a-extensions"], extensions, request.url.path)
        }
    }

    // MARK: - Private

    private func makeRepository(http: any HTTPClientInterface) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: try KagentAPIClient(
            serverURL: KagentTransportFixtures.serverURL,
            tokenProvider: provider,
            httpClient: http
        ))
    }
}
