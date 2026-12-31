//
//  ScriptedA2ARepositoryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The `A2ARepository` double the agent chat tests run over: what a test scripts in the chat's
/// own events reaches the chat as the events the real client maps a stream to, and what the
/// chat sends is recorded as the A2A message it was sent as.
@MainActor
/// Safety: each test builds its own double and reads it on the main actor; the double guards its
/// stored scripts with its lock against the engine's tasks.
final class ScriptedA2ARepositoryTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    private let call = AgentToolActivity(
        id: "c/0", callID: "call-1", name: "search", arguments: #"{"q":"oslo"}"#, response: nil
    )
    private let result = AgentToolActivity(
        id: "c/0", callID: "call-1", name: "search", arguments: #"{"q":"oslo"}"#,
        response: #"{"t":4}"#
    )
    /// What the wire makes of the scripted call and result: two parts of one artifact, each named
    /// by its place in it. A result's payload is its arguments too, as the wire carries only that.
    private var placedCall: AgentToolActivity {
        AgentToolActivity(
            id: "task-1/c/0", callID: "call-1", name: "search", arguments: #"{"q":"oslo"}"#, response: nil
        )
    }
    /// The A2UI batch the scripted turn carries, under the id of a round of calls.
    private var batch: A2UIBatch {
        A2UIBatch(
            id: "a/0", messages: [KagentTurnFixtures.a2uiJSON(KagentTurnFixtures.createSurface("orders"))],
            surfaceIDs: ["orders"], deletedSurfaceIDs: []
        )
    }
    private var placedResult: AgentToolActivity {
        AgentToolActivity(
            id: "task-1/c/1", callID: "call-1", name: "search", arguments: #"{"t":4}"#, response: #"{"t":4}"#
        )
    }
    private let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
    private let usage = TokenUsage(promptTokens: 12, completionTokens: 34, totalTokens: 46)

    // MARK: - Tests — Turn events through the real bridge

    func test_startTurn_scriptedEvents_reachTheChatThroughTheRealMapping() async throws {
        // Given: a turn that touches every event the chat reads, except a question and a failure.
        let repository = ScriptedA2ARepository()
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-1", contextID: "ctx-1"),
            .stateChanged(.working),
            .statusTimestamp(timestamp),
            .thoughtReplaced(id: "a/0", text: "Let me look that up."),
            .textReplaced(id: "a/1", text: "It is 4 degrees."),
            .toolCall(call),
            .toolResult(result),
            .a2ui(batch),
            .usageReported(usage),
            .finished(.completed),
        ])

        // When
        let events = await bridgedEvents(of: repository, contextID: "ctx-1")

        XCTAssertEqual(events.first, .taskStarted(id: "task-1", contextID: "ctx-1"))
        XCTAssertEqual(events.last, .finished(.completed))
        XCTAssertTrue(events.contains(.stateChanged(.working)))
        XCTAssertTrue(events.contains(.statusTimestamp(timestamp)))
        XCTAssertTrue(events.contains(.usageReported(usage)))
        // The wire says a thought is a text part marked as thinking; the chat tells it by its id.
        var thoughtIDs: [String] = []
        let thoughts = events.compactMap { event -> String? in
            if case .textReplaced(let id, let text) = event, id.hasSuffix("/thought") {
                thoughtIDs.append(id)
                return text
            }
            return nil
        }
        XCTAssertEqual(thoughts, ["Let me look that up."])
        XCTAssertEqual(thoughtIDs, ["task-1/a/thought"])
        let texts = events.compactMap { event -> String? in
            if case .textReplaced(let id, let text) = event, !id.hasSuffix("/thought") { return text }
            return nil
        }
        XCTAssertEqual(texts, ["It is 4 degrees."])
        let calls = events.compactMap { event -> AgentToolActivity? in
            if case .toolCall(let activity) = event { return activity }
            return nil
        }
        XCTAssertEqual(calls, [placedCall])
        let results = events.compactMap { event -> AgentToolActivity? in
            if case .toolResult(let activity) = event { return activity }
            return nil
        }
        XCTAssertEqual(results, [placedResult])
        let surfaces = events.compactMap { event -> [String]? in
            if case .a2ui(let shown) = event { return shown.surfaceIDs }
            return nil
        }
        XCTAssertEqual(surfaces, [["orders"]])
    }

    func test_startTurn_newChat_firstFrameNamesTheContextTheTestNamed() async throws {
        // Given: a new chat's first message is sent with no context; the server names one.
        let repository = ScriptedA2ARepository()
        repository.willNameContext("ctx-9")
        repository.willStream(agentEvents: [.taskStarted(id: "task-1", contextID: ""), .finished(.completed)])

        // When
        let events = await streamEvents(of: repository, contextID: "")

        // Then
        XCTAssertEqual(events.first, .taskStarted(id: "task-1", contextID: "ctx-9"))
        XCTAssertEqual(repository.recordedTurns.map(\.contextID), [""])
    }

    func test_startTurn_question_isTheStatusMessageTheBridgeReadsTheRequestFrom() async throws {
        // Given
        let repository = ScriptedA2ARepository()
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-1", contextID: "ctx-1"), .questionAsked(KagentTurnFixtures.request)
        ])

        // When
        let events = await bridgedEvents(of: repository, contextID: "ctx-1")

        // Then
        let questions = events.compactMap { event -> KagentQuestionRequest? in
            if case .questionAsked(let request) = event { return request }
            return nil
        }
        XCTAssertEqual(questions, [KagentTurnFixtures.request])
    }

    func test_startTurn_failure_isTheStreamsError_asTheChatReadsIt() async throws {
        // Given
        let repository = ScriptedA2ARepository()
        repository.willStream(agentEvents: [.taskStarted(id: "task-1", contextID: "ctx-1"), .failed(.unavailable)])

        // When
        let events = await bridgedEvents(of: repository, contextID: "ctx-1")

        // Then
        XCTAssertEqual(events.last, .failed(.unavailable))
    }

    func test_startTurn_cancelledTurn_endsTheStreamWithoutAFailure() async throws {
        // Given
        let repository = ScriptedA2ARepository()
        repository.willStream(agentEvents: [.taskStarted(id: "task-1", contextID: "ctx-1"), .failed(.cancelled)])

        // When
        let events = await bridgedEvents(of: repository, contextID: "ctx-1")

        // Then
        XCTAssertEqual(events, [.taskStarted(id: "task-1", contextID: "ctx-1")])
    }

    func test_startTurn_streamThatClosesMidReply_readsAsAnInterruptedTurn() async throws {
        // Given: the client reports a stream that closed while the task was still going as the
        // task's last state; the chat reads that as a cut-off turn.
        let repository = ScriptedA2ARepository()
        repository.willStream(events: [.taskStarted(id: "task-1", contextID: "ctx-1"), .finished(.working)])

        // When
        let events = await bridgedEvents(of: repository, contextID: "ctx-1")

        // Then
        XCTAssertEqual(events.last, .finished(.interrupted))
    }

    func test_startTurn_interruptedTurn_isReportedInTheStateTheTaskWasLastSeenIn() async throws {
        // Given: the wire has no interrupted state. A stream that closes with the task unsettled
        // ends with the task in the state it was last seen in, and the chat reads that as cut off.
        let repository = ScriptedA2ARepository()
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-1", contextID: "ctx-1"), .stateChanged(.working), .finished(.interrupted)
        ])

        // When
        let events = await bridgedEvents(of: repository, contextID: "ctx-1")

        // Then
        XCTAssertEqual(events.suffix(2), [.stateChanged(.working), .finished(.interrupted)])
    }

    // MARK: - Tests — Stored tasks

    func test_listTasks_scriptedContexts_areTheTasksTheChatListGroups() async throws {
        // Given
        let repository = ScriptedA2ARepository()
        let updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        repository.willList(sessions: [
            A2AContextSummary(
                id: "ctx-1", agentID: "kagent/coder", name: "Oslo weather", state: .ready, updatedAt: updatedAt,
                failureMessage: nil
            )
        ])

        // When
        let chats = try await A2AChatListUseCase(repository: repository).execute()

        // Then
        XCTAssertEqual(chats.map(\.contextID), ["ctx-1"])
        XCTAssertEqual(chats.map(\.suggestedTitle), ["Oslo weather"])
        XCTAssertEqual(chats.map(\.newestTimestamp), [updatedAt])
    }

    func test_listTasks_scriptedTranscript_isReadBackAsTheEntriesItWasWrittenFrom() async throws {
        // Given
        let repository = ScriptedA2ARepository()
        let entries: [AgentTranscriptEntry] = [
            .message(id: "u-1", role: .user, text: "Hello"),
            .message(id: "task-1/a", role: .agent, text: "Hi", usage: usage),
            .turnEnded(id: "task-1", state: .completed)
        ]
        repository.willLoad(transcript: entries, for: session.id, lastActivityAt: timestamp)

        // When
        let transcript = try await ScriptedA2ARepositoryTests.loadTranscript(repository, contextID: session.id)

        // Then: the user's message, the reply with its usage, and the activity the server reports.
        // A reply the script gave no time is dated when its task reached its state, which is the
        // activity the server reports for the session; a user's message is not.
        XCTAssertEqual(transcript.entries.first, .message(id: "u-1", role: .user, text: "Hello"))
        XCTAssertEqual(
            transcript.entries.last, .message(id: "task-1/a", role: .agent, text: "Hi", sentAt: timestamp, usage: usage)
        )
        XCTAssertEqual(transcript.lastActivityAt, timestamp)
    }

    // MARK: - Tests — Answers

    func test_answeringAQuestion_sendsTheAnswerAsTheNextTurnWithTheAnswerMetadata() async throws {
        // Given: a chat parked on a question over the double.
        let repository = ScriptedA2ARepository()
        repository.willServe(agentID: agent.id)
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-1", contextID: "ctx-1"), .questionAsked(KagentTurnFixtures.singleRequest),
            .finished(.inputRequired)
        ])
        repository.willSubscribe(agentEvents: [.finished(.completed)])
        let sut = makeSUT(repository)
        sut.send(.draftChanged("Ask me"))
        sut.send(.sendTapped)
        await waitUntil { sut.isWaitingForAnswer }

        // When
        sut.send(A2ATurnEngine.QuestionEvent.submitted(["Oslo"]))
        await waitUntil { repository.recordedAnswers.count == 1 }

        // Then: the answer is the next turn of the asking task, sent under the context, with
        // the request's id and one entry per question under the human-in-the-loop extension.
        let answer = try XCTUnwrap(repository.recordedAnswers.first)
        XCTAssertEqual(answer.contextID, "ctx-1")
        XCTAssertEqual(answer.request.id, KagentTurnFixtures.requestID)
        XCTAssertEqual(answer.request.taskID, "task-1")
        XCTAssertEqual(answer.answers, [.answered(["Oslo"])])
        let turn = try XCTUnwrap(repository.recordedTurns.last)
        XCTAssertEqual(turn.contextID, "ctx-1")
        for (key, value) in KagentTurnEventMapper.answerMetadata(
            requestID: KagentTurnFixtures.requestID, answers: [["Oslo"]]
        ) {
            XCTAssertEqual(turn.metadata[key], value)
        }
    }

    // MARK: - Private

    private func makeSUT(_ repository: ScriptedA2ARepository) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, a2aRepository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// The events of the turn's stream as the client delivers them.
    private func streamEvents(of repository: ScriptedA2ARepository, contextID: String) async -> [A2ATurnEvent] {
        let message = A2AMessage(messageID: "m-1", contextID: contextID, text: "Hello")
        let stream = try? await repository.startTurn(A2ASendRequest(message))
        var events: [A2ATurnEvent] = []
        guard let stream else { return events }
        for await event in stream.events { events.append(event) }
        return events
    }

    /// The events of the turn's stream as the chat reads them, through the real bridge.
    private func bridgedEvents(of repository: ScriptedA2ARepository, contextID: String) async -> [AgentTurnEvent] {
        let request = A2ASendRequest(A2AMessage(messageID: "m-1", contextID: contextID, text: "Hello"))
        guard let stream = try? await repository.startTurn(request) else { return [] }
        var events: [AgentTurnEvent] = []
        for await event in A2ATask.agentTurnStream(from: stream).events { events.append(event) }
        return events
    }

    /// The transcript the chat reads from a context's tasks, through the real mapping.
    private static func loadTranscript(
        _ repository: ScriptedA2ARepository, contextID: String
    ) async throws -> AgentTranscript {
        var query = A2ATaskQuery()
        query.contextID = contextID
        query.includeArtifacts = true
        let tasks = try await repository.listTasks(query)
        return AgentTranscript(
            entries: tasks.flatMap(KagentTurnEventMapper.entries(for:)),
            lastActivityAt: tasks.compactMap { $0.status.timestamp }.max()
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
        XCTAssertTrue(condition(), "The engine did not reach the expected state", file: file, line: line)
    }
}
