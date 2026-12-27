//
//  A2ATurnEngineLostTurnTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How a kagent chat treats a turn whose stream failed, or whose background time ran out, before any
/// frame named the task it runs as. The server may have taken the message just the same, so the chat
/// looks for the message it sent under an id of its own in the session's transcript: a session that
/// holds it shows the turn and follows a run still going, and only a session that does not has lost
/// the message, which is what the notice then says.
@MainActor
final class A2ATurnEngineLostTurnTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var background: MockStreamingBackgroundUseCase!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        background = MockStreamingBackgroundUseCase()
    }

    override func tearDown() async throws {
        repository = nil
        background = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_streamDrops_beforeTheServerNamedATask_transcriptHasNoSuchMessage_keepsTheFailureNotice() async throws {
        // Given: the stream fails before any frame names a task, and the session holds no message
        // the chat sent, so the server never took it.
        repository.willStream(events: [.failed(.transportFailure)])
        repository.willLoad(
            transcript: Self.storedEntries(messages: [(messageID: "user-1", role: .user, text: "Something earlier")]),
            for: session.id
        )
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && !self.failureNotices(in: sut).isEmpty }
        await settle()

        // Then: the message the user sent is still on screen with the notice beside it, so it can be
        // sent again, and nothing was attached to.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
        XCTAssertEqual(failureNotices(in: sut), [KagentError.unavailable.localizedDescription])
        XCTAssertFalse(sut.needsResume)
    }

    func test_streamDrops_beforeTheServerNamedATask_outOfAutomaticCatchUps_reportsItWithoutReloading() async throws {
        // Given: a turn streaming with no task named yet, in a chat that has already spent the
        // catch-ups it starts on its own.
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        sut.automaticResumeCount = A2ATurnEngine.maximumAutomaticResumes

        // When
        repository.dropOpenStreams(failingWith: .transportFailure)
        await waitUntil { sut.phase == .idle && !self.failureNotices(in: sut).isEmpty }
        await settle()

        // Then: the turn is reported at once, and no transcript is read over the rows the user has.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
        XCTAssertEqual(failureNotices(in: sut), [KagentError.unavailable.localizedDescription])
        XCTAssertFalse(sut.needsResume)
        XCTAssertNil(sut.lostTurn)
    }

    func test_streamDrops_beforeTheServerNamedATask_transcriptHoldsTheMessage_attachesToTheRunGoing() async throws {
        // Given: a turn whose stream failed before a task was named, in a session that holds the
        // message the chat sent, its run still going.
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        let messageID = try XCTUnwrap(repository.recordedTurns.first?.messageID)
        repository.willLoad(
            transcript: Self.storedEntries(
                id: "task-9", state: .working,
                messages: [
                    (messageID: messageID, role: .user, text: "Hello"),
                    (messageID: "a", role: .agent, text: "Par")
                ]
            ),
            for: session.id
        )
        repository.willSubscribe(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial and the rest"), .finished(.completed)
        ])

        // When
        repository.dropOpenStreams(failingWith: .transportFailure)
        await waitUntil { repository.recordedSubscribedTaskIDs == ["task-9"] && sut.phase == .idle }
        await settle()

        // Then: the run the server took is shown and followed, and nothing says the turn failed.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript", "subscribeToTurn"])
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial and the rest"])
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_streamDrops_beforeTheServerNamedATask_transcriptHoldsTheRunThatEnded_showsItsReply() async throws {
        // Given: the whole turn is on the server, whose task finished while the stream was gone.
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        let messageID = try XCTUnwrap(repository.recordedTurns.first?.messageID)
        repository.willLoad(
            transcript: Self.storedEntries(messages: [
                (messageID: messageID, role: .user, text: "Hello"),
                (messageID: "a", role: .agent, text: "Partial and the rest")
            ]),
            for: session.id
        )

        // When
        repository.dropOpenStreams(failingWith: .transportFailure)
        await waitUntil { sut.blocks.map(\.text) == ["Hello", "Partial and the rest"] }
        await settle()

        // Then: the stored reply, and no notice of a stream the server has left behind.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript"])
        XCTAssertEqual(failureNotices(in: sut), [])
        XCTAssertEqual(sut.phase, .idle)
    }

    func test_backgroundTimeExpires_beforeTheServerNamedATask_findsTheTurnWhenTheAppIsBack() async throws {
        // Given: the first message of a session, with the app leaving before any frame names a task.
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        let messageID = try XCTUnwrap(repository.recordedTurns.first?.messageID)
        sut.send(.sceneEnteredBackground)

        // When the background time runs out.
        background.expire()
        await settle()

        // Then: the turn is not called interrupted before the chat has asked the server.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello"])
        XCTAssertTrue(sut.needsResume)

        // When: the app is back, and the session holds that message with its run still going.
        repository.willLoad(
            transcript: Self.storedEntries(
                id: "task-9", state: .working,
                messages: [
                    (messageID: messageID, role: .user, text: "Hello"),
                    (messageID: "a", role: .agent, text: "Par")
                ]
            ),
            for: session.id
        )
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial")], keepingStreamOpen: true
        )
        sut.send(.sceneBecameActive)
        await waitUntil { sut.streamingBlockID == "task-9:a" }

        // Then: the chat found its turn and attached, and said nothing about losing it.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript", "subscribeToTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial"])
        XCTAssertEqual(failureNotices(in: sut), [])
        XCTAssertFalse(sut.blocks.contains { block in
            if case .notice(.turnEnded(_, .interrupted)) = block { return true }
            return false
        })
    }

    func test_backgroundTimeExpires_beforeTheTaskWasNamed_noSuchMessage_saysItWasInterrupted() async throws {
        // Given: the same turn, and a session that turns out not to hold its message.
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        sut.send(.sceneEnteredBackground)
        background.expire()
        await settle()

        // When
        repository.willLoad(transcript: [], for: session.id)
        sut.send(.sceneBecameActive)
        await waitUntil { sut.blocks.count == 2 }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript"])
        XCTAssertEqual(sut.blocks[1], .notice(.turnEnded(id: sut.blocks[1].id, state: .interrupted)))
        XCTAssertFalse(sut.needsResume)
    }

    // MARK: - Private

    private func makeSUT(session: KagentSessionSummary? = nil) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: background,
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// The entries a stored task's history holds, oldest first. A task that is still running
    /// reports it, so the chat attaches to the run; a finished one simply shows its rows.
    private static func storedEntries(
        id: String = "task-1", state: A2ATaskState = .completed,
        messages: [(messageID: String, role: A2ARole, text: String)]
    ) -> [KagentTranscriptEntry] {
        var entries: [KagentTranscriptEntry] = messages.map { message in
            .message(id: message.messageID, role: message.role == .user ? .user : .agent, text: message.text)
        }
        if state == .working || state == .submitted {
            entries.append(.turnRunning(taskID: id))
        }
        return entries
    }

    private func failureNotices(in sut: A2ATurnEngine) -> [String] {
        sut.blocks.compactMap { block in
            if case .notice(.failure(_, let message)) = block { return message }
            return nil
        }
    }

    /// Lets tasks that were cancelled or left behind run to their end.
    private func settle() async {
        for _ in 0..<400 {
            await Task.yield()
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
