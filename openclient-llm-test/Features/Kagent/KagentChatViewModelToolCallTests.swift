//
//  KagentChatViewModelToolCallTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The tool-call plugin on a streamed turn: kagent marks a call and its result in a data part's
/// metadata, and the chat shows them as one tool row, read the same way as a reloaded task.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class KagentChatViewModelToolCallTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var transport: MockA2ATransport!
    private var agent: KagentAgentSummary!
    private var conversationsRepository: MockConversationRepository!

    private static let session = KagentSessionSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-tools.test")!)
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

    func test_send_aStreamedToolCallAndItsResult_showOneToolRowWithTheResult() async throws {
        // Given: a turn whose artifacts carry a call and then its result, as kagent streams them.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: toolCallFrames()))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("What's the weather in Paris?"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && toolRows(in: viewModel).first?.activity.response != nil }

        // Then: the result joined its call's row.
        let rows = toolRows(in: viewModel)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.activity.name, "get_weather")
        XCTAssertEqual(rows.first?.activity.arguments, #"{"city":"Paris"}"#)
        XCTAssertEqual(rows.first?.activity.response, #"{"temp":18}"#)
    }

    func test_kagentEvents_askUsersWaitingResult_isNotStreamedAsTheCallsResult() {
        // Given: the result `ask_user` gives at once to say that it waits for the user.
        let waiting = A2APart.data(A2ADataPart(
            data: .object([
                "id": .string("call-ask"),
                "name": .string(KagentTurnEventMapper.askUserToolName),
                "response": .object(["status": .string("pending")]),
            ]),
            mediaType: "",
            metadata: [KagentTurnEventMapper.partTypeKey: .string("function_response")]
        ))

        // When
        let events = KagentChatViewModel.kagentEvents(from: .part(id: "art-ask", part: waiting))

        // Then: as in a reloaded task, the call still has no result.
        XCTAssertEqual(events, [])
    }

    // MARK: - Helpers

    private func toolCallFrames() -> [String] {
        let task = A2AFixtures.taskID
        let update = #"{"artifactUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "artifact": "#
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_WORKING"}}}"#
        let call = update + #"{"artifactId": "art-call", "parts": [{"data": "#
            + #"{"id": "call_1", "name": "get_weather", "args": {"city": "Paris"}}, "#
            + #""metadata": {"kagent.dev/a2a/part-type": "function_call"}}]}}}"#
        let result = update + #"{"artifactId": "art-result", "parts": [{"data": "#
            + #"{"id": "call_1", "name": "get_weather", "response": {"temp": 18}}, "#
            + #""metadata": {"kagent.dev/a2a/part-type": "function_response"}}]}}}"#
        let completed = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"#
        return [taskStarted, call, result, completed].map(A2AFixtures.result)
    }

    private func toolRows(in viewModel: KagentChatViewModel) -> [KagentChatToolRow] {
        viewModel.blocks.compactMap { block in
            if case .tool(let row) = block { return row }
            return nil
        }
    }

    private func makeViewModel() -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "kagent", supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let repository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent, session: Self.session, conversation: nil,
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
