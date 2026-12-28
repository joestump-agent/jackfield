//
//  A2ATurnEngineStopTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 28/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How a chat goes on after a stop. An agent refuses a context's next message while a run of it
/// is still working, so the message sent after a stop waits for the server's answer to it, one
/// refused all the same is tried again, and a run is stopped even when the user was faster than
/// the frame that names it.
@MainActor
final class A2ATurnEngineStopTests: XCTestCase {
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

    // MARK: - Sending after a stop

    func test_sendAfterStop_waitsForTheServerToAnswerTheStop() async throws {
        // Given: a stopped turn whose cancel the server has not answered.
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [runningTurn, nextTurn])
        repository.willHoldCancel()
        let sut = makeSUT()
        await startTurn(in: sut)
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle && self.repository.recordedCancelledRuns.count == 1 }

        // When
        send("Go on", in: sut)
        await settle()

        // Then: the message shows, and has not left yet.
        XCTAssertEqual(sut.phase, .sending)
        XCTAssertEqual(sut.blocks.last?.text, "Go on")
        XCTAssertEqual(repository.recordedTurns.map(\.text), ["Hello"])

        // When
        repository.releaseCancel()
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask", "startTurn"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil, "Go on", "Done"])
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_sendAfterStop_stoppedWhileItWaits_isNeverSent() async throws {
        // Given: a message that waits for the server's answer to the stop before it.
        repository.willStreamTurnsHeldOpenUntilTheLast(events: [runningTurn, nextTurn])
        repository.willHoldCancel()
        let sut = makeSUT()
        await startTurn(in: sut)
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle && self.repository.recordedCancelledRuns.count == 1 }
        send("Go on", in: sut)
        await settle()

        // When
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }
        repository.releaseCancel()
        await settle()

        // Then: nothing of it reached the server, so nothing is said to run there.
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par", nil, "Go on", nil])
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_stop_beforeTheMessageLeft_sendsNothing() async throws {
        // Given
        repository.willStream(events: nextTurn)
        let sut = makeSUT()

        // When: both taps land before the send's task runs.
        send("Hello", in: sut)
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }
        await settle()

        // Then
        XCTAssertEqual(repository.recordedCalls, [])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    // MARK: - Refused as busy

    func test_send_refusedWhileTheLastRunStillWorks_isTriedAgainUntilItIsTaken() async throws {
        // Given: the refusal kagent gives a context with a working task, which names no reason.
        repository.willStreamTurns(events: [[.failed(.unsupportedOperation)], nextTurn])
        let sut = makeSUT()
        sut.sendRetryWait = { _ in }

        // When
        send("Go on", in: sut)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedTurns.count, 2)
        XCTAssertEqual(Set(repository.recordedTurns.map(\.messageID)).count, 1)
        XCTAssertEqual(sut.blocks.map(\.text), ["Go on", "Done"])
    }

    func test_send_refusedForGood_saysTheAgentIsBusy_andKeepsWhatWasTypedSince() async throws {
        // Given
        repository.willStream(events: [.failed(.unsupportedOperation)])
        let sut = makeSUT()
        sut.sendRetryWait = { _ in await MainActor.run { sut.send(.draftChanged("And this")) } }

        // When
        send("Go on", in: sut)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(sut.draft, "Go on\n\nAnd this")
        XCTAssertEqual(
            failureNotices(in: sut), [AgentChatError.sendNotAccepted(retryAfter: nil).localizedDescription]
        )
    }

    func test_firstMessage_ofAnAgentThatDoesNotSupportIt_isNotTriedAgain() async throws {
        // Given: a chat with no context has no earlier run that could be in the way.
        repository.willStream(events: [.failed(.unsupportedOperation)])
        let sut = makeSUT(session: nil)
        sut.sendRetryWait = { _ in }

        // When
        send("Hello", in: sut)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedTurns.count, 1)
        XCTAssertEqual(sut.draft, "Hello")
        XCTAssertEqual(failureNotices(in: sut), [AgentChatError.unsupportedOperation.localizedDescription])
    }

    // MARK: - Stopping before the task is named

    func test_stop_beforeTheTaskIsNamed_stopsTheRunOnceAFrameNamesIt() async throws {
        // Given
        let sut = try await unnamedSUT()

        // When
        sut.send(.stopTapped)
        await settle()

        // Then: the turn is followed for the name of its task.
        XCTAssertEqual(sut.phase, .cancelling)
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])

        // When
        await repository.deliver(.taskStarted(id: "task-1", contextID: session.id))
        await waitUntil { sut.phase == .idle && self.repository.recordedCancelledRuns.count == 1 }
        await settle()

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns.map(\.taskID), ["task-1"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_stop_tappedAgainBeforeTheTaskIsNamed_endsTheTurnAtOnce() async throws {
        // Given
        let sut = try await unnamedSUT()
        sut.send(.stopTapped)
        await settle()

        // When
        sut.send(.stopTapped)
        await waitUntil { sut.blocks.count == 3 }

        // Then
        XCTAssertEqual(sut.phase, .idle)
        XCTAssertEqual(failureNotices(in: sut), ["The agent may still be running on the server."])
    }

    func test_stop_ofASendTheServerThenRefuses_endsAsStoppedWithoutAskingAgain() async throws {
        // Given
        let sut = try await unnamedSUT()
        sut.sendRetryWait = { _ in }
        sut.send(.stopTapped)

        // When
        repository.dropOpenStreams(failingWith: .unsupportedOperation)
        await waitUntil { sut.phase == .idle }
        await settle()

        // Then
        XCTAssertEqual(repository.recordedTurns.count, 1)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_backgroundTimeExpired_whileAStopWaitsForTheTask_endsAsStoppedAndNeverResumes() async throws {
        // Given
        let sut = try await unnamedSUT()
        sut.send(.stopTapped)
        await settle()

        // When
        sut.backgroundTimeExpired()
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertFalse(sut.needsResume)
        XCTAssertEqual(sut.blocks.dropFirst().first, .notice(.turnEnded(id: sut.blocks[1].id, state: .cancelled)))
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
