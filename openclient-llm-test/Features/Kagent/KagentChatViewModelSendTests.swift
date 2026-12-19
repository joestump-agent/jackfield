//
//  KagentChatViewModelSendTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How a chat sends a message the session cannot take yet. kagent refuses a send while its
/// previous input is still settling, or while a lifecycle operation holds the session, and says
/// it may be asked again: the chat tries the same message under the same id until the server
/// takes it or its bound of waits passes. A send that never lands returns to the composer, and
/// the transcript gives up the row shown for a message the server says it never took.
@MainActor
final class KagentChatViewModelSendTests: XCTestCase {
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

    // MARK: - Retrying a refusal

    func test_sendRefused_busySession_retriesUnderTheSameMessageID_untilItIsTaken() async throws {
        // Given: the session refuses the first ask as still busy and takes the second.
        repository.willStreamTurns(events: [
            [.failed(.sendNotAccepted(retryAfter: 0.1))],
            [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Hi"), .finished(.completed)]
        ])
        let sut = makeSUT(session: session)
        let waits = DelayRecorder()

        // When
        sut.sendRetryWait = { seconds in await waits.record(seconds) }
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }
        await settle()

        // Then: both asks sent the same message under the same id, and the pause first was the one
        // the refusal asked for.
        XCTAssertEqual(repository.recordedTurns.count, 2)
        XCTAssertEqual(repository.recordedTurns[0], repository.recordedTurns[1])
        let recorded = await waits.all
        XCTAssertEqual(recorded, [0.1])

        // And: the turn completed as one, with the single row the user sent.
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Hi"])
        XCTAssertEqual(failureNotices(in: sut), [])
        XCTAssertEqual(sut.draft, "")
    }

    func test_sendRefused_sessionNotReady_retriesWithTheBasePause_untilItIsTaken() async throws {
        // Given: a lifecycle operation holds the session, and the refusal names no pause.
        repository.willStreamTurns(events: [
            [.failed(.sendNotAccepted(retryAfter: nil))],
            [.textReplaced(id: "a", text: "Hi"), .finished(.completed)]
        ])
        let sut = makeSUT(session: session)
        let waits = DelayRecorder()

        // When
        sut.sendRetryWait = { seconds in await waits.record(seconds) }
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }
        await settle()

        // Then: the not-ready refusal is retried too, on the base pause.
        XCTAssertEqual(repository.recordedTurns.count, 2)
        let recorded = await waits.all
        XCTAssertEqual(recorded, [KagentChatViewModel.sendRetryBaseDelay])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Hi"])
    }

    func test_sendRefused_boundPasses_draftReturnsAndTheUnsentRowGoes() async throws {
        // Given: every ask is refused while the session stays busy.
        repository.willStream(events: [.failed(.sendNotAccepted(retryAfter: 0.1))])
        let sut = makeSUT(session: session)
        let waits = DelayRecorder()

        // When
        sut.sendRetryWait = { seconds in await waits.record(seconds) }
        sut.send(.draftChanged("Hello there"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && !sut.draft.isEmpty }
        await settle()

        // Then: the chat retried until the bound of waits passed, always under one message id.
        let recorded = await waits.all
        XCTAssertGreaterThan(recorded.count, 1)
        XCTAssertEqual(recorded.count, repository.recordedTurns.count - 1)
        XCTAssertEqual(Set(repository.recordedTurns.map(\.messageID)).count, 1)

        // And: the message is back where the user typed it, the transcript holds no row claiming
        // it was sent, and a notice says why the send gave up.
        XCTAssertEqual(sut.draft, "Hello there")
        XCTAssertFalse(sut.blocks.contains { if case .userMessage = $0 { return true } else { return false } })
        XCTAssertEqual(
            failureNotices(in: sut), [KagentError.sendNotAccepted(retryAfter: 0.1).localizedDescription]
        )
        XCTAssertTrue(sut.canSend)
    }

    // MARK: - Leaving a refused send

    func test_stop_duringTheRetryWait_endsAsStoppedWithoutAskingAgain() async throws {
        // Given: a refused send waiting out its pause, on a wait the stop must interrupt.
        repository.willStream(events: [.failed(.sendNotAccepted(retryAfter: 0.1))])
        let sut = makeSUT(session: session)
        sut.sendRetryWait = { _ in try? await Task.sleep(nanoseconds: 30_000_000_000) }
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        // The refusal has been taken over and the retry is in its pause: one ask landed, one
        // attempt is counted, and the turn is back to sending.
        await waitUntil { repository.recordedTurns.count == 1 && sut.sendRetry?.attempts == 1 }

        // When
        sut.send(.stopTapped)
        await waitUntil { sut.phase == .idle }
        await settle()

        // Then: the turn ended as a stopped one, with no further ask and the row left as it was.
        XCTAssertEqual(repository.recordedTurns.count, 1)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
        XCTAssertEqual(sut.blocks.last, .notice(.turnEnded(id: sut.blocks[1].id, state: .cancelled)))
        XCTAssertEqual(sut.draft, "")
    }

    func test_sendFailed_unavailableStream_isNotRetriedAsARefusal() async throws {
        // Given: the stream fails as unavailable, which is a lost stream, not a refusal.
        repository.willStream(events: [.failed(.unavailable)])
        repository.willLoad(
            transcript: [.message(id: "user-1", role: .user, text: "Something earlier")], for: session.id
        )
        let sut = makeSUT(session: session)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && !self.failureNotices(in: sut).isEmpty }
        await settle()

        // Then: the message was sent once and the lost-turn report stands, as before.
        XCTAssertEqual(repository.recordedTurns.count, 1)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", nil])
        XCTAssertEqual(sut.draft, "")
    }

    // MARK: - Backoff

    func test_sendRefused_waitsDoubleAndStopAtTheLongestPause() async throws {
        // Given: a busy refusal that asks for a tenth of a second, on a send that never lands.
        repository.willStream(events: [.failed(.sendNotAccepted(retryAfter: 0.1))])
        let sut = makeSUT(session: session)
        let waits = DelayRecorder()
        sut.sendRetryWait = { seconds in await waits.record(seconds) }
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && !sut.draft.isEmpty }
        await settle()

        // Then: the waits start at the server's ask, double, and never pass the longest pause.
        let recorded = await waits.all
        XCTAssertEqual(recorded.first, 0.1)
        XCTAssertLessThanOrEqual(recorded.max() ?? 0, KagentChatViewModel.maximumSendRetryDelay)
        XCTAssertLessThanOrEqual(recorded.reduce(0, +), KagentChatViewModel.maximumSendRetryWindow)
        var previous = 0.0
        for delay in recorded {
            XCTAssertGreaterThanOrEqual(delay, previous)
            previous = delay
        }
    }

    // MARK: - Private

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func failureNotices(in sut: KagentChatViewModel) -> [String] {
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

/// Keeps the pauses a retried send asked the seam to wait out.
private actor DelayRecorder {
    private var recorded: [TimeInterval] = []

    func record(_ seconds: TimeInterval) {
        recorded.append(seconds)
    }

    var all: [TimeInterval] {
        recorded
    }
}
