//
//  A2ATurnEngineSteerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 28/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A message sent while the agent works. The chat stops the run, keeps what it replied, and sends
/// the message as the context's next turn; it waits when there is no run to stop yet.
@MainActor
final class A2ATurnEngineSteerTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    private let runningTurn: [A2ATurnEvent] = [
        .taskStarted(id: "task-1", contextID: KagentTurnFixtures.sessionID), .textReplaced(id: "a", text: "Par")
    ]
    private let nextTurn: [A2ATurnEvent] = [
        .taskStarted(id: "task-2", contextID: KagentTurnFixtures.sessionID), .textReplaced(id: "a", text: "Done"),
        .finished(.completed)
    ]

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
    }

    override func tearDown() async throws {
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Steering

    func test_send_whileTheAgentWorks_stopsTheRunAndSendsTheMessage() async throws {
        // Given
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [runningTurn, nextTurn])
        repository.willHoldCancel()
        let sut = makeSUT()
        await startTurn(in: sut)
        XCTAssertFalse(sut.canSteer)

        // When
        sut.send(.draftChanged("Rather this"))
        XCTAssertTrue(sut.canSteer)
        sut.send(.sendTapped)

        // Then: it shows at once, under what the agent had said, and leaves once the run stopped.
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", "Rather this"])
        XCTAssertEqual(sut.draft, "")
        await settle()
        XCTAssertEqual(repository.recordedCancelledRuns.map(\.taskID), ["task-1"])
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello"])

        // When
        repository.releaseCancel()
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask", "startTurn"])
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello", "Rather this"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", "Rather this", "Done"])
    }

    func test_send_whileTheAgentWorks_twice_replacesEachTurn() async throws {
        // Given
        let secondTurn: [A2ATurnEvent] = [
            .taskStarted(id: "task-3", contextID: session.id), .textReplaced(id: "a", text: "Mid")
        ]
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [runningTurn, secondTurn, nextTurn])
        let sut = makeSUT()
        await startTurn(in: sut)

        // When
        send("Second", in: sut)
        await waitUntil { sut.streamingBlockID == "task-3/a" }
        send("Third", in: sut)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns.map(\.taskID), ["task-1", "task-3"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", "Second", "Mid", "Third", "Done"])
    }

    func test_send_withNoText_leavesTheTurnRunning() async throws {
        // Given
        repository.willStream(events: runningTurn, keepingStreamOpen: true)
        let sut = makeSUT()
        await startTurn(in: sut)

        // When
        send("  ", in: sut)
        await settle()

        // Then
        XCTAssertEqual(sut.phase, .streaming)
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
    }

    // MARK: - Waiting to steer

    func test_send_beforeTheTaskIsNamed_waitsForItsName() async throws {
        // Given
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [[], nextTurn])
        let sut = makeSUT()
        send("Hello", in: sut)
        await waitUntil { sut.phase == .streaming }

        // When
        send("Rather this", in: sut)
        await settle()

        // Then: the draft stays, and one tap is enough.
        XCTAssertEqual(sut.draft, "Rather this")
        XCTAssertFalse(sut.canSteer)
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])

        // When
        await repository.deliver(.taskStarted(id: "task-1", contextID: session.id))
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns.map(\.taskID), ["task-1"])
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello", "Rather this"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Rather this", "Done"])
        XCTAssertEqual(sut.draft, "")
    }

    func test_firstMessage_steeredBeforeItsContextIsNamed_keepsTheContext() async throws {
        // Given
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [[], nextTurn])
        let sut = makeSUT(session: nil)
        send("Hello", in: sut)
        await waitUntil { sut.phase == .streaming }
        send("Rather this", in: sut)

        // When
        await repository.deliver(.taskStarted(id: "task-1", contextID: session.id))
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedTurns.last?.contextID, session.id)
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello", "Rather this"])
    }

    func test_send_waitingToSteerATurnThatEndsFirst_isSentThen() async throws {
        // Given
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [[], nextTurn])
        let sut = makeSUT()
        send("Hello", in: sut)
        await waitUntil { sut.phase == .streaming }
        send("Rather this", in: sut)

        // When
        await repository.deliver(.finished(.completed))
        repository.releaseHeldStream()
        await waitUntil { self.repository.recordedTurns.count == 2 && sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello", "Rather this"])
    }

    func test_send_waitingToSteerATurnThatLosesItsStream_leavesItAsTheDraft() async throws {
        // Given: the draft waits for the task's name when the stream closes without ending the run.
        repository.willStream(events: [], keepingStreamOpen: true)
        repository.willLoad(transcript: [], for: session.id)
        let sut = makeSUT()
        send("Hello", in: sut)
        await waitUntil { sut.phase == .streaming }
        send("Rather this", in: sut)

        // When
        repository.releaseHeldStream()
        await waitUntil { self.repository.recordedCalls.contains("listTasks") && sut.phase == .idle }
        await settle()

        // Then: nothing was steered or sent, and the Send button takes the draft back.
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello"])
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertFalse(sut.isSteering)
        XCTAssertEqual(sut.draft, "Rather this")
        XCTAssertTrue(sut.canSend)
    }

    func test_stop_whileAMessageWaitsToSteer_keepsItAsTheDraft() async throws {
        // Given
        let sut = try await unnamedSUT()
        send("Rather this", in: sut)

        // When
        sut.send(.stopTapped)
        await repository.deliver(.taskStarted(id: "task-1", contextID: session.id))
        await waitUntil { sut.phase == .idle }
        await settle()

        // Then
        XCTAssertEqual(sut.draft, "Rather this")
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
    }

    func test_send_whileAStopIsUnderWay_isSentOnceTheTurnEnds() async throws {
        // Given
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [runningTurn, nextTurn])
        let sut = makeSUT()
        await startTurn(in: sut)

        // When: both taps land before the stopped turn has ended.
        sut.send(.stopTapped)
        XCTAssertEqual(sut.phase, .cancelling)
        send("Go on", in: sut)
        await waitUntil { self.repository.recordedTurns.count == 2 && sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask", "startTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil, "Go on", "Done"])
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_send_overAMessageHeldBackByAStop_losesNeither() async throws {
        // Given: "Go on" waits for the server's answer to the stop.
        let secondTurn: [A2ATurnEvent] = [.taskStarted(id: "task-3", contextID: session.id)]
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [runningTurn, secondTurn, nextTurn])
        repository.willHoldCancel()
        let sut = makeSUT()
        await startTurn(in: sut)
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle && self.repository.recordedCancelledRuns.count == 1 }
        send("Go on", in: sut)

        // When
        send("And this", in: sut)
        await settle()
        repository.releaseCancel()
        await waitUntil { self.repository.recordedTurns.count == 3 && sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello", "Go on", "And this"])
    }

    // MARK: - Private

    private func makeSUT() -> A2ATurnEngine {
        makeSUT(session: session)
    }

    private func makeSUT(session: A2AContextSummary?) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, a2aRepository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func send(_ text: String, in sut: A2ATurnEngine) {
        sut.send(.draftChanged(text))
        sut.send(.sendTapped)
    }

    /// Sends the first message and waits for its run to show.
    private func startTurn(in sut: A2ATurnEngine) async {
        send("Hello", in: sut)
        await waitUntil { sut.streamingBlockID == "task-1/a" }
    }

    /// A chat whose message the server took without naming its task yet.
    private func unnamedSUT() async throws -> A2ATurnEngine {
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT()
        send("Hello", in: sut)
        await waitUntil { sut.phase == .streaming }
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
