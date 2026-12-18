//
//  KagentRepositoryTests+Turn.swift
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

/// The A2A-to-event mapping, the server-side cancel, and the transcript of a session, through
/// `ConnectKagentRepository` and the real `ProtocolClient` over a double.
@MainActor
final class KagentRepositoryTurnTests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "access-1")
    private let a2aPath = "/api/lf.a2a.v1.A2AService/"

    // MARK: - Event mapping

    func test_streamTurn_recordedTokenTrace_yieldsAppendDeltasAndTheFinalText() async throws {
        // Given: the frames the controller sent for "Say exactly: alpha beta gamma".
        let http = KagentTurnTransportHTTPClient(responses: Self.tokenTrace())
        let repository = try makeRepository(http: http)

        // When
        let events = await events(of: try await repository.streamTurn(
            sessionID: KagentTurnFixtures.sessionID,
            agentID: KagentTurnFixtures.agentID,
            text: "Say exactly: alpha beta gamma", messageID: KagentTurnFixtures.messageID
        ))

        // Then
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .stateChanged(.working),
            .textReplaced(id: "artifact-1", text: "alpha"),
            .textAppended(id: "artifact-1", text: " beta"),
            .textAppended(id: "artifact-1", text: " gamma"),
            .textReplaced(id: "artifact-1", text: "alpha beta gamma"),
            .finished(.completed),
            // The final snapshot repeats the whole artifact under the same block.
            .textReplaced(id: "artifact-1", text: "alpha beta gamma")
        ])
    }

    func test_streamTurn_toolCallAndResult_shareOneCallID() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [
            KagentTurnFixtures.artifactUpdate([
                KagentTurnFixtures.toolPart(type: "function_call", name: "get_weather", payload: "{\"city\":\"Oslo\"}")
            ], artifactID: "call-artifact"),
            KagentTurnFixtures.artifactUpdate([
                KagentTurnFixtures.toolPart(type: "function_response", name: "get_weather", payload: "{\"temp\":4}")
            ], artifactID: "result-artifact"),
            KagentTurnFixtures.statusUpdate(.completed)
        ])
        let repository = try makeRepository(http: http)

        // When
        let events = await events(of: try await repository.streamTurn(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            text: "Weather in Oslo?", messageID: KagentTurnFixtures.messageID
        ))

        // Then
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .toolCall(KagentToolActivity(
                id: "call-artifact/0", callID: "call-1", name: "get_weather",
                arguments: #"{"city":"Oslo"}"#, response: nil
            )),
            .toolResult(KagentToolActivity(
                id: "result-artifact/0", callID: "call-1", name: "get_weather",
                arguments: #"{"temp":4.0}"#, response: #"{"temp":4.0}"#
            )),
            .finished(.completed)
        ])
    }

    func test_streamTurn_statusTextRepeatedByTheArtifact_showsTheReplyOnce() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [
            KagentTurnFixtures.statusUpdate(.working, message: "The answer"),
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.textPart("The answer")]),
            KagentTurnFixtures.statusUpdate(.completed)
        ])
        let repository = try makeRepository(http: http)

        // When
        let events = await events(of: try await repository.streamTurn(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            text: "Answer?", messageID: KagentTurnFixtures.messageID
        ))

        // Then: one block, under the status message's id.
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .stateChanged(.working),
            .textReplaced(id: "status-task-1", text: "The answer"),
            .finished(.completed)
        ])
    }

    func test_streamTurn_taskStopsForInput_endsTheTurnAsInputRequired() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [KagentTurnFixtures.statusUpdate(.inputRequired)])
        let repository = try makeRepository(http: http)

        // When
        let events = await events(of: try await repository.streamTurn(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            text: "Book a flight", messageID: KagentTurnFixtures.messageID
        ))

        // Then
        XCTAssertEqual(events.last, .finished(.inputRequired))
    }

    func test_streamTurn_streamEndsWithoutATaskState_endsTheTurnAsInterrupted() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient(responses: [
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.textPart("Partial")])
        ])
        let repository = try makeRepository(http: http)

        // When
        let events = await events(of: try await repository.streamTurn(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            text: "Hello", messageID: KagentTurnFixtures.messageID
        ))

        // Then
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .textReplaced(id: "artifact-1", text: "Partial"),
            .finished(.interrupted)
        ])
    }

    // MARK: - Attaching again

    func test_subscribeToTurn_sendsSubscribeToTaskForTheTask_andRebuildsTheReplyFromTheSnapshot() async throws {
        // Given: the run is still going; the first frame is the task as it stands.
        let http = KagentTurnTransportHTTPClient(responses: [
            KagentTurnFixtures.taskSnapshot(
                state: .working,
                artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("alpha beta")], id: "artifact-1")]
            ),
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.textPart(" gamma")], append: true),
            KagentTurnFixtures.statusUpdate(.completed)
        ])
        let repository = try makeRepository(http: http)

        // When
        let events = await events(of: try await repository.subscribeToTurn(
            sessionID: KagentTurnFixtures.sessionID,
            agentID: KagentTurnFixtures.agentID,
            taskID: KagentTurnFixtures.taskID
        ))

        // Then
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .stateChanged(.working),
            .textReplaced(id: "artifact-1", text: "alpha beta"),
            .textAppended(id: "artifact-1", text: " gamma"),
            .finished(.completed)
        ])
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.path, self.a2aPath + "SubscribeToTask")
        XCTAssertEqual(request.headers["authorization"], ["Bearer access-1"])
        XCTAssertEqual(request.headers["a2a-version"], ["1.0"])
        let sent = try Lf_A2a_V1_SubscribeToTaskRequest(
            serializedBytes: XCTUnwrap(http.recordedFrames.first).dropFirst(5)
        )
        XCTAssertEqual(sent.tenant, KagentTurnFixtures.agentID)
        XCTAssertEqual(sent.id, KagentTurnFixtures.taskID)
        // Attaching sends no message.
        XCTAssertTrue(http.recordedRequests(to: "SendStreamingMessage").isEmpty)
    }

    func test_subscribeToTurn_taskAlreadyEnded_endsWithTheTypedFailure() async throws {
        // Given: kagent refuses to subscribe to a task in a terminal state.
        let http = KagentTurnTransportHTTPClient(closeCode: .failedPrecondition)
        let repository = try makeRepository(http: http)

        // When
        let events = await events(of: try await repository.subscribeToTurn(
            sessionID: KagentTurnFixtures.sessionID,
            agentID: KagentTurnFixtures.agentID,
            taskID: KagentTurnFixtures.taskID
        ))

        // Then
        XCTAssertEqual(events, [.failed(.failedPrecondition)])
    }

    // MARK: - Cancelling the run

    func test_cancelTurn_sendsCancelTaskForTheSessionAndAgentTask() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/CancelTask", with: [
            MockKagentHTTPClient.grpcWebOK(KagentTurnFixtures.task(state: .canceled))
        ])
        let repository = try makeRepository(http: http)

        // When
        let state = try await repository.cancelTurn(
            sessionID: KagentTurnFixtures.sessionID,
            agentID: KagentTurnFixtures.agentID,
            taskID: KagentTurnFixtures.taskID
        )

        // Then
        XCTAssertEqual(state, .cancelled)
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.path, self.a2aPath + "CancelTask")
        XCTAssertEqual(request.headers["authorization"], ["Bearer access-1"])
        XCTAssertEqual(request.headers["a2a-version"], ["1.0"])
        let sent = try Lf_A2a_V1_CancelTaskRequest(serializedBytes: XCTUnwrap(request.message).dropFirst(5))
        XCTAssertEqual(sent.tenant, KagentTurnFixtures.agentID)
        XCTAssertEqual(sent.id, KagentTurnFixtures.taskID)
    }

    func test_cancelTurn_runAlreadyCompleted_answersCompleted() async throws {
        // Given: the server finished the run before the stop reached it, and says so.
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/CancelTask", with: [
            MockKagentHTTPClient.grpcWebOK(KagentTurnFixtures.task(state: .completed))
        ])
        let repository = try makeRepository(http: http)

        // When
        let state = try await repository.cancelTurn(
            sessionID: KagentTurnFixtures.sessionID,
            agentID: KagentTurnFixtures.agentID,
            taskID: KagentTurnFixtures.taskID
        )

        // Then
        XCTAssertEqual(state, .completed)
    }

    func test_cancelTurn_serverRefuses_throwsTheTypedError() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient()
        http.failing("A2AService/CancelTask", status: 5)
        let repository = try makeRepository(http: http)

        // When / Then
        do {
            try await repository.cancelTurn(
                sessionID: KagentTurnFixtures.sessionID,
                agentID: KagentTurnFixtures.agentID,
                taskID: KagentTurnFixtures.taskID
            )
            XCTFail("Expected the refusal to be thrown")
        } catch {
            XCTAssertEqual(error as? KagentError, .notFound)
        }
    }

    // MARK: - Transcript

    func test_loadTranscript_listsTheContextTasksWithArtifacts_andMapsThemInOrder() async throws {
        // Given
        var firstPage = Lf_A2a_V1_ListTasksResponse()
        firstPage.tasks = [KagentTurnFixtures.task(
            state: .completed,
            artifacts: [
                KagentTurnFixtures.artifact([
                    KagentTurnFixtures.toolPart(type: "function_call", name: "search", payload: "{}")
                ], id: "tools"),
                KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Found it")], id: "reply")
            ],
            history: [
                KagentTurnFixtures.message(role: .user, id: "user-1", text: "Find it"),
                KagentTurnFixtures.message(role: .agent, id: "agent-tool", text: "", taskID: KagentTurnFixtures.taskID)
            ]
        )]
        firstPage.nextPageToken = "page-2"
        var secondPage = Lf_A2a_V1_ListTasksResponse()
        secondPage.tasks = [KagentTurnFixtures.task(
            state: .failed,
            history: [KagentTurnFixtures.message(role: .user, id: "user-2", text: "Again")]
        )]
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [
            MockKagentHTTPClient.grpcWebOK(firstPage), MockKagentHTTPClient.grpcWebOK(secondPage)
        ])
        let repository = try makeRepository(http: http)

        // When
        let transcript = try await repository.loadTranscript(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID
        )

        // Then
        XCTAssertEqual(transcript.entries, [
            .message(id: "user-1", role: .user, text: "Find it"),
            .tool(KagentToolActivity(
                id: "tools/0", callID: "call-1", name: "search", arguments: "{}", response: nil
            )),
            .message(id: "reply", role: .agent, text: "Found it"),
            .message(id: "user-2", role: .user, text: "Again"),
            .turnEnded(id: "task-1/end", state: .failed)
        ])
        let requests = http.recordedRequests(to: "A2AService/ListTasks")
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.url.path, self.a2aPath + "ListTasks")
        let first = try Lf_A2a_V1_ListTasksRequest(serializedBytes: XCTUnwrap(requests.first?.message).dropFirst(5))
        XCTAssertEqual(first.tenant, KagentTurnFixtures.agentID)
        XCTAssertEqual(first.contextID, KagentTurnFixtures.sessionID)
        XCTAssertEqual(first.pageSize, 100)
        XCTAssertTrue(first.includeArtifacts)
        let second = try Lf_A2a_V1_ListTasksRequest(serializedBytes: XCTUnwrap(requests.last?.message).dropFirst(5))
        XCTAssertEqual(second.pageToken, "page-2")
        // Reading a transcript never sends a message.
        XCTAssertTrue(http.recordedRequests(to: "SendStreamingMessage").isEmpty)
    }

    func test_loadTranscript_runningTask_endsWithTheRunStillGoing() async throws {
        // Given
        var page = Lf_A2a_V1_ListTasksResponse()
        page.tasks = [KagentTurnFixtures.task(
            state: .working,
            artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Par")], id: "reply")],
            history: [KagentTurnFixtures.message(role: .user, id: "user-1", text: "Hello")]
        )]
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [MockKagentHTTPClient.grpcWebOK(page)])
        let repository = try makeRepository(http: http)

        // When
        let transcript = try await repository.loadTranscript(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID
        )

        // Then
        XCTAssertEqual(transcript.entries, [
            .message(id: "user-1", role: .user, text: "Hello"),
            .message(id: "reply", role: .agent, text: "Par"),
            .turnRunning(taskID: KagentTurnFixtures.taskID)
        ])
    }

    func test_loadTranscript_serverRepeatsThePageToken_throwsInvalidResponse() async throws {
        // Given
        var page = Lf_A2a_V1_ListTasksResponse()
        page.nextPageToken = "same"
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [
            MockKagentHTTPClient.grpcWebOK(page), MockKagentHTTPClient.grpcWebOK(page)
        ])
        let repository = try makeRepository(http: http)

        // When / Then
        do {
            _ = try await repository.loadTranscript(
                sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID
            )
            XCTFail("Expected the repeated page to fail")
        } catch {
            XCTAssertEqual(error as? KagentError, .invalidResponse)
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

    /// The frames the controller sent for "Say exactly: alpha beta gamma".
    private static func tokenTrace() -> [Lf_A2a_V1_StreamResponse] {
        let alpha = KagentTurnFixtures.textPart("alpha")
        let beta = KagentTurnFixtures.textPart(" beta")
        let gamma = KagentTurnFixtures.textPart(" gamma")
        let whole = KagentTurnFixtures.textPart("alpha beta gamma")
        return [
            KagentTurnFixtures.statusUpdate(.working),
            KagentTurnFixtures.artifactUpdate([alpha]),
            KagentTurnFixtures.artifactUpdate([beta], append: true),
            KagentTurnFixtures.artifactUpdate([gamma], append: true),
            KagentTurnFixtures.artifactUpdate([whole], lastChunk: true),
            KagentTurnFixtures.statusUpdate(.completed),
            KagentTurnFixtures.taskSnapshot(
                state: .completed, artifacts: [KagentTurnFixtures.artifact([whole], id: "artifact-1")]
            )
        ]
    }

    private func events(of turn: KagentTurnStream) async -> [KagentTurnEvent] {
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }
        return events
    }
}
