//
//  KagentRepositoryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

@MainActor
final class KagentRepositoryTests: XCTestCase {
    // MARK: - Properties

    private let provider = MockKagentTokenProvider(validToken: "access-1")
    private let updatedAt = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - currentUser

    func test_currentUser_serverAnswersClaims_returnsTheUser() async throws {
        // Given
        let http = MockKagentHTTPClient([{ _ in
            MockKagentHTTPClient.grpcWebOK(Self.claimsResponse())
        }])
        let repository = try makeRepository(http: http)

        // When
        let user = try await repository.currentUser()

        // Then
        XCTAssertEqual(user, KagentUser(id: "user-1", label: "joe"))
    }

    // MARK: - Agents

    func test_listAgents_serverAnswersTwoPages_followsTheNextPageTokenAndDecodesAgents() async throws {
        // Given
        var firstPage = Kagent_Api_V1_ListAgentsResponse()
        firstPage.agents = [
            KagentTransportFixtures.agent(name: "coder", inlineDescription: "Writes code", inlineModelName: "gpt"),
            KagentTransportFixtures.agent(namespace: "other", name: "writer")
        ]
        firstPage.page.nextPageToken = "page-2"
        let firstAgentsPage = firstPage
        var secondPage = Kagent_Api_V1_ListAgentsResponse()
        secondPage.agents = [KagentTransportFixtures.agent(name: "planner")]
        let secondAgentsPage = secondPage
        let http = MockKagentHTTPClient([
            { _ in MockKagentHTTPClient.grpcWebOK(firstAgentsPage) },
            { _ in MockKagentHTTPClient.grpcWebOK(secondAgentsPage) }
        ])
        let repository = try makeRepository(http: http)

        // When
        let agents = try await repository.listAgents(namespace: "kagent")

        // Then
        XCTAssertEqual(agents, [
            KagentAgentSummary(
                id: "kagent/coder", namespace: "kagent", name: "coder",
                description: "Writes code", modelName: "gpt"
            ),
            KagentAgentSummary(id: "other/writer", namespace: "other", name: "writer"),
            KagentAgentSummary(id: "kagent/planner", namespace: "kagent", name: "planner")
        ])
        let requests = http.recordedRequests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].url.absoluteString, "https://kagent.test/api/kagent.api.v1.AgentService/ListAgents")
        XCTAssertEqual(
            try KagentTransportFixtures.requestMessage(requests[0], as: Kagent_Api_V1_ListAgentsRequest.self).namespace,
            "kagent"
        )
        XCTAssertEqual(
            try KagentTransportFixtures.requestMessage(requests[1], as: Kagent_Api_V1_ListAgentsRequest.self).page
                .pageToken,
            "page-2"
        )
    }

    func test_listAgents_serverRepeatsThePageToken_throwsInvalidResponse() async throws {
        // Given
        var page = Kagent_Api_V1_ListAgentsResponse()
        page.page.nextPageToken = "again"
        let repeatedPage = page
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(repeatedPage) }])
        let repository = try makeRepository(http: http)

        // When / Then
        await assertThrows(.invalidResponse) { _ = try await repository.listAgents() }
        XCTAssertEqual(http.recordedRequests.count, 2)
    }

    func test_getAgent_agentHasAnInlineTemplate_reportsDescriptionAndModel() async throws {
        // Given
        var response = Kagent_Api_V1_GetAgentResponse()
        response.agent = KagentTransportFixtures.agent(
            name: "coder", inlineDescription: "Writes code", inlineModelName: "gpt", harnessName: "python"
        )
        let agentResponse = response
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(agentResponse) }])
        let repository = try makeRepository(http: http)

        // When
        let agent = try await repository.getAgent(id: "kagent/coder")

        // Then
        XCTAssertEqual(agent, KagentAgentDetail(
            id: "kagent/coder", namespace: "kagent", name: "coder",
            description: "Writes code", modelName: "gpt",
            apiVersion: "kagent.dev/v1alpha3", kind: "Agent",
            templateName: nil, harnessName: "python", preparedRevision: "sha-1", isReady: true
        ))
        XCTAssertEqual(agent.summary.name, "coder")
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.absoluteString, "https://kagent.test/api/kagent.api.v1.AgentService/GetAgent")
        let sent = try KagentTransportFixtures.requestMessage(request, as: Kagent_Api_V1_GetAgentRequest.self)
        XCTAssertEqual(sent.ref.namespace, "kagent")
        XCTAssertEqual(sent.ref.name, "coder")
    }

    func test_getAgent_agentReferencesASharedTemplate_reportsItsNameAndNotReady() async throws {
        // Given
        var response = Kagent_Api_V1_GetAgentResponse()
        response.agent = KagentTransportFixtures.agent(name: "coder", templateName: "base", ready: false)
        let agentResponse = response
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(agentResponse) }])
        let repository = try makeRepository(http: http)

        // When
        let agent = try await repository.getAgent(id: "kagent/coder")

        // Then
        XCTAssertNil(agent.description)
        XCTAssertNil(agent.modelName)
        XCTAssertEqual(agent.templateName, "base")
        XCTAssertFalse(agent.isReady)
    }

    func test_getAgent_identifierIsNotNamespaceAndName_throwsWithoutSending() async throws {
        // Given
        let http = MockKagentHTTPClient([])
        let repository = try makeRepository(http: http)

        // When / Then
        await assertThrows(.unknown(code: .invalidArgument)) { _ = try await repository.getAgent(id: "coder") }
        XCTAssertTrue(http.recordedRequests.isEmpty)
    }

    // MARK: - Sessions

    func test_listSessions_narrowsToTheAgentAndFollowsTheNextPageToken() async throws {
        // Given
        var firstPage = Kagent_Api_V1_ListSessionsResponse()
        firstPage.sessions = [KagentTransportFixtures.session(id: "s-1", name: "Drafting", updatedAt: updatedAt)]
        firstPage.page.nextPageToken = "page-2"
        var secondPage = Kagent_Api_V1_ListSessionsResponse()
        secondPage.sessions = [
            KagentTransportFixtures.session(id: "s-2", name: "", state: .failed, failureMessage: "Crashed")
        ]
        let firstSessionsPage = firstPage
        let secondSessionsPage = secondPage
        let http = MockKagentHTTPClient([
            { _ in MockKagentHTTPClient.grpcWebOK(firstSessionsPage) },
            { _ in MockKagentHTTPClient.grpcWebOK(secondSessionsPage) }
        ])
        let repository = try makeRepository(http: http)

        // When
        let sessions = try await repository.listSessions(agentID: "kagent/coder")

        // Then
        XCTAssertEqual(sessions, [
            KagentSessionSummary(
                id: "s-1", agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: updatedAt,
                failureMessage: nil
            ),
            KagentSessionSummary(
                id: "s-2", agentID: "kagent/coder", name: "", state: .failed, updatedAt: updatedAt,
                failureMessage: "Crashed"
            )
        ])
        let requests = http.recordedRequests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(
            requests[0].url.absoluteString,
            "https://kagent.test/api/kagent.api.v1.SessionService/ListSessions"
        )
        let first = try KagentTransportFixtures.requestMessage(requests[0], as: Kagent_Api_V1_ListSessionsRequest.self)
        XCTAssertEqual(first.agent.namespace, "kagent")
        XCTAssertEqual(first.agent.name, "coder")
        XCTAssertEqual(first.page.limit, 100)
        let second = try KagentTransportFixtures.requestMessage(requests[1], as: Kagent_Api_V1_ListSessionsRequest.self)
        XCTAssertEqual(second.page.pageToken, "page-2")
    }

    func test_getSession_serverAnswersASession_decodesIt() async throws {
        // Given
        var response = Kagent_Api_V1_GetSessionResponse()
        response.session = KagentTransportFixtures.session(id: "s-1", updatedAt: updatedAt)
        let sessionResponse = response
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(sessionResponse) }])
        let repository = try makeRepository(http: http)

        // When
        let session = try await repository.getSession(id: "s-1")

        // Then
        XCTAssertEqual(session.id, "s-1")
        XCTAssertEqual(session.agentID, "kagent/coder")
        XCTAssertEqual(session.state, KagentSessionState.ready)
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.absoluteString, "https://kagent.test/api/kagent.api.v1.SessionService/GetSession")
        XCTAssertEqual(
            try KagentTransportFixtures.requestMessage(request, as: Kagent_Api_V1_GetSessionRequest.self).sessionID,
            "s-1"
        )
    }

    func test_listSessions_mapsEveryLifecycleStateAndOperation() async throws {
        // Given: one session in every state the protocol names, each with an operation in progress,
        // plus an unspecified one, and one whose failure carries a reason.
        var page = Kagent_Api_V1_ListSessionsResponse()
        page.sessions = [
            KagentTransportFixtures.session(id: "creating", state: .creating, operation: .create),
            KagentTransportFixtures.session(id: "ready", state: .ready, operation: .none),
            KagentTransportFixtures.session(id: "suspended", state: .suspended, operation: .resume),
            KagentTransportFixtures.session(id: "failed", state: .failed, operation: .revert, failureMessage: "X"),
            KagentTransportFixtures.session(id: "deleting", state: .deleting, operation: .delete),
            KagentTransportFixtures.session(id: "deleted", state: .deleted, operation: .unspecified)
        ]
        let sessionsPage = page
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(sessionsPage) }])
        let repository = try makeRepository(http: http)

        // When
        let sessions = try await repository.listSessions(agentID: "kagent/coder")

        // Then: an unspecified operation reads the same as none.
        XCTAssertEqual(sessions.map(\.state), [
            .creating, .ready, .suspended, .failed, .deleting, .deleted
        ])
        XCTAssertEqual(sessions.map(\.operation), [
            .create, .noOperation, .resume, .revert, .delete, .noOperation
        ])
        XCTAssertEqual(sessions.first(where: { $0.id == "failed" })?.failureMessage, "X")
    }

    func test_createSession_sendsTheAgentARequestIdAndTheName_andDecodesTheSession() async throws {
        // Given
        var response = Kagent_Api_V1_CreateSessionResponse()
        response.session = KagentTransportFixtures.session(id: "s-9", name: "Ideas", updatedAt: updatedAt)
        let createdResponse = response
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(createdResponse) }])
        let repository = try makeRepository(http: http)

        // When
        let session = try await repository.createSession(agentID: "kagent/coder", name: "Ideas")

        // Then
        XCTAssertEqual(session, KagentSessionSummary(
            id: "s-9", agentID: "kagent/coder", name: "Ideas", state: .ready, updatedAt: updatedAt, failureMessage: nil
        ))
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.absoluteString, "https://kagent.test/api/kagent.api.v1.SessionService/CreateSession")
        let sent = try KagentTransportFixtures.requestMessage(request, as: Kagent_Api_V1_CreateSessionRequest.self)
        XCTAssertEqual(sent.agent.namespace, "kagent")
        XCTAssertEqual(sent.agent.name, "coder")
        XCTAssertEqual(sent.name, "Ideas")
        XCTAssertEqual(UUID(uuidString: sent.requestID)?.uuidString, sent.requestID)
    }

    func test_createSession_serverAnswersWithoutASession_throwsInvalidResponse() async throws {
        // Given
        let http = MockKagentHTTPClient([{ _ in
            MockKagentHTTPClient.grpcWebOK(Kagent_Api_V1_CreateSessionResponse())
        }])
        let repository = try makeRepository(http: http)

        // When / Then
        await assertThrows(.invalidResponse) { _ = try await repository.createSession(agentID: "kagent/coder") }
    }

    func test_deleteSession_sendsTheSessionIDWithForce_andMapsTheAnswerToNoSession() async throws {
        // Given: an empty answer, as the server gives for a session it deleted.
        let answer = MockKagentHTTPClient.grpcWebOK(Kagent_Api_V1_DeleteSessionResponse())
        let http = MockKagentHTTPClient([{ _ in answer }])
        let repository = try makeRepository(http: http)

        // When
        try await repository.deleteSession(id: "s-1")

        // Then: the server is asked to end the session's ongoing turns rather than refuse.
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(request.url.absoluteString, "https://kagent.test/api/kagent.api.v1.SessionService/DeleteSession")
        let sent = try KagentTransportFixtures.requestMessage(request, as: Kagent_Api_V1_DeleteSessionRequest.self)
        XCTAssertEqual(sent.sessionID, "s-1")
        XCTAssertTrue(sent.force)
    }

    func test_deleteSession_serverRefuses_throwsTheMappedError() async throws {
        // Given
        let http = MockKagentHTTPClient([{ _ in KagentTransportFixtures.grpcWebFailure(status: 5) }])
        let repository = try makeRepository(http: http)

        // When / Then
        await assertThrows(.notFound) { try await repository.deleteSession(id: "gone") }
    }

    // MARK: - Private

    private func makeRepository(
        http: any HTTPClientInterface,
        tokenProvider: (any KagentAccessTokenProvider)? = nil
    ) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: KagentAPIClient(
            baseURL: KagentAuthTestFixture.url(KagentTransportFixtures.serverURL),
            client: KagentTransportFixtures.makeClient(httpClient: http, tokenProvider: tokenProvider ?? provider)
        ))
    }

    private func assertThrows(
        _ expectedError: KagentError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected the operation to throw \(expectedError)", file: file, line: line)
        } catch let error as KagentError {
            XCTAssertEqual(error, expectedError, file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }

    nonisolated private static func claimsResponse() -> Kagent_Api_V1_GetCurrentUserResponse {
        var response = Kagent_Api_V1_GetCurrentUserResponse()
        response.claims.fields = [
            "sub": KagentTransportFixtures.text("user-1"),
            "preferred_username": KagentTransportFixtures.text("joe")
        ]
        return response
    }

    nonisolated private static func streamUpdate(text: String) -> Lf_A2a_V1_StreamResponse {
        var response = Lf_A2a_V1_StreamResponse()
        var message = Lf_A2a_V1_Message()
        message.messageID = "update"
        message.role = .agent
        var part = Lf_A2a_V1_Part()
        part.text = text
        message.parts = [part]
        response.payload = .message(message)
        return response
    }
}
