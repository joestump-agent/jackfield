//
//  A2ATurnEngineQuestionTests.swift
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
final class A2ATurnEngineQuestionTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var transport: MockA2ATransport!
    private var conversationsRepository: MockConversationRepository!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )
    private let answeredTranscript = ["user:Ask me", "tool:ask_user:done", "user:Oslo", "agent:Oslo it is."]
    private let call = AgentToolActivity(
        id: "ask/0", callID: "call-ask", name: "ask_user", arguments: #"{"questions":[]}"#, response: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-questions.test")!)
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        transport = nil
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
        XCTAssertTrue(viewModel.isQuestionPresented)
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
        viewModel.send(A2ATurnEngine.QuestionEvent.submitted(["Fast"]))
        await waitUntil { viewModel.questionAnswers.count == 1 }
        viewModel.send(A2ATurnEngine.QuestionEvent.submitted(["By the coast"]))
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
        XCTAssertNil(viewModel.pendingQuestion)
        XCTAssertFalse(viewModel.isQuestionPresented)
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
        viewModel.send(A2ATurnEngine.QuestionEvent.skipped)
        await waitUntil { viewModel.questionAnswers.count == 1 }
        viewModel.send(A2ATurnEngine.QuestionEvent.submitted(["Scenic"]))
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

    func test_skippedQuestion_stillTakesItsPlaceInTheAnswer() async {
        // Given
        let sut = makeSUT(session: session)
        repository.willLoad(transcript: [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.request)
        ], for: session.id)
        await ask(KagentTurnFixtures.request, in: sut)
        repository.willStream(events: [.finished(.completed)])

        // When
        sut.send(.skipped)
        sut.send(.submitted(["olives"]))
        await waitUntil { sut.phase == .idle && !repository.recordedAnswers.isEmpty }

        // Then
        XCTAssertEqual(repository.recordedAnswers.first?.answers, [.skipped, .answered(["olives"])])
    }

    func test_emptyAnswer_isNotAnAnswer() async {
        // Given
        let sut = makeSUT(session: session)
        repository.willLoad(transcript: [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ], for: session.id)
        await ask(KagentTurnFixtures.singleRequest, in: sut)

        // When
        sut.send(.submitted(["   "]))

        // Then: the empty answer changes nothing, and the question still stands.
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "listTasks"])
        XCTAssertEqual(sut.pendingQuestion, KagentTurnFixtures.singleRequest)
    }

    func test_callRepeatedByTheResumedTurn_isTheRowAlreadyShown() async {
        // Given: the answered turn's stream repeats the call it resumed from, as a task snapshot
        // does. Its first frame names the task again, which is what scopes the repeated call to
        // the row the transcript already holds.
        let sut = makeSUT(session: session)
        repository.willLoad(transcript: [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ], for: session.id)
        await ask(KagentTurnFixtures.singleRequest, in: sut)
        let result = AgentToolActivity(
            id: "result/0", callID: "call-ask", name: "ask_user", arguments: "", response: #"{"result":"Oslo"}"#
        )
        repository.willStream(events: [
            .taskStarted(id: KagentTurnFixtures.taskID, contextID: session.id),
            .toolResult(result), .textReplaced(id: "reply", text: "Oslo it is."), .toolCall(call), .toolResult(result),
            .finished(.completed)
        ])

        // When
        sut.send(.submitted(["Oslo"]))
        await waitUntil { sut.phase == .idle && sut.blocks.count >= 4 }

        // Then
        XCTAssertEqual(sut.blocks.map(Self.label), answeredTranscript)
    }

    // MARK: - Stopping

    func test_stopWhileAQuestionWaits_stopsTheParkedRunOnTheServer() async {
        // Given
        let sut = makeSUT(session: session)
        repository.willLoad(transcript: [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ], for: session.id)
        await ask(KagentTurnFixtures.singleRequest, in: sut)

        // When
        sut.send(.stopTapped)
        await waitUntil { !repository.recordedCancelledRuns.isEmpty }

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns.map(\.taskID), [KagentTurnFixtures.taskID])
        XCTAssertNil(sut.pendingQuestion)
        XCTAssertFalse(sut.isQuestionPresented)
        XCTAssertEqual(sut.blocks.last, .notice(.turnEnded(id: sut.blocks.last?.id ?? "", state: .cancelled)))
        // The call that asked is over: its row no longer reads as running.
        XCTAssertEqual(toolOutcomes(in: sut), [.skipped])
        sut.send(.draftChanged("Something else"))
        XCTAssertTrue(sut.canSend)
    }

    func test_newChat_leavesTheQuestionBehind_withoutStoppingItsRun() async {
        // Given
        let sut = makeSUT(session: session)
        await ask(KagentTurnFixtures.singleRequest, in: sut)

        // When
        sut.send(.newChatTapped)

        // Then: the session keeps its parked turn, which History can reopen and answer.
        XCTAssertNil(sut.pendingQuestion)
        XCTAssertFalse(sut.isQuestionPresented)
        XCTAssertTrue(repository.recordedCancelledRuns.isEmpty)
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

    // MARK: - Reading a session back

    func test_sessionThatEndsOnAQuestion_presentsItAutomatically() async {
        // Given
        repository.willLoad(transcript: [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ], for: session.id)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertEqual(sut.pendingQuestion, KagentTurnFixtures.singleRequest)
        XCTAssertTrue(sut.isQuestionPresented)
        XCTAssertTrue(sut.isWaitingForAnswer)
        XCTAssertEqual(sut.blocks.map(Self.label), ["user:Ask me", "tool:ask_user:running"])
        XCTAssertEqual(toolOutcomes(in: sut), [.running])
    }

    func test_dismissingQuestion_keepsItWaiting_andAnswerTappedReopensIt() {
        // Given: a restored question opens automatically.
        let sut = makeSUT(session: session)
        let entries: [AgentTranscriptEntry] = [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ]
        sut.load(entries)
        XCTAssertTrue(sut.isQuestionPresented)

        // When: the sheet is dismissed without an answer.
        sut.send(.dismissed)

        // Then: the question remains pending and the Answer row can reopen it.
        XCTAssertFalse(sut.isQuestionPresented)
        XCTAssertTrue(sut.isWaitingForAnswer)
        XCTAssertEqual(sut.currentQuestion?.content.prompt, "Which city?")

        // When
        sut.send(.answerTapped)

        // Then
        XCTAssertTrue(sut.isQuestionPresented)
    }

    func test_transcriptRefresh_keepsADismissedQuestionLowered() {
        // Given
        let sut = makeSUT(session: session)
        let entries: [AgentTranscriptEntry] = [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ]
        sut.load(entries)
        sut.send(.dismissed)

        // When
        sut.load(entries)

        // Then
        XCTAssertFalse(sut.isQuestionPresented)
        XCTAssertTrue(sut.isWaitingForAnswer)
    }

    func test_transcriptRefresh_keepsAPresentedQuestionPresented() {
        // Given: a waiting question whose sheet is open.
        let sut = makeSUT(session: session)
        let entries: [AgentTranscriptEntry] = [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ]
        sut.load(entries)
        XCTAssertTrue(sut.isQuestionPresented)

        // When
        sut.load(entries)

        // Then: the refresh does not lower it.
        XCTAssertTrue(sut.isQuestionPresented)
        XCTAssertTrue(sut.isWaitingForAnswer)
    }

    func test_transcriptRefreshWhileActive_keepsADismissedQuestionLowered() {
        // Given
        let sut = makeSUT(session: session)
        let entries: [AgentTranscriptEntry] = [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ]
        sut.load(entries)
        sut.send(.dismissed)
        sut.phase = .streaming
        XCTAssertTrue(sut.isTurnActive)

        // When
        sut.load(entries)

        // Then
        XCTAssertTrue(sut.isTurnActive)
        XCTAssertFalse(sut.isQuestionPresented)
        XCTAssertEqual(sut.pendingQuestion, KagentTurnFixtures.singleRequest)
    }

    func test_questionTheConversationWentPast_isANotice_andCannotBeAnswered() async {
        // Given: a later turn followed the parked one.
        repository.willLoad(transcript: [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .questionAsked(KagentTurnFixtures.singleRequest),
            .message(id: "u-2", role: .user, text: "Never mind"),
            .message(id: "a-2", role: .agent, text: "All right.")
        ], for: session.id)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertNil(sut.pendingQuestion)
        XCTAssertEqual(sut.blocks.count, 5)
        XCTAssertEqual(sut.blocks[2], .notice(.questionUnanswered(id: "\(KagentTurnFixtures.requestID)/unanswered")))
        XCTAssertEqual(toolOutcomes(in: sut), [.skipped])
        sut.send(.answerTapped)
        XCTAssertFalse(sut.isQuestionPresented)
    }

    func test_callOfAnEarlierWaitingTurn_isOver_whileTheWaitingTurnsCallStillRuns() async {
        // Given: two turns asked, and only the second still waits.
        let later = AgentToolActivity(
            id: "ask-2/0", callID: "call-ask-2", name: "ask_user", arguments: "{}", response: nil
        )
        repository.willLoad(transcript: [
            .message(id: "u", role: .user, text: "Ask me"),
            .tool(call),
            .message(id: "u-2", role: .user, text: "Ask me again"),
            .tool(later),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ], for: session.id)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertEqual(toolOutcomes(in: sut), [.skipped, .running])
    }

    func test_stoppedTurn_leavesNoCallRunning_andALaterCallIsARowOfItsOwn() async {
        // Given: an agent that gives its calls no id, stopped while its first call ran.
        let search = AgentToolActivity(id: "a/0", callID: "", name: "search", arguments: "{}", response: nil)
        repository.willStream(events: [.taskStarted(id: "task-1", contextID: "task-1"), .toolCall(search)], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Find it"))
        sut.send(.sendTapped)
        await waitUntil { sut.blocks.count == 2 }
        XCTAssertEqual(toolOutcomes(in: sut), [.running])

        // When
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(toolOutcomes(in: sut), [.skipped])

        // When: the next turn calls the same tool.
        repository.willStream(events: [
            .toolCall(AgentToolActivity(id: "b/0", callID: "", name: "search", arguments: "{}", response: nil)),
            .toolResult(AgentToolActivity(id: "c/0", callID: "", name: "search", arguments: "", response: "4")),
            .finished(.completed)
        ])
        sut.send(.draftChanged("Again"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && toolOutcomes(in: sut).count == 2 }

        // Then: the result is the new call's, not the stopped one's.
        XCTAssertEqual(toolOutcomes(in: sut), [.skipped, .completed])
    }

    // MARK: - Thinking

    func test_thinking_isARowOfItsOwn_thatGrowsAsItStreams() async {
        // Given
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "task-1"), .thoughtReplaced(id: "a/thought", text: "Let me "),
            .thoughtAppended(id: "a/thought", text: "check."), .textReplaced(id: "a", text: "It is 4."),
            .finished(.completed)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("What is 2 + 2?"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(Array(sut.blocks.dropFirst()), [
            .thought(id: "task-1/a/thought", text: "Let me check."),
            .agentText(id: "task-1/a", text: "It is 4.", isStreaming: false)
        ])
    }

    // MARK: - Helpers

    /// Runs a turn that calls `ask_user` and parks on `request`. The catch-up load of the turn's
    /// stream has settled by the time it returns, so the rows the chat holds are the ones the
    /// test goes on with.
    private func ask(_ request: KagentQuestionRequest, in sut: A2ATurnEngine) async {
        repository.willStream(events: [.taskStarted(id: request.taskID, contextID: request.taskID), .toolCall(call), .questionAsked(request)])
        sut.send(.draftChanged("Ask me"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.pendingQuestion != nil }
        await waitUntil { sut.transcript == .loaded }
    }

    private func makeSUT(session: A2AContextSummary? = nil) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, a2aRepository: repository, settingsManager: MockSettingsManager(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func toolOutcomes(in sut: A2ATurnEngine) -> [AgentToolCallState.Outcome] {
        sut.blocks.compactMap { block in
            if case .tool(let row) = block { return row.callState.outcome }
            return nil
        }
    }

    private static func label(_ block: AgentChatBlock) -> String {
        switch block {
        case .userMessage(_, let text, _): "user:\(text)"
        case .agentText(_, let text, _, _, _): "agent:\(text)"
        case .thought(_, let text): "thought:\(text)"
        case .tool(let row): "tool:\(row.activity.name):\(row.activity.response == nil ? "running" : "done")"
        case .a2ui(let batch): "a2ui:\(batch.id)"
        case .notice: "notice"
        }
    }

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

    private func makeViewModel() -> A2ATurnEngine {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "kagent", supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let clientRepository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return A2ATurnEngine(
            agent: agent, session: session, conversation: nil,
            a2aRepository: clientRepository, conversationRepository: conversationsRepository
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