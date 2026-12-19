//
//  KagentRepositoryActiveSessionsTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// Which of an agent's sessions hold a task that has not finished, through
/// `ConnectKagentRepository` and the real `ProtocolClient` over a double: the request fields one
/// ask sends, the pages it follows, and how the states of the tasks become the answer.
@MainActor
final class KagentRepositoryActiveSessionsTests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "access-1")

    // MARK: - Tests

    func test_activeSessions_asksEachUnfinishedStateNarrowed_andWithoutArtifactsOrHistory() async throws {
        // Given: one empty page per ask, whose tasks are not read back.
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [
            MockKagentHTTPClient.grpcWebOK(page()), MockKagentHTTPClient.grpcWebOK(page()),
            MockKagentHTTPClient.grpcWebOK(page())
        ])
        let repository = try makeRepository(http: http)

        // When
        let sessions = try await repository.activeSessions(agentID: KagentTurnFixtures.agentID)

        // Then
        XCTAssertEqual(sessions, [])
        let requests = try requests(of: http)
        XCTAssertEqual(requests.map(\.status), [.submitted, .working, .inputRequired])
        for request in requests {
            XCTAssertEqual(request.tenant, KagentTurnFixtures.agentID)
            // Without a context, the ask covers every session of the agent.
            XCTAssertEqual(request.contextID, "")
            XCTAssertEqual(request.pageSize, 100)
            XCTAssertTrue(request.hasHistoryLength)
            XCTAssertEqual(request.historyLength, 0)
            XCTAssertTrue(request.hasIncludeArtifacts)
            XCTAssertFalse(request.includeArtifacts)
            XCTAssertFalse(request.hasStatusTimestampAfter)
        }
    }

    func test_activeSessions_followsEveryPage_ofEveryStateItAsks() async throws {
        // Given: the submitted ask spans two pages, the other two do not.
        var firstSubmitted = page()
        firstSubmitted.tasks = [KagentTurnFixtures.task(state: .submitted, contextID: "session-1")]
        firstSubmitted.nextPageToken = "page-2"
        var secondSubmitted = page()
        secondSubmitted.tasks = [
            KagentTurnFixtures.task(state: .submitted, taskID: "task-2", contextID: "session-2")
        ]
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [
            MockKagentHTTPClient.grpcWebOK(firstSubmitted), MockKagentHTTPClient.grpcWebOK(secondSubmitted),
            MockKagentHTTPClient.grpcWebOK(page()), MockKagentHTTPClient.grpcWebOK(page())
        ])
        let repository = try makeRepository(http: http)

        // When
        let sessions = try await repository.activeSessions(agentID: KagentTurnFixtures.agentID)

        // Then
        XCTAssertEqual(sessions, [
            KagentActiveSession(sessionID: "session-1", state: .submitted, taskIDs: ["task-1"]),
            KagentActiveSession(sessionID: "session-2", state: .submitted, taskIDs: ["task-2"])
        ])
        let requests = try requests(of: http)
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests.map(\.pageToken), ["", "page-2", "", ""])
    }

    func test_activeSessions_mapsTheContextIDs_andKeepsTheRunningTaskOfOneSession() async throws {
        // Given: one session that both runs and waits, one that only waits, a task without a
        // context, and a finished task the server answered with anyway.
        var submitted = page()
        submitted.tasks = [KagentTurnFixtures.task(state: .submitted, contextID: KagentTurnFixtures.sessionID)]
        var working = page()
        working.tasks = [
            KagentTurnFixtures.task(state: .working, taskID: "task-2", contextID: KagentTurnFixtures.sessionID)
        ]
        var inputRequired = page()
        inputRequired.tasks = [
            KagentTurnFixtures.task(state: .inputRequired, taskID: "task-3", contextID: "session-9"),
            KagentTurnFixtures.task(state: .inputRequired, taskID: "task-4", contextID: ""),
            KagentTurnFixtures.task(state: .completed, taskID: "task-5", contextID: "session-8")
        ]
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [
            MockKagentHTTPClient.grpcWebOK(submitted), MockKagentHTTPClient.grpcWebOK(working),
            MockKagentHTTPClient.grpcWebOK(inputRequired)
        ])
        let repository = try makeRepository(http: http)

        // When
        let sessions = try await repository.activeSessions(agentID: KagentTurnFixtures.agentID)

        // Then: one session answers once, with the id of each unfinished task it holds, so a stop
        // can cancel them all.
        XCTAssertEqual(sessions, [
            KagentActiveSession(
                sessionID: KagentTurnFixtures.sessionID, state: .working, taskIDs: ["task-1", "task-2"]
            ),
            KagentActiveSession(sessionID: "session-9", state: .inputRequired, taskIDs: ["task-3"])
        ])
    }

    func test_activeSessions_serverRepeatsThePageToken_throwsInvalidResponse() async throws {
        // Given
        var repeated = page()
        repeated.nextPageToken = "same"
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [
            MockKagentHTTPClient.grpcWebOK(repeated), MockKagentHTTPClient.grpcWebOK(repeated)
        ])
        let repository = try makeRepository(http: http)

        // When / Then
        do {
            _ = try await repository.activeSessions(agentID: KagentTurnFixtures.agentID)
            XCTFail("Expected the repeated page to fail")
        } catch {
            XCTAssertEqual(error as? KagentError, .invalidResponse)
        }
    }

    func test_activeSessions_serverRefusesTheAsk_throwsTheMappedError() async throws {
        // Given
        let http = KagentTurnTransportHTTPClient()
        http.failing("A2AService/ListTasks", status: 16)
        let repository = try makeRepository(http: http)

        // When / Then
        do {
            _ = try await repository.activeSessions(agentID: KagentTurnFixtures.agentID)
            XCTFail("Expected the refused ask to fail")
        } catch {
            XCTAssertEqual(error as? KagentError, .unauthenticated)
        }
    }

    // MARK: - Private

    private func page() -> Lf_A2a_V1_ListTasksResponse {
        Lf_A2a_V1_ListTasksResponse()
    }

    private func requests(of http: KagentTurnTransportHTTPClient) throws -> [Lf_A2a_V1_ListTasksRequest] {
        try http.recordedRequests(to: "A2AService/ListTasks").map { request in
            try Lf_A2a_V1_ListTasksRequest(serializedBytes: XCTUnwrap(request.message).dropFirst(5))
        }
    }

    private func makeRepository(http: any HTTPClientInterface) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: try KagentAPIClient(
            serverURL: KagentTransportFixtures.serverURL,
            tokenProvider: provider,
            httpClient: http
        ))
    }
}
