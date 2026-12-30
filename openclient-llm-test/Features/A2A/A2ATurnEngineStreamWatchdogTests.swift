//
//  A2ATurnEngineStreamWatchdogTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The watch of a streaming turn that has gone quiet: a kagent stream carries no heartbeat, so a
/// connection dropped without an error would otherwise be waited out to the stream's hour-long
/// idle timeout. The watch asks the server for the task (`getTask`) on a beat and attaches to the
/// task again only when the server says the run moved on past what the stream delivered. The
/// beats here run on an injected interval, and the decisions are taken one at a time by calling
/// the tick, so nothing in the suite waits on the clock.
@MainActor
final class A2ATurnEngineStreamWatchdogTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var background: MockStreamingBackgroundUseCase!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    /// A task status timestamp newer than anything the streamed frames said.
    private let changedAt = Date(timeIntervalSince1970: 2_000)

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

    // MARK: - One beat's decision

    func test_streamWatchdogTick_taskMovedOn_closesTheStreamAndAttachesToTheTask() async throws {
        // Given: a turn streaming on a task, with nothing newer asked about yet.
        let sut = try await quietStreamingSUT()

        // When: the server says a status newer than anything the stream delivered.
        repository.willFindActivity(changedAt)
        repository.willSubscribe(events: [
            .taskStarted(id: "task-7", contextID: "task-7"), .textReplaced(id: "a", text: "The whole answer"), .finished(.completed)
        ])
        await sut.streamWatchdogTick(for: sut.turnGeneration)
        await waitUntil { sut.phase == .idle }

        // Then: the stream was closed without stopping the run, the task attached to again, and
        // the snapshot rebuilt the reply. With no status timestamp spoken yet, the answer was held
        // against the chat's wider watermark, which was nothing.
        XCTAssertEqual(repository.recordedGetTaskIDs, ["task-7"])
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "getTask", "subscribeToTask"])
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, ["task-7"])
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "The whole answer"])
        XCTAssertEqual(sut.latestActivityAt, changedAt)
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_streamWatchdogTick_taskNotMovedOn_keepsTheStream() async throws {
        // Given: a turn streaming a long tool call that has not advanced.
        let sut = try await quietStreamingSUT()

        // When
        repository.willFindActivity(nil)
        let keeps = await sut.streamWatchdogTick(for: sut.turnGeneration)
        await settle()

        // Then: nothing the stream missed, so the connection it has stands.
        XCTAssertTrue(keeps)
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, [])
        XCTAssertFalse(repository.isClientStreamCancelled)
        XCTAssertEqual(sut.phase, .streaming)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Par"])
    }

    func test_streamWatchdogTick_answerNotNewerThanTheStreamsWatermark_keepsTheStream() async throws {
        // Given: a stream whose frames carried a status, and an answer from before it.
        let sut = try await quietStreamingSUT()
        sut.streamStatusAt = changedAt

        // When
        repository.willFindActivity(Date(timeIntervalSince1970: 1_000))
        let keeps = await sut.streamWatchdogTick(for: sut.turnGeneration)

        // Then: the answer is newer than the chat's wider watermark (nothing) and not newer than
        // the stream's own newest timestamp, so the decision was taken against the stream's.
        XCTAssertTrue(keeps)
        XCTAssertEqual(repository.recordedGetTaskIDs, ["task-7"])
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, [])
        XCTAssertFalse(repository.isClientStreamCancelled)
        XCTAssertNil(sut.latestActivityAt)
    }

    func test_streamWatchdogTick_probeFails_keepsTheStreamQuietly() async throws {
        // Given
        let sut = try await quietStreamingSUT()

        // When: the server does not answer the ask.
        repository.willFailActivityCheck(with: .transportFailure)
        let keeps = await sut.streamWatchdogTick(for: sut.turnGeneration)
        await settle()

        // Then: the stream stands and nothing says the watch failed.
        XCTAssertTrue(keeps)
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, [])
        XCTAssertFalse(repository.isClientStreamCancelled)
        XCTAssertEqual(sut.streamingBlockID, "task-7/a")
        XCTAssertEqual(failureNotices(in: sut), [])
    }

    func test_streamWatchdogTick_runAlreadyFinished_catchupReadsTheWholeReplyBack() async throws {
        // Given: a quiet stream whose run finished on the server, which no frame brought here.
        let sut = try await quietStreamingSUT()
        repository.willLoad(
            transcript: Self.storedEntries(messages: [
                (messageID: "user-1", role: .user, text: "Hello"),
                (messageID: "a", role: .agent, text: "The whole answer")
            ]),
            for: session.id
        )
        // A task that already ended refuses a stream, as the server says.
        repository.willSubscribe(events: [.failed(.unsupportedOperation)])

        // When
        repository.willFindActivity(changedAt)
        await sut.streamWatchdogTick(for: sut.turnGeneration)
        await waitUntil { sut.blocks.map(\.text) == ["Hello", "The whole answer"] }

        // Then: the lost attach is caught up the way a dropped stream is, and the notice the
        // whole reply replaced stays off the transcript.
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, ["task-7"])
        XCTAssertEqual(failureNotices(in: sut), [])
        XCTAssertEqual(sut.phase, .idle)
    }

    // MARK: - The watermark the ask reads

    func test_streamFramesCarryTheirTimestamp_watchAsksFromItNotTheWiderWatermark() async throws {
        // Given: a chat holding a wider watermark, and a stream whose own frames say newer ones.
        let (raw, events) = AsyncStream<AgentTurnEvent>.makeStream()
        let sut = makeSUT(session: session)
        sut.noteActivity(at: Date(timeIntervalSince1970: 500))
        let generation = sut.turnGeneration
        let followTask = Task {
            await sut.follow(
                AgentTurnStream(cancel: {}) { continuation in
                    for await event in raw { continuation.yield(event) }
                },
                for: generation,
                into: A2ATurnEngine.makeContinuation()
            )
        }
        KagentTurnFixtures.statusUpdate(.working, taskID: "task-7").forEach { events.yield($0) }
        KagentTurnFixtures.statusUpdate(.working, taskID: "task-7", timestamp: changedAt).forEach { events.yield($0) }
        await waitUntil { sut.streamStatusAt == changedAt }
        await waitUntil { sut.taskID == "task-7" }

        // When: the server's answer is newer than the chat's wider watermark and older than the
        // timestamp the stream itself delivered.
        repository.willFindActivity(Date(timeIntervalSince1970: 1_000))
        await sut.streamWatchdogTick(for: generation)

        // Then: it is not news the stream missed, so the stream and its watch stand.
        XCTAssertEqual(repository.recordedGetTaskIDs, ["task-7"])
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, [])
        XCTAssertNotNil(sut.streamWatchdogTask)

        // Then: the stream ending leaves the turn, and its watch, ended with it.
        events.finish()
        await followTask.value
        XCTAssertNil(sut.streamWatchdogTask)
    }

    // MARK: - The beat

    func test_quietStream_beatKeepsAsking_andStopsWhenTheTurnIsLeft() async throws {
        // Given: a stream that stays quiet, watched on a short beat.
        let sut = try await quietStreamingSUT(interval: .milliseconds(5))
        repository.willFindActivity(nil)

        // When: the beat has come and gone a few times while frames stayed put.
        await waitUntil { repository.recordedGetTaskIDs.count >= 2 }

        // Then: each beat asks about the turn's task, and nothing else happens.
        XCTAssertEqual(Set(repository.recordedGetTaskIDs), ["task-7"])
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, [])
        XCTAssertFalse(repository.isClientStreamCancelled)

        // When: the turn is left.
        sut.send(.newChatTapped)
        await waitUntil { sut.streamWatchdogTask == nil }
        let asked = repository.recordedGetTaskIDs.count
        await settle()

        // Then: the watch is gone and asks nothing more.
        XCTAssertEqual(repository.recordedGetTaskIDs.count, asked)
    }

    func test_sceneLeavesForeground_watchStops_andReturnsWithAKeptStreamAsksNothingNew() async throws {
        // Given: a streaming turn whose frames never named a task, watched on a short beat.
        repository.willStream(events: [], keepingStreamOpen: true)
        let sut = makeSUT(session: session)
        sut.streamSilenceInterval = .milliseconds(5)
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }
        XCTAssertNotNil(sut.streamWatchdogTask)

        // When: the app leaves the foreground.
        sut.send(.sceneEnteredBackground)
        await waitUntil { sut.streamWatchdogTask == nil }

        // Then: the watch is stopped, and a task the stream never named is asked nothing.
        XCTAssertEqual(repository.recordedGetTaskIDs, [])
        let settled = sut.streamWatchdogTask
        await settle()
        XCTAssertNil(settled)

        // When: the scene comes back, and the return keeps this stream because no task names
        // another one to attach to.
        sut.send(.sceneBecameActive)
        await waitUntil { sut.streamWatchdogTask != nil }
        repository.willFindActivity(nil)
        await settle()

        // Then: the watch runs again on the kept stream and still asks nothing of an unnamed task.
        XCTAssertEqual(repository.recordedGetTaskIDs, [])
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, [])
        XCTAssertEqual(sut.phase, .streaming)
    }

    // MARK: - Private

    private func makeSUT(session: A2AContextSummary? = nil) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, a2aRepository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: background,
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// A chat whose turn streams an open session on a named task, with the stream left open and
    /// its next ask answered by nobody, so that the test can drive one beat at a time.
    private func quietStreamingSUT(interval: Duration = .seconds(600)) async throws -> A2ATurnEngine {
        repository.willStream(
            events: [.taskStarted(id: "task-7", contextID: "task-7"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(session: session)
        sut.streamSilenceInterval = interval
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-7/a" }
        return sut
    }

    /// The entries a stored task's history holds, oldest first.
    private static func storedEntries(
        messages: [(messageID: String, role: A2ARole, text: String)]
    ) -> [AgentTranscriptEntry] {
        messages.map { message in
            .message(
                id: message.messageID, role: message.role == .user ? .user : .agent, text: message.text
            )
        }
    }

    private func failureNotices(in sut: A2ATurnEngine) -> [String] {
        sut.blocks.compactMap { block in
            if case .notice(.failure(_, let message)) = block { return message }
            return nil
        }
    }

    /// Lets tasks that were scheduled run to their end.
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
