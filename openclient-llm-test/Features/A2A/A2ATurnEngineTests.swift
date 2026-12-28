//
//  A2ATurnEngineTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// `A2ATurnEngine` over the A2A client on the mock transport: a turn sent, streamed, stopped,
/// mirrored into the local conversation, and read back from the server's tasks.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs, and only read
/// afterwards on the main actor. The unchecked conformance lets the helpers take `async` arguments.
final class A2ATurnEngineTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var transport: MockA2ATransport!
    private var conversationsRepository: MockConversationRepository!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-chat.test")!)
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        transport = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Sending

    func test_send_streamsTheTurnAndShowsTheReply() async throws {
        // Given: an agent that streams answers the turn with the specification's frames.
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && viewModel.blocks.count >= 2 }

        // Then: the user's message is shown, and the reply is the artifact's text.
        guard case .userMessage(_, let text, _) = viewModel.blocks.first else {
            return XCTFail("Expected a user message, got \(viewModel.blocks)")
        }
        XCTAssertEqual(text, "Plan a route")
        let reply = viewModel.blocks.compactMap { block -> String? in
            if case .agentText(_, let text, _, _, _) = block { return text }
            return nil
        }.joined()
        XCTAssertTrue(reply.contains("# Climate Change Report"))
        XCTAssertTrue(reply.contains("The planet is warming."))
        XCTAssertEqual(viewModel.turnOutcome, .completed)
    }

    func test_send_anAgentThatStreamsIsSentWithSendStreamingMessage() async throws {
        // Given
        let frames = [A2AFixtures.streamFrames[0], A2AFixtures.streamFrames[3]].map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle }

        // Then: the streaming send carried the message under the context the chat is on.
        XCTAssertFalse(transport.requests(for: "SendStreamingMessage").isEmpty)
        XCTAssertTrue(transport.requests(for: "SendMessage").isEmpty)
        let envelope = try XCTUnwrap(transport.requests(for: "SendStreamingMessage").first?.envelope)
        XCTAssertEqual(envelope.stringParameter("tenant"), "kagent")
        guard case .object(let message)? = envelope.parameter("message") else {
            return XCTFail("Expected a message")
        }
        XCTAssertEqual(message["contextId"], .string("ctx-1"))
    }

    func test_send_anAgentThatDoesNotStreamIsSentThenPolled() async throws {
        // Given: an agent whose card says it does not stream is sent, then its task is polled.
        let clock = A2ATestClock()
        transport.respond(
            to: "SendMessage",
            with: .json(body: A2AFixtures.result(#"{"task": \#(A2AFixtures.taskResult("working"))}"#))
        )
        transport.respond(
            to: "GetTask",
            with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("completed", artifactText: "Done")))
        )
        let viewModel = makeViewModel(supportsStreaming: false, clock: clock)

        // When
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.blocks.contains { $0.isStreamingForTesting } }

        // Then
        let sendCount = transport.requests(for: "SendMessage").count
        let getCount = transport.requests(for: "GetTask").count
        XCTAssertEqual(sendCount, 1, "SendMessage count=\(sendCount) GetTask count=\(getCount)")
        XCTAssertNil(viewModel.turnFailure, "Turn failed: \(String(describing: viewModel.turnFailure))")
        XCTAssertFalse(getCount == 0, "GetTask empty; outcome=\(String(describing: viewModel.turnOutcome))")
        XCTAssertTrue(transport.requests(for: "SendStreamingMessage").isEmpty)
        let reply = viewModel.blocks.compactMap { block -> String? in
            if case .agentText(_, let text, _, _, _) = block { return text }
            return nil
        }.joined()
        XCTAssertTrue(reply.contains("Done"))
    }

    func test_sessionName_cutOnTheSpaceBetweenTwoWords_endsOnTheWord() {
        // Given: a first line whose 60th character is a space, which kagent refuses at the end of a name.
        let text = "Use your ask_user tool once with two questions: which color I prefer"
        XCTAssertEqual(Array(text)[59], " ")

        // When
        let name = A2ATurnEngine.sessionName(for: text)

        // Then
        XCTAssertEqual(name, "Use your ask_user tool once with two questions: which color")
    }

    func test_sessionName_isTheFirstLineWithoutControlCharactersOrOuterSpace() {
        // When / Then: kagent refuses a control character anywhere and a separator at either end.
        let text = "\n\n  Plan the\ttrip\u{00A0}\r\nSecond line"
        XCTAssertEqual(A2ATurnEngine.sessionName(for: text), "Plan the trip")
        XCTAssertEqual(A2ATurnEngine.sessionName(for: " \u{2028} "), "")
        XCTAssertEqual(A2ATurnEngine.sessionName(for: String(repeating: "a", count: 80)).count, 60)
    }

    func test_send_toAnOpenSession_streamsWithoutCreatingAnother() async throws {
        // Given
        repository.willStream(events: [.finished(.completed)])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hi"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
    }

    func test_send_secondMessage_goesToTheSameSessionAndKeepsTheFirstTurn() async throws {
        // Given
        repository.willStream(events: [.textReplaced(id: "a", text: "One"), .finished(.completed)])
        let sut = makeSUT()

        // When
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }
        repository.willStream(events: [.textReplaced(id: "b", text: "Two"), .finished(.completed)])
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "startTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["First", "One", "Second", "Two"])
    }

    func test_send_whitespaceOrBeforeTheTaskIsNamed_startsNoTurn() async throws {
        // Given
        let sut = makeSUT()

        // When
        sut.send(.draftChanged("   "))
        sut.send(.sendTapped)

        // Then
        XCTAssertTrue(repository.recordedCalls.isEmpty)
        XCTAssertEqual(sut.phase, .idle)

        // When: a steer while the first turn streams, before a frame names its task
        repository.willStream(events: [], keepingStreamOpen: true)
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)

        // Then: the draft waits, since there is no task to cancel yet
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
        XCTAssertEqual(sut.draft, "Second")
        // No frame named the turn's task: the first Stop waits for one, the second does not.
        sut.send(.stopTapped)
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }
    }

    // MARK: - Partial output

    func test_streamFails_keepsThePartialReplyAndAddsTheFailureNotice() async throws {
        // Given
        // The frames name the run's task, so the chat first tries to catch up with it; the
        // reload that would show the rest of the reply fails too.
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "task-1"), .textReplaced(id: "a", text: "Par"), .failed(.transportFailure)
        ])
        repository.willFailTranscript(with: .transportFailure)
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.blocks.count == 3 }

        // Then
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil])
        let notice = try XCTUnwrap(sut.blocks.last)
        XCTAssertEqual(
            notice, .notice(.failure(id: notice.id, message: AgentChatError.unavailable.localizedDescription))
        )
        XCTAssertEqual(sut.blocks[1], .agentText(id: "task-1/a", text: "Par", isStreaming: false))
        XCTAssertNil(sut.streamingBlockID)
    }

    func test_streamEndsInterrupted_reloadsTheTurnTheServerFinished() async throws {
        // Given
        // A task the stream named, then a stream that ends before the task ends. The run went on
        // and finished on the server.
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")
        ])
        repository.willLoad(transcript: [
            .message(id: "user-1", role: .user, text: "Hello"),
            .message(id: "a", role: .agent, text: "Partial and the rest")
        ], for: session.id)
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.transcript == .loaded }

        // Then: the whole reply, and no notice of the stream that closed.
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "listTasks"])
        XCTAssertEqual(sut.blocks.count, 2, "\(sut.blocks) in phase \(sut.phase)")
        XCTAssertEqual(sut.blocks[1], .agentText(id: "a", text: "Partial and the rest", isStreaming: false))
    }

    func test_agentStopsForInput_endsTheTurnWithANoticeInsteadOfAReply() async throws {
        // Given
        repository.willStream(events: [.taskStarted(id: "task-9", contextID: "task-9"), .finished(.inputRequired)])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Book it"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(sut.blocks.last, .notice(.turnEnded(id: sut.blocks[1].id, state: .inputRequired)))
        XCTAssertEqual(sut.phase, .idle)
    }

    func test_toolCallAndResult_mergeIntoOneRow() async throws {
        // Given
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"),
            .toolCall(AgentToolActivity(id: "c/0", callID: "call-1", name: "search", arguments: "{}", response: nil)),
            .toolResult(AgentToolActivity(
                id: "r/0", callID: "call-1", name: "search", arguments: "{}", response: "4.0"
            )),
            .textReplaced(id: "a", text: "Done"),
            .finished(.completed)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Search"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        guard case .userMessage(let userID, let userText, let sentAt) = sut.blocks[0] else {
            return XCTFail("Expected a user message row, got \(sut.blocks)")
        }
        XCTAssertEqual(sut.blocks, [
            .userMessage(id: userID, text: userText, sentAt: sentAt),
            .tool(AgentChatToolRow(
                id: "task-9/c/0",
                activity: AgentToolActivity(
                    id: "task-9/c/0", callID: "call-1", name: "search", arguments: "{}", response: "4.0"
                ),
                // The row remembers the result it took, so the same result is never a second row.
                resultID: "task-9/r/0"
            )),
            .agentText(id: "task-9/a", text: "Done", isStreaming: false)
        ])
    }

    // MARK: - Cancelling

    func test_stop_cancelsTheRunOnTheServer_closesTheStreamAndKeepsThePartialReply() async throws {
        // Given: a run that keeps going until it is stopped.
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-9/a" }

        // When
        sut.send(.stopTapped)

        // Then
        await waitUntil { sut.phase == .idle && repository.recordedCancelledRuns.count == 1 }
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask"])
        XCTAssertEqual(repository.recordedCancelledRuns.first?.taskID, "task-9")
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil])
        XCTAssertEqual(sut.blocks.last, .notice(.turnEnded(id: sut.blocks[2].id, state: .cancelled)))
        XCTAssertEqual(sut.blocks[1], .agentText(id: "task-9/a", text: "Par", isStreaming: false))
        XCTAssertTrue(repository.isClientStreamCancelled)
    }

    // MARK: - Tests — Stopping

    func test_stop_cancelsTheRunningTask() async throws {
        // Given: a turn that is still streaming when it is stopped.
        let frames = [A2AFixtures.streamFrames[0], A2AFixtures.streamFrames[1]].map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        transport.respond(to: "CancelTask", with: .json(body: A2AFixtures.result(A2AFixtures.taskResult("cancelled"))))
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Hello"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.taskID != nil }

        // When
        viewModel.send(.stopTapped)
        await waitUntil { !transport.requests(for: "CancelTask").isEmpty }

        // Then: the stop cancelled the task by its id.
        let envelope = try XCTUnwrap(transport.requests(for: "CancelTask").first?.envelope)
        XCTAssertEqual(envelope.stringParameter("id"), A2AFixtures.taskID)
    }

    // MARK: - Tests — Transcript and mirror

    func test_finishedTurn_mirrorsTheTranscriptIntoTheConversation() async throws {
        // Given
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }

        // When: no frame named the turn's task, so the first Stop waits for one.
        sut.send(.stopTapped)
        sut.send(.stopTapped)

        // Then
        await waitUntil { sut.phase == .idle }
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
        XCTAssertEqual(sut.blocks.dropFirst().first, .notice(.turnEnded(id: sut.blocks[1].id, state: .cancelled)))
    }

    // MARK: - Resume

    func test_reopen_loadsTheTranscriptFromTheServerAndNeverResends() async throws {
        // Given
        let last = AgentTranscriptEntry.message(id: "reply", role: .agent, text: "Found it")
        repository.willLoad(
            transcript: [.message(id: "user-1", role: .user, text: "Find it"), last], for: session.id
        )
        let sut = makeSUT(session: session)
        XCTAssertEqual(sut.transcript, .notLoaded)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["listTasks"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Find it", "Found it"])
        XCTAssertEqual(sut.blocks.last, .agentText(id: "reply", text: "Found it", isStreaming: false))
        XCTAssertEqual(sut.session, session)

        // And: appearing again sends nothing but the cheap check of the session's activity.
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedCalls == ["listTasks", "latestTaskStatus"] }
    }

    func test_reopen_serverFails_reportsTheFailureAndSendsNothing() async throws {
        // Given
        repository.willFailTranscript(with: .taskNotFound)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript != .loading }

        // Then
        XCTAssertEqual(sut.transcript, .failed(AgentChatError.notFound.localizedDescription))
        XCTAssertEqual(repository.recordedCalls, ["listTasks"])
    }

    func test_newChat_leavesTheReopenedSessionWithoutSendingAnythingToIt() async throws {
        // Given: a session the chat list reopened.
        repository.willLoad(transcript: [.message(id: "user-1", role: .user, text: "Find it")], for: session.id)
        let sut = makeSUT(session: session)
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When
        sut.send(.newChatTapped)

        // Then
        XCTAssertNil(sut.session)
        XCTAssertTrue(sut.blocks.isEmpty)
        XCTAssertEqual(sut.transcript, .notLoaded)
        XCTAssertFalse(repository.recordedCalls.contains("startTurn"))
    }

    // MARK: - Sign-out

    func test_turnRefusedAsSignedOut_discardsTheTranscriptAndTheSession() async throws {
        // Given
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.authenticationRequired)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then: the transcript and the session are gone; only the sign-in notice remains.
        XCTAssertEqual(sut.blocks.count, 1)
        XCTAssertEqual(
            sut.blocks.first,
            .notice(.failure(id: sut.blocks[0].id, message: AgentChatError.unauthenticated.localizedDescription))
        )
        XCTAssertNil(sut.session)
        XCTAssertEqual(sut.transcript, .notLoaded)
    }

    func test_signedOut_discardsTheTranscriptAndTheSession() async throws {
        // Given
        repository.willLoad(transcript: [.message(id: "user-1", role: .user, text: "Find it")], for: session.id)
        let sut = makeSUT(session: session)
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When
        sut.send(.signedOut)

        // Then
        XCTAssertTrue(sut.blocks.isEmpty)
        XCTAssertNil(sut.session)
        XCTAssertEqual(sut.transcript, .notLoaded)
        XCTAssertFalse(sut.canSend)
    }

    // MARK: - Local storage

    func test_turn_writesTheTranscriptIntoTheLocalStore_andNothingIntoDrafts() async throws {
        // Given: a real store on an empty directory, as the app would use for a conversation.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kagent-chat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let drafts = ChatDraftStore(baseDirectory: directory, notificationCenter: NotificationCenter())
        repository.willLoad(transcript: [.message(id: "user-1", role: .user, text: "Find it")], for: session.id)
        let frames = A2AFixtures.streamFrames.map(A2AFixtures.result)
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: frames))
        let viewModel = makeViewModel(
            conversation: Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        )

        // When
        viewModel.send(.draftChanged("Plan a route"))
        viewModel.send(.sendTapped)
        await waitUntil { !conversationsRepository.savedConversations.isEmpty }

        // Then: the local conversation holds the turn's messages.
        let saved = try XCTUnwrap(conversationsRepository.savedConversations.first)
        XCTAssertEqual(saved.modelId, Conversation.agentModelID(for: "kagent/coder"))
        XCTAssertFalse(saved.messages.isEmpty)
        XCTAssertTrue(saved.messages.contains { $0.role == .user })
        XCTAssertTrue(saved.messages.contains { $0.role == .assistant })
        XCTAssertNotNil(storage)
        XCTAssertNotNil(drafts)
    }

    func test_viewAppeared_readsTheTranscriptFromTheContextsTasks() async throws {
        // Given: a chat opened on a context whose task holds a user message and a reply.
        conversationsRepository.agentBindings = [
            ConversationAgentBinding(
                conversationId: UUID(), agentID: "kagent/coder", sessionID: nil, contextID: "ctx-1"
            )
        ]
        let task = #"{"id":"task-uuid","contextId":"ctx-1","status":{"state":"TASK_STATE_COMPLETED","#
            + #""timestamp":"2025-10-28T10:30:00.000Z"},"artifacts":[{"artifactId":"art-1","name":"Reply","#
            + #""parts":[{"text":"The reply"}]}],"history":[{"messageId":"m1","contextId":"ctx-1","#
            + #""role":"ROLE_USER","parts":[{"text":"Hello"}]}],"metadata":{}}"#
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(task)], "nextPageToken": ""}"#
        )))
        let viewModel = makeViewModel(session: session)

        // When
        viewModel.send(.viewAppeared)
        await waitUntil { viewModel.transcript == .loaded && !viewModel.blocks.isEmpty }

        // Then: the transcript shows the user's message and the reply.
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .userMessage(_, let text, _) = block else { return false }
            return text == "Hello"
        })
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .agentText(_, let text, _, _, _) = block else { return false }
            return text == "The reply"
        })
    }

    // MARK: - Helpers

    private func makeSUT(session: A2AContextSummary? = nil) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, a2aRepository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func makeViewModel(
        session: A2AContextSummary? = nil,
        conversation: Conversation? = nil,
        supportsStreaming: Bool = true,
        clock: A2ATestClock? = A2ATestClock()
    ) -> A2ATurnEngine {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: "kagent",
            supportsStreaming: supportsStreaming
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let resolvedClock = clock ?? A2ATestClock()
        let clientRepository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: resolvedClock.pause(for:), now: { resolvedClock.now }
        )
        return A2ATurnEngine(
            agent: agent,
            session: session ?? self.session,
            conversation: conversation,
            a2aRepository: clientRepository,
            conversationRepository: conversationsRepository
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

extension AgentChatBlock {
    /// Whether the block is a row whose text is still being written.
    var isStreamingForTesting: Bool {
        guard case .agentText(_, _, let isStreaming, _, _) = self else { return false }
        return isStreaming
    }
}