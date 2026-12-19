//
//  KagentChatViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

@MainActor
final class KagentChatViewModelTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
        repository.willCreate(session: session)
    }

    override func tearDown() async throws {
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Sending

    func test_send_withoutASession_createsTheSessionFirst_andStreamsTheMessageToIt() async throws {
        // Given
        repository.willStream(events: [.textReplaced(id: "a", text: "Hello"), .finished(.completed)])
        let sut = makeSUT()

        // When
        sut.send(.draftChanged("  Hi there  "))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then: the session exists before the message is sent to it.
        XCTAssertEqual(repository.recordedCalls, ["createSession", "streamTurn"])
        XCTAssertEqual(repository.recordedSessionNames, ["Hi there"])
        XCTAssertEqual(repository.recordedTurns.first?.sessionID, session.id)
        XCTAssertEqual(repository.recordedTurns.first?.agentID, agent.id)
        XCTAssertEqual(repository.recordedTurns.first?.text, "Hi there")
        // The row the chat shows is the message it sent, which is what the turn is found by again.
        XCTAssertEqual(repository.recordedTurns.first?.messageID, sut.blocks[0].id)
        XCTAssertEqual(sut.session, session)
        XCTAssertEqual(sut.draft, "")
        XCTAssertEqual(sut.blocks, [
            .userMessage(id: sut.blocks[0].id, text: "Hi there", sentAt: sut.blocks[0].sentAt),
            .agentText(id: "a", text: "Hello", isStreaming: false)
        ])
        XCTAssertNil(sut.streamingBlockID)
    }

    func test_sessionName_cutOnTheSpaceBetweenTwoWords_endsOnTheWord() {
        // Given: a first line whose 60th character is a space, which kagent refuses at the end of a name.
        let text = "Use your ask_user tool once with two questions: which color I prefer"
        XCTAssertEqual(Array(text)[59], " ")

        // When
        let name = KagentChatViewModel.sessionName(for: text)

        // Then
        XCTAssertEqual(name, "Use your ask_user tool once with two questions: which color")
    }

    func test_sessionName_isTheFirstLineWithoutControlCharactersOrOuterSpace() {
        // When / Then: kagent refuses a control character anywhere and a separator at either end.
        let text = "\n\n  Plan the\ttrip\u{00A0}\r\nSecond line"
        XCTAssertEqual(KagentChatViewModel.sessionName(for: text), "Plan the trip")
        XCTAssertEqual(KagentChatViewModel.sessionName(for: " \u{2028} "), "")
        XCTAssertEqual(KagentChatViewModel.sessionName(for: String(repeating: "a", count: 80)).count, 60)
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
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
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
        XCTAssertEqual(repository.recordedCalls, ["createSession", "streamTurn", "streamTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["First", "One", "Second", "Two"])
    }

    func test_send_whitespaceOrWhileStreaming_isIgnored() async throws {
        // Given
        let sut = makeSUT()

        // When
        sut.send(.draftChanged("   "))
        sut.send(.sendTapped)

        // Then
        XCTAssertTrue(repository.recordedCalls.isEmpty)
        XCTAssertEqual(sut.phase, .idle)

        // When: a second message while the first turn streams
        repository.willStream(events: [], keepingStreamOpen: true)
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)

        // Then
        XCTAssertEqual(repository.recordedCalls, ["createSession", "streamTurn"])
        XCTAssertEqual(sut.draft, "Second")
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }
    }

    // MARK: - Partial output

    func test_streamFails_keepsThePartialReplyAndAddsTheFailureNotice() async throws {
        // Given
        // The frames name the run's task, so the chat first tries to catch up with it; the
        // reload that would show the rest of the reply fails too.
        repository.willStream(events: [.textReplaced(id: "a", text: "Par"), .failed(.unavailable)])
        repository.willFailTranscript(with: .unavailable)
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.blocks.count == 3 }

        // Then
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil])
        let notice = try XCTUnwrap(sut.blocks.last)
        XCTAssertEqual(
            notice, .notice(.failure(id: notice.id, message: KagentError.unavailable.localizedDescription))
        )
        XCTAssertEqual(sut.blocks[1], .agentText(id: "a", text: "Par", isStreaming: false))
        XCTAssertNil(sut.streamingBlockID)
    }

    func test_streamEndsInterrupted_reloadsTheTurnTheServerFinished() async throws {
        // Given
        // A task the stream named, then a stream that ends before the task ends. The run went on
        // and finished on the server.
        repository.willStream(events: [
            .taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par"), .finished(.interrupted)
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
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript"])
        XCTAssertEqual(sut.blocks.count, 2, "\(sut.blocks) in phase \(sut.phase)")
        XCTAssertEqual(sut.blocks[1], .agentText(id: "a", text: "Partial and the rest", isStreaming: false))
    }

    func test_agentStopsForInput_endsTheTurnWithANoticeInsteadOfAReply() async throws {
        // Given
        repository.willStream(events: [.taskStarted(id: "task-9"), .finished(.inputRequired)])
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
            .taskStarted(id: "task-9"),
            .toolCall(KagentToolActivity(id: "c/0", callID: "call-1", name: "search", arguments: "{}", response: nil)),
            .toolResult(KagentToolActivity(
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
        XCTAssertEqual(sut.blocks, [
            .userMessage(id: sut.blocks[0].id, text: "Search", sentAt: sut.blocks[0].sentAt),
            .tool(KagentChatToolRow(
                id: "c/0",
                activity: KagentToolActivity(
                    id: "c/0", callID: "call-1", name: "search", arguments: "{}", response: "4.0"
                ),
                // The row remembers the result it took, so the same result is never a second row.
                resultID: "r/0"
            )),
            .agentText(id: "a", text: "Done", isStreaming: false)
        ])
    }

    // MARK: - Cancelling

    func test_stop_cancelsTheRunOnTheServer_closesTheStreamAndKeepsThePartialReply() async throws {
        // Given: a run that keeps going until it is stopped.
        repository.willStream(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "a" }

        // When
        sut.send(.stopTapped)

        // Then
        await waitUntil { sut.phase == .idle && repository.recordedCancelledRuns.count == 1 }
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "cancelTurn"])
        XCTAssertEqual(repository.recordedCancelledRuns.first?.taskID, "task-9")
        XCTAssertEqual(repository.recordedCancelledRuns.first?.sessionID, session.id)
        XCTAssertEqual(repository.recordedCancelledRuns.first?.agentID, agent.id)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil])
        XCTAssertEqual(sut.blocks.last, .notice(.turnEnded(id: sut.blocks[2].id, state: .cancelled)))
        XCTAssertEqual(sut.blocks[1], .agentText(id: "a", text: "Par", isStreaming: false))
        XCTAssertTrue(repository.isClientStreamCancelled)
    }

    func test_stop_beforeTheTaskIsKnown_closesTheStreamWithoutCallingTheServer() async throws {
        // Given
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }

        // When
        sut.send(.stopTapped)

        // Then
        await waitUntil { sut.phase == .idle }
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertEqual(sut.blocks.last, .notice(.turnEnded(id: sut.blocks[1].id, state: .cancelled)))
    }

    // MARK: - Resume

    func test_reopen_loadsTheTranscriptFromTheServerAndNeverResends() async throws {
        // Given
        let last = KagentTranscriptEntry.message(id: "reply", role: .agent, text: "Found it")
        repository.willLoad(
            transcript: [.message(id: "user-1", role: .user, text: "Find it"), last], for: session.id
        )
        let sut = makeSUT(session: session)
        XCTAssertEqual(sut.transcript, .notLoaded)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Find it", "Found it"])
        XCTAssertEqual(sut.blocks.last, .agentText(id: "reply", text: "Found it", isStreaming: false))
        XCTAssertEqual(sut.session, session)

        // And: appearing again sends nothing but the cheap check of the session's activity.
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedCalls == ["loadTranscript", "latestTaskStatus"] }
    }

    func test_reopen_serverFails_reportsTheFailureAndSendsNothing() async throws {
        // Given
        repository.willFailTranscript(with: .notFound)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript != .loading }

        // Then
        XCTAssertEqual(sut.transcript, .failed(KagentError.notFound.localizedDescription))
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript"])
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
        XCTAssertFalse(repository.recordedCalls.contains("streamTurn"))
    }

    // MARK: - Sign-out

    func test_turnRefusedAsSignedOut_discardsTheTranscriptAndTheSession() async throws {
        // Given
        repository.willStream(events: [
            .taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.unauthenticated)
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
            .notice(.failure(id: sut.blocks[0].id, message: KagentError.unauthenticated.localizedDescription))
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
        let sut = KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: ConversationRepository(settingsManager: MockSettingsManager(), storage: storage),
            isSignedIn: { true }
        )

        // When
        sut.send(.draftChanged("Unsent draft"))
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }
        repository.willStream(events: [.textReplaced(id: "a", text: "Reply"), .finished(.completed)])
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.mirroredConversation?.messages.count == 3 }

        // Then: the store holds the transcript and its binding, and the draft store holds nothing.
        XCTAssertEqual(sut.blocks.map(\.text).compactMap { $0 }, ["Find it", "Unsent draft", "Reply"])
        let localConversations = try await storage.loadLocal()
        XCTAssertEqual(
            localConversations.map(\.messages).map { $0.map(\.content) }, [["Find it", "Unsent draft", "Reply"]]
        )
        let bindings = try await storage.loadAgentBindings()
        XCTAssertEqual(bindings.map(\.sessionID), [session.id])
        XCTAssertTrue(try drafts.snapshot().isEmpty)
    }

    // MARK: - Private

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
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

private extension KagentChatBlock {
    var sentAt: Date {
        if case .userMessage(_, _, let sentAt) = self { return sentAt }
        return Date(timeIntervalSince1970: 0)
    }
}
