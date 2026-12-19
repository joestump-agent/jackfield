//
//  KagentChatViewModelQuestionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The questions a kagent agent asks with `ask_user`: asked when the turn parks, answered to the
/// task that waits, and offered again when the session is read back.
@MainActor
final class KagentChatViewModelQuestionTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    private let answeredTranscript = ["user:Ask me", "tool:ask_user:done", "user:Oslo", "agent:Oslo it is."]
    private let call = KagentToolActivity(
        id: "ask/0", callID: "call-ask", name: "ask_user", arguments: #"{"questions":[]}"#, response: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
    }

    override func tearDown() async throws {
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Asking

    func test_turnThatAsks_presentsTheQuestion_insteadOfReportingAnUnsupportedEnding() async {
        // Given
        let sut = makeSUT(session: session)

        // When
        await ask(KagentTurnFixtures.singleRequest, in: sut)

        // Then
        XCTAssertEqual(sut.pendingQuestion, KagentTurnFixtures.singleRequest)
        XCTAssertTrue(sut.isQuestionPresented)
        XCTAssertTrue(sut.isWaitingForAnswer)
        XCTAssertEqual(sut.currentQuestion?.prompt, "Which city?")
        XCTAssertEqual(sut.currentQuestion?.allowsFreeText, true)
        XCTAssertNil(sut.questionProgress)
        XCTAssertFalse(sut.blocks.contains { block in
            if case .notice = block { return true }
            return false
        })
        // A new message would leave the turn parked for good.
        sut.send(.draftChanged("Never mind"))
        XCTAssertFalse(sut.canSend)
    }

    // MARK: - Answering

    func test_submittedAnswer_goesToTheTaskThatAsked_andTheReplyFollowsIt() async {
        // Given
        let sut = makeSUT(session: session)
        await ask(KagentTurnFixtures.singleRequest, in: sut)
        var result = call
        result.response = #"{"result":"Oslo"}"#
        repository.willStream(events: [
            .toolResult(KagentToolActivity(
                id: "result/0", callID: "call-ask", name: "ask_user", arguments: "", response: result.response
            )),
            .textReplaced(id: "reply", text: "Oslo it is."),
            .finished(.completed)
        ])

        // When
        sut.send(.submitted(["  Oslo  "]))
        await waitUntil { sut.phase == .idle && sut.blocks.count == 4 }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "answerQuestion"])
        XCTAssertEqual(repository.recordedAnswers, [ScriptedKagentRepository.AnsweredQuestion(
            sessionID: session.id, agentID: agent.id, request: KagentTurnFixtures.singleRequest,
            answers: [.answered(["Oslo"])]
        )])
        XCTAssertNil(sut.pendingQuestion)
        XCTAssertFalse(sut.isQuestionPresented)
        XCTAssertEqual(sut.blocks.map(Self.label), answeredTranscript)
    }

    func test_requestWithSeveralQuestions_asksThemOneAtATime_andAnswersThemTogether() async {
        // Given
        let sut = makeSUT(session: session)
        await ask(KagentTurnFixtures.request, in: sut)
        XCTAssertEqual(sut.questionProgress?.number, 1)
        XCTAssertEqual(sut.questionProgress?.count, 2)
        XCTAssertEqual(sut.currentQuestion?.allowsMultipleChoices, false)
        repository.willStream(events: [.finished(.completed)])

        // When: the first answer only moves on to the second question.
        sut.send(.submitted(["green"]))

        // Then
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertTrue(sut.isQuestionPresented)
        XCTAssertEqual(sut.currentQuestion?.prompt, "Which toppings would you like?")
        XCTAssertEqual(sut.currentQuestion?.allowsMultipleChoices, true)
        XCTAssertEqual(sut.questionProgress?.number, 2)

        // When
        sut.send(.submitted(["cheese", "basil"]))
        await waitUntil { sut.phase == .idle && !repository.recordedAnswers.isEmpty }

        // Then
        XCTAssertEqual(
            repository.recordedAnswers.first?.answers, [.answered(["green"]), .answered(["cheese", "basil"])]
        )
        XCTAssertEqual(sut.blocks.last?.text, "green\ncheese, basil")
    }

    func test_skippedQuestion_stillTakesItsPlaceInTheAnswer() async {
        // Given
        let sut = makeSUT(session: session)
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
        await ask(KagentTurnFixtures.singleRequest, in: sut)

        // When
        sut.send(.submitted(["   "]))

        // Then
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertEqual(sut.pendingQuestion, KagentTurnFixtures.singleRequest)
    }

    func test_callRepeatedByTheResumedTurn_isTheRowAlreadyShown() async {
        // Given: the answered turn's stream repeats the call it resumed from, as a task snapshot does.
        let sut = makeSUT(session: session)
        await ask(KagentTurnFixtures.singleRequest, in: sut)
        let result = KagentToolActivity(
            id: "result/0", callID: "call-ask", name: "ask_user", arguments: "", response: #"{"result":"Oslo"}"#
        )
        repository.willStream(events: [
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
        await ask(KagentTurnFixtures.singleRequest, in: sut)

        // When
        sut.send(.stopTapped)
        await waitUntil { !repository.recordedCancelledRuns.isEmpty }

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns, [ScriptedKagentRepository.CancelledRun(
            sessionID: session.id, agentID: agent.id, taskID: KagentTurnFixtures.taskID
        )])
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

    // MARK: - Reading a session back

    func test_sessionThatEndsOnAQuestion_offersIt_withoutAskingUnprompted() async {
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
        XCTAssertFalse(sut.isQuestionPresented)
        XCTAssertTrue(sut.isWaitingForAnswer)
        XCTAssertEqual(sut.blocks.map(Self.label), ["user:Ask me", "tool:ask_user:running"])
        XCTAssertEqual(toolOutcomes(in: sut), [.running])

        // When
        sut.send(.answerTapped)

        // Then
        XCTAssertTrue(sut.isQuestionPresented)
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

    // MARK: - Calls of a turn that is over

    func test_callOfAnEarlierWaitingTurn_isOver_whileTheWaitingTurnsCallStillRuns() async {
        // Given: two turns asked, and only the second still waits.
        let later = KagentToolActivity(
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
        let search = KagentToolActivity(id: "a/0", callID: "", name: "search", arguments: "{}", response: nil)
        repository.willStream(events: [.taskStarted(id: "task-1"), .toolCall(search)], keepingStreamOpen: true)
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
            .toolCall(KagentToolActivity(id: "b/0", callID: "", name: "search", arguments: "{}", response: nil)),
            .toolResult(KagentToolActivity(id: "c/0", callID: "", name: "search", arguments: "", response: "4")),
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
            .thoughtReplaced(id: "a/thought", text: "Let me "),
            .thoughtAppended(id: "a/thought", text: "check."),
            .textReplaced(id: "a", text: "It is 4."),
            .finished(.completed)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("What is 2 + 2?"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(Array(sut.blocks.dropFirst()), [
            .thought(id: "a/thought", text: "Let me check."),
            .agentText(id: "a", text: "It is 4.", isStreaming: false)
        ])
    }

    // MARK: - Private

    /// Runs a turn that calls `ask_user` and parks on `request`.
    private func ask(_ request: KagentQuestionRequest, in sut: KagentChatViewModel) async {
        repository.willStream(events: [.taskStarted(id: request.taskID), .toolCall(call), .questionAsked(request)])
        sut.send(.draftChanged("Ask me"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.pendingQuestion != nil }
    }

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func toolOutcomes(in sut: KagentChatViewModel) -> [AgentToolCallState.Outcome] {
        sut.blocks.compactMap { block in
            if case .tool(let row) = block { return row.callState.outcome }
            return nil
        }
    }

    private static func label(_ block: KagentChatBlock) -> String {
        switch block {
        case .userMessage(_, let text, _): "user:\(text)"
        case .agentText(_, let text, _, _, _): "agent:\(text)"
        case .thought(_, let text): "thought:\(text)"
        case .tool(let row): "tool:\(row.activity.name):\(row.activity.response == nil ? "running" : "done")"
        case .a2ui(let batch): "a2ui:\(batch.id)"
        case .notice: "notice"
        }
    }

    /// Yields until `condition` holds, or fails the test after a bound.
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
