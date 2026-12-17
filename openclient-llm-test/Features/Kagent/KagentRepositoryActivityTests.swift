//
//  KagentRepositoryActivityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// The timestamps a session's tasks carry, as the repository reads them: what a transcript load
/// reports, and the cheap check of what changed since, through `ConnectKagentRepository` and the
/// real `ProtocolClient` over a double.
@MainActor
final class KagentRepositoryActivityTests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "access-1")

    // MARK: - Tests

    func test_loadTranscript_reportsTheNewestTaskStatusTimestampItRead() async throws {
        // Given: two pages, whose newest status timestamp is on the first page's older task.
        let older = Date(timeIntervalSince1970: 1_000)
        let newest = Date(timeIntervalSince1970: 2_000)
        var firstPage = Lf_A2a_V1_ListTasksResponse()
        firstPage.tasks = [
            KagentTurnFixtures.task(state: .completed, statusTimestamp: newest),
            KagentTurnFixtures.task(state: .completed, statusTimestamp: older)
        ]
        firstPage.nextPageToken = "page-2"
        var secondPage = Lf_A2a_V1_ListTasksResponse()
        secondPage.tasks = [KagentTurnFixtures.task(state: .failed, statusTimestamp: older)]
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
        XCTAssertEqual(transcript.lastActivityAt, newest)
    }

    func test_loadTranscript_withoutStatusTimestamps_saysSo() async throws {
        // Given
        var page = Lf_A2a_V1_ListTasksResponse()
        page.tasks = [KagentTurnFixtures.task(state: .completed)]
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [MockKagentHTTPClient.grpcWebOK(page)])
        let repository = try makeRepository(http: http)

        // When
        let transcript = try await repository.loadTranscript(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID
        )

        // Then
        XCTAssertNil(transcript.lastActivityAt)
    }

    func test_latestTaskStatus_asksForTasksAfterTheTimestamp_andAnswersTheNewestOne() async throws {
        // Given: the tasks that changed span two pages, and the newest status is on the last one.
        let older = Date(timeIntervalSince1970: 1_000)
        let newest = Date(timeIntervalSince1970: 3_000)
        var firstPage = Lf_A2a_V1_ListTasksResponse()
        firstPage.tasks = [KagentTurnFixtures.task(state: .working, statusTimestamp: older)]
        firstPage.nextPageToken = "page-2"
        var secondPage = Lf_A2a_V1_ListTasksResponse()
        secondPage.tasks = [
            KagentTurnFixtures.task(state: .working, statusTimestamp: newest),
            KagentTurnFixtures.task(state: .working, statusTimestamp: older)
        ]
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [
            MockKagentHTTPClient.grpcWebOK(firstPage), MockKagentHTTPClient.grpcWebOK(secondPage)
        ])
        let repository = try makeRepository(http: http)

        // When
        let newestStatus = try await repository.latestTaskStatus(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            after: older
        )

        // Then
        XCTAssertEqual(newestStatus, newest)
        let requests = http.recordedRequests(to: "A2AService/ListTasks")
        XCTAssertEqual(requests.count, 2)
        let first = try Lf_A2a_V1_ListTasksRequest(serializedBytes: XCTUnwrap(requests.first?.message).dropFirst(5))
        XCTAssertEqual(first.tenant, KagentTurnFixtures.agentID)
        XCTAssertEqual(first.contextID, KagentTurnFixtures.sessionID)
        XCTAssertEqual(first.pageSize, 100)
        XCTAssertFalse(first.includeArtifacts)
        XCTAssertEqual(first.statusTimestampAfter.date, older)
        let second = try Lf_A2a_V1_ListTasksRequest(serializedBytes: XCTUnwrap(requests.last?.message).dropFirst(5))
        XCTAssertEqual(second.pageToken, "page-2")
    }

    func test_latestTaskStatus_nothingChanged_answersNothing_withOneRequest() async throws {
        // Given
        let page = Lf_A2a_V1_ListTasksResponse()
        let http = KagentTurnTransportHTTPClient()
        http.answering("A2AService/ListTasks", with: [MockKagentHTTPClient.grpcWebOK(page)])
        let repository = try makeRepository(http: http)

        // When
        let newestStatus = try await repository.latestTaskStatus(
            sessionID: KagentTurnFixtures.sessionID, agentID: KagentTurnFixtures.agentID,
            after: Date(timeIntervalSince1970: 1_000)
        )

        // Then
        XCTAssertNil(newestStatus)
        XCTAssertEqual(http.recordedRequests(to: "A2AService/ListTasks").count, 1)
    }

    func test_streamTurn_statusTimestamps_areSaidOncePerTime() async throws {
        // Given: statuses whose timestamps two of them share.
        let when = Date(timeIntervalSince1970: 5_000)
        let http = KagentTurnTransportHTTPClient(responses: [
            KagentTurnFixtures.statusUpdate(.working, timestamp: when),
            KagentTurnFixtures.statusUpdate(.working, timestamp: when),
            KagentTurnFixtures.statusUpdate(.completed, timestamp: when)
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
            .statusTimestamp(when),
            .stateChanged(.working),
            .stateChanged(.working),
            .finished(.completed)
        ])
    }

    // MARK: - Private

    private func makeRepository(http: any HTTPClientInterface) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: try KagentAPIClient(
            serverURL: KagentTransportFixtures.serverURL,
            tokenProvider: provider,
            httpClient: http
        ))
    }

    private func events(of turn: KagentTurnStream) async -> [KagentTurnEvent] {
        var events: [KagentTurnEvent] = []
        for await event in turn.events {
            events.append(event)
        }
        return events
    }
}
