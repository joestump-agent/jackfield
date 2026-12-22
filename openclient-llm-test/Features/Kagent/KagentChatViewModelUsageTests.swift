//
//  KagentChatViewModelUsageTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The usage plugin: the tokens a turn used ride the task and artifact metadata, are reported as
/// the turn's frames carry them, and are stamped on the last text the agent wrote in it.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class KagentChatViewModelUsageTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var transport: MockA2ATransport!
    private var agent: KagentAgentSummary!
    private var conversationsRepository: MockConversationRepository!

    private static let session = KagentSessionSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-usage.test")!)
        agent = KagentAgentSummary(
            id: "kagent/coder", namespace: "kagent", name: "coder", description: nil, modelName: nil
        )
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        transport = nil
        agent = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_turnUsage_isStampedOnTheLastAgentText() async throws {
        // Given: a turn whose agent message reports the tokens it used.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: usageTurnFrames()))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.blocks.isEmpty }

        // Then: the last agent text carries the turn's usage.
        let lastAgentText = viewModel.blocks.last { block in
            if case .agentText = block { return true }
            return false
        }
        guard case .agentText(_, _, _, _, let usage)? = lastAgentText else {
            return XCTFail("Expected an agent text block, got \(viewModel.blocks)")
        }
        XCTAssertEqual(usage?.promptTokens, 10)
        XCTAssertEqual(usage?.completionTokens, 20)
        XCTAssertEqual(usage?.totalTokens, 30)
    }

    func test_mirroredReply_carriesTheTurnUsage() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: usageTurnFrames()))
        let viewModel = makeViewModel(
            conversation: Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        )

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { !conversationsRepository.savedConversations.isEmpty }

        // Then: the mirrored assistant message holds the turn's usage.
        let saved = try XCTUnwrap(conversationsRepository.savedConversations.first)
        let assistant = saved.messages.first { $0.role == .assistant }
        XCTAssertEqual(assistant?.tokenUsage?.totalTokens, 30)
    }

    func test_readingATaskBack_stampsTheTurnUsageOnItsReply() async throws {
        // Given: a stored task whose metadata carries the usage and the time its task began.
        let task = #"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_COMPLETED","#
            + #""timestamp":"2025-10-28T10:30:00.000Z"},"artifacts":[{"artifactId":"art-1","name":"Reply","#
            + #""parts":[{"text":"Done"}]}],"history":[{"messageId":"m1","contextId":"ctx-1","#
            + #""role":"ROLE_USER","parts":[{"text":"Hello"}]}],"metadata":{"https://kagent.dev/extensions/usage/v1": "#
            + #"{"inputTokens":4,"outputTokens":6,"totalTokens":10},"#
            + #""kagent.dev/a2a/task-created-at":"2025-10-28T10:29:00.000Z"}}"#
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(task)], "nextPageToken": ""}"#
        )))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.viewAppeared)
        await waitUntil { viewModel.transcript == .loaded && !viewModel.blocks.isEmpty }

        // Then: the reply carries the usage, timed by how long the task ran.
        let reply = viewModel.blocks.last { block in
            if case .agentText = block { return true }
            return false
        }
        guard case .agentText(_, _, _, _, let usage)? = reply else {
            return XCTFail("Expected an agent text block, got \(viewModel.blocks)")
        }
        XCTAssertEqual(usage?.totalTokens, 10)
        XCTAssertEqual(usage?.generationSeconds, 60)
    }

    // MARK: - Helpers

    private func usageTurnFrames() -> [String] {
        let task = A2AFixtures.taskID
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"#
        let reply = #"{"message": {"messageId": "msg-u", "contextId": "ctx-1", "taskId": "\#(task)", "#
            + #""role": "ROLE_AGENT", "parts": [{"text": "Done", "mediaType": "text/plain"}], "#
            + #""metadata": {"https://kagent.dev/extensions/usage/v1": {"inputTokens": 10, "#
            + #""outputTokens": 20, "totalTokens": 30}}}}"#
        let completed = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"#
        return [taskStarted, reply, completed].map(A2AFixtures.result)
    }

    private func makeViewModel(conversation: Conversation? = nil) -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "kagent", supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let repository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent, session: Self.session, conversation: conversation,
            a2aRepository: repository, conversationRepository: conversationsRepository
        )
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The view model did not reach the expected state", file: file, line: line)
    }
}