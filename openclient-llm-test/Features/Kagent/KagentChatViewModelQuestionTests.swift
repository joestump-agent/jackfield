//
//  KagentChatViewModelQuestionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The human-in-the-loop plugin: a turn that parks on an `ask_user` question, the question shown
/// one at a time, and the answers sent back under the extension's key once the last is in.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class KagentChatViewModelQuestionTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var transport: MockA2ATransport!
    private var agent: KagentAgentSummary!
    private var conversationsRepository: MockConversationRepository!

    private static let session = KagentSessionSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-questions.test")!)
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

    func test_turnThatAsksAQuestion_parksTheChatOnIt() async throws {
        // Given: a turn whose agent message carries an ask_user request and ends input-required.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: questionTurnFrames()))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.isWaitingForAnswer }

        // Then: the chat is parked on the question, shown one at a time.
        let request = try XCTUnwrap(viewModel.pendingQuestion)
        XCTAssertEqual(request.id, "req-1")
        XCTAssertEqual(request.taskID, A2AFixtures.taskID)
        XCTAssertEqual(request.questions.count, 2)
        XCTAssertEqual(request.questions.first?.prompt, "Which route?")
        let current = try XCTUnwrap(viewModel.currentQuestion)
        XCTAssertEqual(current.content.prompt, "Which route?")
        XCTAssertEqual(viewModel.questionProgress?.number, 1)
        XCTAssertEqual(viewModel.questionProgress?.count, 2)
    }

    func test_answeringEveryQuestion_sendsThemUnderTheExtension() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: questionTurnFrames()))
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: answerTurnFrames()))
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.isWaitingForAnswer }

        // When: the first question is answered, then the second, which sends them both.
        viewModel.send(KagentChatViewModel.QuestionEvent.submitted(["Fast"]))
        await waitUntil { viewModel.questionAnswers.count == 1 }
        viewModel.send(KagentChatViewModel.QuestionEvent.submitted(["By the coast"]))
        await waitUntil { viewModel.phase == .idle && transport.requests(for: "SendStreamingMessage").count == 2 }

        // Then: the answer turn was sent with the request's id and one entry per question.
        let sends = transport.requests(for: "SendStreamingMessage")
        XCTAssertEqual(sends.count, 2)
        let answerEnvelope = try XCTUnwrap(sends.last?.envelope)
        guard case .object(let message)? = answerEnvelope.parameter("message") else {
            return XCTFail("Expected a message")
        }
        XCTAssertEqual(message["taskId"], .string(A2AFixtures.taskID))
        guard case .object(let metadata)? = message["metadata"],
              case .object(let hitl)? = metadata[KagentTurnEventMapper.humanInputExtensionURI]
        else {
            return XCTFail("Expected the HITL metadata")
        }
        XCTAssertEqual(hitl["type"], .string(KagentTurnEventMapper.askUserResponseType))
        XCTAssertEqual(hitl["id"], .string("req-1"))
    }

    func test_skippingAQuestion_stillTakesItsPlaceInTheAnswers() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: questionTurnFrames()))
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: answerTurnFrames()))
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.isWaitingForAnswer }

        // When: the first question is skipped, the second answered.
        viewModel.send(KagentChatViewModel.QuestionEvent.skipped)
        await waitUntil { viewModel.questionAnswers.count == 1 }
        viewModel.send(KagentChatViewModel.QuestionEvent.submitted(["Scenic"]))
        await waitUntil { viewModel.phase == .idle }

        // Then: the skipped question keeps its place with the agent's skip note.
        let sends = transport.requests(for: "SendStreamingMessage")
        let answerEnvelope = try XCTUnwrap(sends.last?.envelope)
        guard case .object(let message)? = answerEnvelope.parameter("message"),
              case .object(let metadata)? = message["metadata"],
              case .object(let hitl)? = metadata[KagentTurnEventMapper.humanInputExtensionURI],
              case .array(let entries)? = hitl["answers"]
        else {
            return XCTFail("Expected the HITL answers")
        }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(
            entries.first,
            .object(["answer": .array([.string(KagentQuestionAnswer.skippedAnswer)])])
        )
    }

    func test_stoppingAWaitingTurn_cancelsTheTask() async throws {
        // Given
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: questionTurnFrames()))
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("cancelled"))))
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.isWaitingForAnswer }

        // When
        viewModel.send(.stopTapped)
        await waitUntil { !transport.requests(for: "CancelTask").isEmpty }

        // Then
        let envelope = try XCTUnwrap(transport.requests(for: "CancelTask").first?.envelope)
        XCTAssertEqual(envelope.stringParameter("id"), A2AFixtures.taskID)
    }

    // MARK: - Helpers

    /// A turn that ends input-required on a two-question ask_user request.
    private func questionTurnFrames() -> [String] {
        let task = A2AFixtures.taskID
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"#
        let questionMessage = #"{"message": {"messageId": "msg-q", "contextId": "ctx-1", "taskId": "\#(task)", "#
            + #""role": "ROLE_AGENT", "parts": [{"text": "Two questions", "mediaType": "text/plain"}], "#
            + #""metadata": {"https://kagent.dev/extensions/hitl/v1": {"type": "ask_user_request", "#
            + #""id": "req-1", "questions": [{"question": "Which route?", "choices": ["Fast", "Scenic"], "#
            + #""multiple": false}, {"question": "Which color?", "choices": ["Blue", "Red"], "multiple": false}]}}, "#
            + #""extensions": ["https://kagent.dev/extensions/hitl/v1"]}}"#
        let inputRequired = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_INPUT_REQUIRED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"#
        return [taskStarted, questionMessage, inputRequired].map(A2AFixtures.result)
    }

    /// The turn that follows the answers, ending completed with a short reply.
    private func answerTurnFrames() -> [String] {
        let task = A2AFixtures.taskID
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"#
        let reply = #"{"artifactUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""artifact": {"artifactId": "art-2", "name": "Reply", "parts": [{"text": "On it."}]}}}"#
        let completed = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:31:00.000Z"}}}"#
        return [taskStarted, reply, completed].map(A2AFixtures.result)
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