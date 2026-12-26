//
//  A2ATurnEngineResumeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How a kagent chat keeps up with an agent's run it stopped streaming: leaving a turn never
/// stops the run, and a stream that closes while the run goes on is caught up by reloading the
/// session and attaching to the run again.
@MainActor
final class A2ATurnEngineResumeTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var background: MockStreamingBackgroundUseCase!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    private let otherSession = KagentSessionSummary(
        id: "8A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D", agentID: "kagent/coder", name: "Earlier", state: .ready,
        updatedAt: nil, failureMessage: nil
    )
    /// What the server stored for a turn whose run is still going.
    private let runningTranscript: [KagentTranscriptEntry] = [
        .message(id: "user-1", role: .user, text: "Hello"),
        .message(id: "a", role: .agent, text: "Par"),
        .turnRunning(taskID: "task-9")
    ]

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        repository.willCreate(session: session)
        background = MockStreamingBackgroundUseCase()
    }

    override func tearDown() async throws {
        repository = nil
        background = nil
        try await super.tearDown()
    }

    // MARK: - Leaving a turn

    func test_newChat_whileATurnStreams_closesTheStreamAndLeavesTheRunGoing() async throws {
        // Given
        let sut = try await streamingSUT()

        // When
        sut.send(.newChatTapped)
        await settle()

        // Then
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertEqual(sut.blocks, [])
        XCTAssertEqual(background.completionResults, [false])
    }

    func test_openingAnotherSession_whileATurnStreams_leavesTheRunGoing() async throws {
        // Given
        repository.willLoad(transcript: [.message(id: "m-1", role: .agent, text: "Earlier")], for: otherSession.id)
        let sut = try await streamingSUT()

        // When
        sut.send(.sessionSelected(otherSession))
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(sut.blocks.map(\.text), ["Earlier"])
    }

    // MARK: - Catching up

    func test_streamDrops_inTheForeground_reloadsTheSessionAndAttachesToTheRunStillGoing() async throws {
        // Given
        repository.willLoad(transcript: runningTranscript, for: session.id)
        repository.willSubscribe(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial and the rest"), .finished(.completed)
        ])
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.transportFailure)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { repository.recordedSubscribedTaskIDs == ["task-9"] && sut.phase == .idle }

        // Then: the reply the run went on writing, once, and no notice of the drop.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript", "subscribeToTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial and the rest"])
        XCTAssertEqual(sut.blocks.last, .agentText(id: "task-9:a", text: "Partial and the rest", isStreaming: false))
        XCTAssertEqual(repository.recordedCancelledRuns, [])
    }

    func test_streamDrops_runAlreadyFinished_showsTheStoredReplyWithoutAttaching() async throws {
        // Given
        repository.willLoad(transcript: [
            .message(id: "user-1", role: .user, text: "Hello"),
            .message(id: "a", role: .agent, text: "Partial and the rest")
        ], for: session.id)
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.transportFailure)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { repository.recordedCalls == ["streamTurn", "loadTranscript"] && sut.transcript == .loaded }
        await settle()

        // Then
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial and the rest"])
    }

    func test_streamDrops_inTheBackground_catchesUpWhenTheAppIsBack() async throws {
        // Given
        let sut = try await streamingSUT()
        sut.send(.sceneEnteredBackground)

        // When
        repository.dropOpenStreams(failingWith: .transportFailure)
        await waitUntil { sut.phase == .idle }
        await settle()

        // Then: nothing is asked of the server while the app is away, and nothing says it failed.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertEqual(failureNotices(in: sut), [])
        XCTAssertTrue(sut.needsResume)

        // When
        repository.willLoad(transcript: runningTranscript, for: session.id)
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial")], keepingStreamOpen: true
        )
        sut.send(.sceneBecameActive)
        await waitUntil { sut.streamingBlockID == "task-9:a" }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript", "subscribeToTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial"])
        XCTAssertEqual(sut.phase, .streaming)
    }

    func test_reloadFails_keepsTheReplyAndSaysWhy_andCatchesUpWhenTheChatIsBack() async throws {
        // Given
        repository.willFailTranscript(with: .unavailable)
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.transportFailure)
        ])
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { !self.failureNotices(in: sut).isEmpty }

        // Then: the reply stays, the chat says why, and nothing is left loading.
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript"])
        XCTAssertEqual(sut.transcript, .loaded)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil])
        XCTAssertEqual(failureNotices(in: sut), [KagentError.unavailable.localizedDescription])
        XCTAssertTrue(sut.needsResume)

        // When
        repository.willLoadTranscriptAgain()
        repository.willLoad(transcript: [
            .message(id: "user-1", role: .user, text: "Hello"),
            .message(id: "a", role: .agent, text: "Partial and the rest")
        ], for: session.id)
        sut.send(.viewAppeared)
        await waitUntil { sut.blocks.count == 2 }

        // Then
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial and the rest"])
        XCTAssertFalse(sut.needsResume)
    }

    func test_attachingKeepsFailing_stopsTryingOnItsOwn_andKeepsTheStoredReply() async throws {
        // Given: the run goes on, and every attempt to attach to it fails before a frame arrives.
        repository.willLoad(transcript: runningTranscript, for: session.id)
        repository.willSubscribe(events: [.failed(.transportFailure)])
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.transportFailure)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { !self.failureNotices(in: sut).isEmpty }
        await settle()

        // Then
        let attempts = Array(
            repeating: ["loadTranscript", "subscribeToTurn"], count: A2ATurnEngine.maximumAutomaticResumes
        ).flatMap { $0 }
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"] + attempts)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil])
        XCTAssertEqual(failureNotices(in: sut), [KagentError.unavailable.localizedDescription])
        XCTAssertTrue(sut.needsResume)

        // When: the user comes back to the chat.
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedCalls.count >= attempts.count + 3 }

        // Then: it tries again.
        let retry = repository.recordedCalls[(attempts.count + 1)..<(attempts.count + 3)]
        XCTAssertEqual(Array(retry), ["loadTranscript", "subscribeToTurn"])
    }

    func test_attachRefusedAsEnded_isNotReportedAsAnUnsentMessage() async throws {
        // Given: every attach is refused the way a2a-go refuses one to a run that already ended,
        // which has the shape of a refused send, and the send itself was never refused.
        repository.willLoad(transcript: runningTranscript, for: session.id)
        repository.willSubscribe(events: [.failed(.sendNotAccepted(retryAfter: nil))])
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.transportFailure)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { !self.failureNotices(in: sut).isEmpty }
        await settle()

        // Then: the message is sent once, its row stays, and the notice is no unsent-message one.
        XCTAssertEqual(repository.recordedTurns.count, 1)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil])
        XCTAssertEqual(failureNotices(in: sut), [KagentError.failedPrecondition.localizedDescription])
        XCTAssertEqual(sut.draft, "")
    }

    func test_reopen_sessionWhoseRunIsStillGoing_attachesToIt_andStopCancelsIt() async throws {
        // Given
        repository.willLoad(transcript: runningTranscript, for: session.id)
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.streamingBlockID == "task-9:a" }

        // Then: the snapshot replaced the stored reply rather than adding to it.
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript", "subscribeToTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial"])
        XCTAssertFalse(sut.canSend)

        // When
        sut.send(.stopTapped)
        await waitUntil { repository.recordedCancelledRuns.count == 1 }

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns.first?.taskID, "task-9")
    }

    // MARK: - Background

    func test_turn_holdsBackgroundTimeUntilItEnds() async throws {
        // Given
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Hi"), .finished(.completed)
        ])
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && !background.completionResults.isEmpty }

        // Then
        XCTAssertEqual(background.beginCallCount, 1)
        XCTAssertTrue(background.phases.contains(.responding))
        XCTAssertEqual(background.completionResults, [true])
    }

    func test_backgroundTimeExpires_closesTheStreamWithoutStoppingTheRun_andCatchesUpOnReturn() async throws {
        // Given
        let sut = try await streamingSUT()
        sut.send(.sceneEnteredBackground)

        // When
        background.expire()
        await settle()

        // Then
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertEqual(failureNotices(in: sut), [])
        XCTAssertTrue(sut.needsResume)

        // When
        repository.willLoad(transcript: runningTranscript, for: session.id)
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial")], keepingStreamOpen: true
        )
        sut.send(.sceneBecameActive)
        await waitUntil { sut.streamingBlockID == "task-9:a" }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "loadTranscript", "subscribeToTurn"])
    }

    func test_returningFromTheBackground_reattachesTheTurnStillStreaming_andRebuildsTheReply() async throws {
        // Given: a turn streaming when the app leaves, on a connection that dies without a word.
        let sut = try await streamingSUT()
        sut.send(.sceneEnteredBackground)

        // When
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial and the rest")],
            keepingStreamOpen: true
        )
        sut.send(.sceneBecameActive)
        await waitUntil { sut.streamingBlockID == "task-9:a" }

        // Then: the connection the chat kept is replaced once, without stopping the run, and the
        // snapshot rebuilds the reply rather than adding to it.
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "subscribeToTurn"])
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, ["task-9"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial and the rest"])
        XCTAssertEqual(sut.phase, .streaming)
        XCTAssertFalse(sut.needsResume)
    }

    func test_sceneBecameActiveAgain_withoutTheBackground_keepsTheTurnStreaming() async throws {
        // Given: iOS reports the scene as active again after Control Center or the app switcher,
        // which never said the app entered the background.
        let sut = try await streamingSUT()

        // When
        sut.send(.sceneBecameActive)
        await settle()

        // Then
        XCTAssertFalse(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertEqual(sut.streamingBlockID, "task-9:a")
        XCTAssertEqual(sut.phase, .streaming)
    }

    // MARK: - Wake and network changes

    func test_connectionMayHaveDropped_withoutTheBackground_reattachesTheTurnStillStreaming() async throws {
        // Given: a turn streaming with the scene never leaving the foreground, as when a Mac
        // sleeps and wakes or a network path moves while the app sits in front.
        let sut = try await streamingSUT()

        // When
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial and the rest")],
            keepingStreamOpen: true
        )
        sut.send(.connectionMayHaveDropped)
        await waitUntil { sut.streamingBlockID == "task-9:a" }

        // Then: unlike the scene's return without a background, this replaces the connection the
        // chat kept, without stopping the run, and the snapshot rebuilds the reply.
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(repository.recordedCalls, ["streamTurn", "subscribeToTurn"])
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, ["task-9"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Partial and the rest"])
        XCTAssertEqual(sut.phase, .streaming)
    }

    func test_connectionMayHaveDropped_whileTheSceneIsInBackground_waitsForItsReturn() async throws {
        // Given: a chat streaming while the app is away, and the scene already said so.
        let sut = try await streamingSUT()
        sut.send(.sceneEnteredBackground)

        // When
        sut.send(.connectionMayHaveDropped)
        await settle()

        // Then: the scene's return runs this same catch-up, so nothing is asked early.
        XCTAssertFalse(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCalls, ["streamTurn"])
        XCTAssertEqual(sut.phase, .streaming)
    }

    // MARK: - Private

    private func makeSUT(session: KagentSessionSummary? = nil) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: background,
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// A chat whose turn is streaming in an open session, with the run's task known.
    private func streamingSUT() async throws -> A2ATurnEngine {
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-9:a" }
        return sut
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
