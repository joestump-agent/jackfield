//
//  A2ATurnEngineRefreshTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Opening a chat the device holds a copy of: the saved rows stay on screen while the server is
/// asked for its transcript, and a message sent meanwhile is not lost when that transcript lands.
@MainActor
final class A2ATurnEngineRefreshTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var conversations: MockConversationRepository!
    private var background: MockStreamingBackgroundUseCase!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let contextID = "ctx-1"

    private let serverTranscript: [AgentTranscriptEntry] = [
        .message(id: "user-1", role: .user, text: "Find it"),
        .message(id: "reply-1", role: .agent, text: "Found it"),
        .message(id: "user-2", role: .user, text: "Sent from the Mac"),
        .message(id: "reply-2", role: .agent, text: "Answered there")
    ]

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        conversations = MockConversationRepository()
        background = MockStreamingBackgroundUseCase()
    }

    override func tearDown() async throws {
        repository = nil
        conversations = nil
        background = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Saved rows

    func test_open_withSavedMessages_showsThemUntilTheServersTranscriptLands() async {
        // Given
        repository.willLoad(transcript: serverTranscript, for: contextID)
        repository.willHoldTranscript()
        let sut = makeSavedChat()

        // When
        sut.send(.viewAppeared)

        // Then: the rows are there at once, and no moment of the load is without them.
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it"])
        await waitUntil { showsRows(sut) && sut.transcript == .refreshing }
        await waitUntil { showsRows(sut) && repository.recordedCalls == ["listTasks"] }
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it"])

        // And: the server's transcript replaces them.
        repository.releaseTranscript()
        await waitUntil { showsRows(sut) && sut.transcript == .loaded }
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it", "Sent from the Mac", "Answered there"])
    }

    func test_open_offline_keepsTheSavedRowsBesideTheFailure() async {
        // Given
        repository.willFailTranscript(with: .transportFailure)
        repository.willHoldTranscript()
        let sut = makeSavedChat()

        // When
        sut.send(.viewAppeared)
        await waitUntil { showsRows(sut) && sut.transcript == .refreshing }
        repository.releaseTranscript()
        await waitUntil { showsRows(sut) && isFailed(sut) }

        // Then
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it"])

        // And: Retry keeps them too.
        repository.willHoldTranscript()
        sut.send(.transcriptRetryTapped)
        XCTAssertEqual(sut.transcript, .refreshing)
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it"])
    }

    func test_open_withoutSavedMessages_stillLoads() async {
        // Given
        repository.willLoad(transcript: serverTranscript, for: contextID)
        repository.willHoldTranscript()
        let sut = makeSavedChat(messages: [])

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loading }

        // Then: there is nothing to write under yet.
        sut.send(.draftChanged("Hello"))
        XCTAssertFalse(sut.canSend)
    }

    // MARK: - Tests — Sending during the refresh

    func test_messageSentDuringTheRefresh_staysAfterTheServersTranscript() async throws {
        // Given: a refresh in flight, whose answer does not know the message.
        repository.willLoad(transcript: serverTranscript, for: contextID)
        let sut = await makeRefreshingChat()
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-9", contextID: contextID), .textReplaced(id: "a", text: "Here"),
            .finished(.completed)
        ])

        // When
        sut.send(.draftChanged("And now?"))
        XCTAssertTrue(sut.canSend)
        sut.send(.sendTapped)

        // Then: it shows at once, and waits for the refresh.
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it", "And now?"])
        XCTAssertEqual(sut.draft, "")
        await settle()
        XCTAssertEqual(repository.recordedCalls, ["listTasks"])

        // When: the server's transcript lands.
        repository.releaseTranscript()
        await waitUntil { sut.phase == .idle }

        // Then: it replaced the saved rows, and the message and its reply follow it, sent once.
        let expected = ["Find it", "Found it", "Sent from the Mac", "Answered there", "And now?", "Here"]
        XCTAssertEqual(texts(in: sut), expected)
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["And now?"])
        XCTAssertEqual(repository.recordedTurns.map(\.contextID), [contextID])
        await sut.mirrorTask?.value
        XCTAssertEqual(conversations.conversations.first?.messages.map(\.content), expected)
    }

    func test_messageSentDuringARefreshThatFails_isSentAfterIt() async {
        // Given
        repository.willFailTranscript(with: .transportFailure)
        let sut = await makeRefreshingChat()
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-9", contextID: contextID), .textReplaced(id: "a", text: "Here"),
            .finished(.completed)
        ])
        send("And now?", in: sut)

        // When
        repository.releaseTranscript()
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertTrue(isFailed(sut))
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it", "And now?", "Here"])
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["And now?"])
    }

    func test_messageSentDuringTheRefresh_ofAChatThatWaitsForAnAnswer_returnsToTheComposer() async {
        // Given: only the server's copy says that the last turn asked something.
        repository.willLoad(transcript: [
            .message(id: "user-1", role: .user, text: "Find it"),
            .questionAsked(KagentTurnFixtures.singleRequest)
        ], for: contextID)
        let sut = await makeRefreshingChat()
        send("And now?", in: sut)

        // When
        repository.releaseTranscript()
        await waitUntil { sut.transcript == .loaded }
        await settle()

        // Then: a message would leave the question parked, so it was not sent and is not lost.
        XCTAssertTrue(sut.isWaitingForAnswer)
        XCTAssertTrue(sut.isQuestionPresented)
        XCTAssertEqual(sut.draft, "And now?")
        XCTAssertEqual(texts(in: sut), ["Find it"])
        XCTAssertTrue(repository.recordedTurns.isEmpty)
    }

    func test_messageSentDuringTheRefresh_ofAChatStillRunning_returnsToTheComposer() async {
        // Given
        repository.willLoad(transcript: [
            .message(id: "user-1", role: .user, text: "Find it"), .turnRunning(taskID: "task-9")
        ], for: contextID)
        repository.willSubscribe(events: [], keepingStreamOpen: true)
        let sut = await makeRefreshingChat()
        send("And now?", in: sut)

        // When
        repository.releaseTranscript()
        await waitUntil { repository.recordedSubscribedTaskIDs == ["task-9"] }

        // Then: the chat follows the run, and the message can still replace it.
        XCTAssertTrue(sut.isTurnActive)
        XCTAssertEqual(sut.draft, "And now?")
        XCTAssertTrue(repository.recordedTurns.isEmpty)
    }

    func test_messageSentDuringARefreshRefusedAsSignedOut_returnsToTheComposer() async {
        // Given
        repository.willFailTranscript(with: .authenticationRequired)
        let sut = await makeRefreshingChat()
        send("And now?", in: sut)

        // When
        repository.releaseTranscript()
        await waitUntil { sut.session == nil }
        await settle()

        // Then
        XCTAssertEqual(sut.draft, "And now?")
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertTrue(repository.recordedTurns.isEmpty)
    }

    func test_messageStoppedDuringTheRefresh_keepsItsRowAndIsNotSent() async {
        // Given
        repository.willLoad(transcript: serverTranscript, for: contextID)
        let sut = await makeRefreshingChat()
        send("And now?", in: sut)

        // When
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }
        repository.releaseTranscript()
        await waitUntil { sut.transcript == .loaded }
        await settle()

        // Then
        XCTAssertEqual(
            texts(in: sut), ["Find it", "Found it", "Sent from the Mac", "Answered there", "And now?"]
        )
        XCTAssertTrue(repository.recordedTurns.isEmpty)
    }

    func test_messageHeldWhenTheBackgroundTimeEnds_returnsToTheComposer() async {
        // Given
        repository.willLoad(transcript: serverTranscript, for: contextID)
        let sut = await makeRefreshingChat()
        send("And now?", in: sut)

        // When
        background.expire()
        repository.releaseTranscript()
        await waitUntil { sut.transcript == .loaded }
        await settle()

        // Then
        XCTAssertEqual(sut.draft, "And now?")
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertTrue(repository.recordedTurns.isEmpty)
    }

    func test_retryDuringATurn_isDisabledAndReadsNothingOverIt() async {
        // Given: a load that failed, and a turn sent under the saved rows.
        repository.willFailTranscript(with: .transportFailure)
        let sut = await makeRefreshingChat()
        repository.releaseTranscript()
        await waitUntil { isFailed(sut) }
        XCTAssertTrue(sut.canRetryTranscript)
        repository.willStream(
            agentEvents: [.taskStarted(id: "task-9", contextID: contextID)], keepingStreamOpen: true
        )
        send("And now?", in: sut)
        await waitUntil { sut.phase == .streaming }

        // When
        XCTAssertFalse(sut.canRetryTranscript)
        sut.send(.transcriptRetryTapped)
        await settle()

        // Then
        XCTAssertEqual(repository.recordedCalls.filter { $0 == "listTasks" }.count, 1)
        XCTAssertEqual(texts(in: sut), ["Find it", "Found it", "And now?"])
    }

    // MARK: - Helpers

    /// A chat the Chats history opened: its conversation holds a copy of the transcript, and its
    /// binding names the context.
    private func makeSavedChat(messages: [ChatMessage]? = nil) -> A2ATurnEngine {
        let conversation = Conversation(
            title: "Saved chat", modelId: Conversation.agentModelID(for: agent.id),
            messages: messages ?? [
                ChatMessage(role: .user, content: "Find it", timestamp: .now, agentSourceID: "user-1"),
                ChatMessage(role: .assistant, content: "Found it", timestamp: .now, agentSourceID: "reply-1")
            ]
        )
        conversations.conversations = [conversation]
        conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: conversation.id, agentID: agent.id, sessionID: nil, contextID: contextID
            )
        ]
        return A2ATurnEngine(
            agent: agent, conversation: conversation, a2aRepository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: background,
            conversationRepository: conversations, isSignedIn: { true }
        )
    }

    /// The same chat with its transcript read in flight, until `releaseTranscript()`.
    private func makeRefreshingChat() async -> A2ATurnEngine {
        repository.willHoldTranscript()
        let sut = makeSavedChat()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .refreshing && repository.recordedCalls == ["listTasks"] }
        return sut
    }

    private func send(_ text: String, in sut: A2ATurnEngine) {
        sut.send(.draftChanged(text))
        sut.send(.sendTapped)
    }

    /// The user's and the agent's text rows, without the notices beside them.
    private func texts(in sut: A2ATurnEngine) -> [String] {
        sut.blocks.compactMap { block in
            switch block {
            case .userMessage(_, let text, _), .agentText(_, let text, _, _, _): text
            case .thought, .tool, .a2ui, .notice: nil
            }
        }
    }

    /// Fails the test when a chat with saved messages shows none, which is the full-screen spinner.
    private func showsRows(_ sut: A2ATurnEngine) -> Bool {
        XCTAssertFalse(sut.blocks.isEmpty, "The saved rows left the screen")
        XCTAssertNotEqual(sut.transcript, .loading)
        return true
    }

    private func isFailed(_ sut: A2ATurnEngine) -> Bool {
        if case .failed = sut.transcript { return true }
        return false
    }

    private func settle() async {
        for _ in 0..<200 { await Task.yield() }
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The chat did not reach the expected state", file: file, line: line)
    }
}
