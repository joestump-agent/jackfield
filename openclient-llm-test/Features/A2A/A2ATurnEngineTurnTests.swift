//
//  A2ATurnEngineTurnTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How an agent chat ends and replaces its turns: what a turn the user stopped or left may still
/// write, which rows keep streaming, and how a stored transcript loads beside them.
@MainActor
final class A2ATurnEngineTurnTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
    }

    override func tearDown() async throws {
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Streaming rows

    func test_secondTextRow_endsTheStreamingOfTheFirst_andTheTurnEndsBoth() async throws {
        // Given: a reply in two rows, with a run that keeps going.
        repository.willStream(
            events: [
                .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "One"), .textReplaced(id: "b", text: "Two")
            ],
            keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-9/b" }

        // Then: only the row being written streams.
        XCTAssertEqual(sut.blocks[1], .agentText(id: "task-9/a", text: "One", isStreaming: false))
        XCTAssertEqual(sut.blocks[2], .agentText(id: "task-9/b", text: "Two", isStreaming: true))

        // When
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(sut.blocks[1], .agentText(id: "task-9/a", text: "One", isStreaming: false))
        XCTAssertEqual(sut.blocks[2], .agentText(id: "task-9/b", text: "Two", isStreaming: false))
    }

    // MARK: - Leaving a turn

    func test_newChat_whileATurnStreams_leavesTheNewChatEmpty() async throws {
        // Given
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-9/a" }

        // When
        sut.send(.newChatTapped)
        await settle()

        // Then: the turn's end does not reach the chat that replaced it, and its run goes on.
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(sut.blocks, [])
        XCTAssertNil(sut.session)
        XCTAssertEqual(sut.phase, .idle)
    }

    func test_newChat_whileTheServerHasYetToNameTheTask_leavesTheNewChatEmpty() async throws {
        // Given: no call creates a session on the real path. The message left, and the turn's
        // stream is open but no frame has named its task or its context yet.
        repository.willStream(agentEvents: [], keepingStreamOpen: true)
        let sut = makeSUT()
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { repository.recordedCalls == ["startTurn"] }

        // When
        sut.send(.newChatTapped)
        await settle()

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
        XCTAssertEqual(sut.blocks, [])
        XCTAssertNil(sut.session)
        XCTAssertEqual(sut.phase, .idle)
    }

    // MARK: - Stopping

    func test_stop_serverNeverNamesTheTask_endsAsStoppedAndSaysItMayStillBeRunning() async throws {
        // Given: no call creates a session on the real path, so the message has already left.
        // The turn's stream is open but no frame names its task before the wait is over.
        repository.willStream(agentEvents: [], keepingStreamOpen: true)
        let sut = makeSUT()
        sut.stopNamingWait = .milliseconds(20)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { repository.recordedCalls == ["startTurn"] }

        // When
        sut.send(.stopTapped)
        await waitUntil { sut.blocks.count == 3 }

        // Then: stopped, not "the request was cancelled"; with no task named, there is nothing
        // to ask the server to cancel, and the run it may have started is not claimed stopped.
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(sut.blocks[1], .notice(.turnEnded(id: sut.blocks[1].id, state: .cancelled)))
        XCTAssertEqual(failureNotices(in: sut), ["The agent may still be running on the server."])
    }

    func test_stop_serverCannotStopTheRun_saysItMayStillBeRunning() async throws {
        // Given
        repository.willFailCancel(with: .transportFailure)
        let sut = try await stoppedSUT()

        // Then
        await waitUntil { sut.blocks.count == 4 }
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil, nil])
        XCTAssertEqual(failureNotices(in: sut), ["The agent may still be running on the server."])
    }

    func test_stop_runAlreadyCompleted_showsTheWholeReplyTheServerHolds() async throws {
        // Given: the server finished the reply while the app was still showing its beginning.
        repository.willAnswerCancel(with: .completed)
        let stored: [AgentTranscriptEntry] = [
            .message(id: "user-1", role: .user, text: "Hello"),
            .message(id: "a", role: .agent, text: "Partial and the rest")
        ]
        repository.willLoad(transcript: stored, for: session.id)

        // When
        let sut = try await stoppedSUT()
        await waitUntil { sut.transcript == .loaded && sut.blocks.count == 2 }

        // Then: the cut-off text and its Stopped notice gave way to the stored turn.
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask", "listTasks"])
        XCTAssertEqual(sut.blocks.last, .agentText(id: "a", text: "Partial and the rest", isStreaming: false))
        XCTAssertFalse(sut.blocks.contains { if case .notice = $0 { true } else { false } })
    }

    func test_stop_runAlreadyCompleted_afterTheChatMovedOn_loadsNothingOverIt() async throws {
        // Given: the answer to the stop is still on its way when the user starts a new chat.
        repository.willAnswerCancel(with: .completed)
        repository.willHoldCancel()
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-9/a" }
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle && repository.recordedCancelledRuns.count == 1 }

        // When
        sut.send(.newChatTapped)
        repository.releaseCancel()
        await settle()

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask"])
        XCTAssertTrue(sut.blocks.isEmpty)
    }

    func test_stop_runAlreadyEnded_addsNoWarning() async throws {
        // Given: the server has nothing left to stop, because the task already ended.
        repository.willFailCancel(with: .taskNotCancelable)
        let sut = try await stoppedSUT()

        // Then
        await settle()
        XCTAssertEqual(sut.blocks.count, 3)
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    // MARK: - Stored transcripts

    func test_retry_afterAFailedLoad_loadsTheTranscript() async throws {
        // Given
        repository.willFailTranscript(with: .transportFailure)
        repository.willLoad(
            transcript: [.message(id: "m-1", role: .agent, text: "Stored")], for: session.id
        )
        let sut = makeSUT(session: session)
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .failed(AgentChatError.unavailable.localizedDescription) }

        // When
        repository.willLoadTranscriptAgain()
        sut.send(.transcriptRetryTapped)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["listTasks", "listTasks"])
        XCTAssertEqual(sut.blocks, [.agentText(id: "m-1", text: "Stored", isStreaming: false)])
    }

    func test_reopen_refusedAsSignedOut_dropsTheSessionAndSaysWhy() async throws {
        // Given
        repository.willFailTranscript(with: .authenticationRequired)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.session == nil }

        // Then
        XCTAssertEqual(failureNotices(in: sut), [AgentChatError.unauthenticated.localizedDescription])
        XCTAssertEqual(sut.blocks.count, 1)
    }

    func test_canSend_whileTheTranscriptLoads_isFalse() async throws {
        // Given
        repository.willLoad(transcript: [], for: session.id)
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))

        // When: the load has started and not yet answered.
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.transcript, .loading)
        XCTAssertFalse(sut.canSend)
        await waitUntil { sut.transcript == .loaded }
        XCTAssertTrue(sut.canSend)
    }

    func test_firstSend_takesTheServerNamedContextAsLoaded_soReappearingLoadsNothingOverTheTurn() async throws {
        // Given: no call creates a session on the real path; the turn's first frame names the
        // context the server put the message in, which the chat takes as its loaded session.
        repository.willNameContext("ctx-1")
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-1", contextID: ""), .textReplaced(id: "a", text: "Hello"), .finished(.completed)
        ])
        let sut = makeSUT()
        sut.send(.draftChanged("Hi"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // When
        sut.send(.viewAppeared)
        await settle()

        // Then: nothing was loaded over the turn, and coming back only asked the cheap check.
        XCTAssertEqual(sut.transcript, .loaded)
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "latestTaskStatus"])
        XCTAssertEqual(sut.blocks.count, 2)
    }

    // MARK: - Private

    private func makeSUT(session: A2AContextSummary? = nil) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, a2aRepository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// A chat whose streaming turn the user just stopped, once the server was asked to stop it.
    private func stoppedSUT() async throws -> A2ATurnEngine {
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-9/a" }
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle && repository.recordedCancelledRuns.count == 1 }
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
