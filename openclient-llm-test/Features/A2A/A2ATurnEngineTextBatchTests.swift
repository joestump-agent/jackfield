//
//  A2ATurnEngineTextBatchTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Streamed text that reaches the rows together. The interval is an hour unless a test is about its end, so text waits
/// until something other than the clock shows it.
@MainActor
final class A2ATurnEngineTextBatchTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var conversations: MockConversationRepository!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
    )
    private let toolCall = AgentToolActivity(
        id: "a/1", callID: "call-1", name: "read", arguments: "{}", response: nil, usage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        conversations = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Batching

    func test_streamedText_changesTheRowsOncePerInterval_andCountsEveryFrame() async {
        // Given
        let words = (0..<200).map { "\($0) " }
        let sut = makeSUT()

        // When: a turn brings 200 pieces of text within one interval, and a status after them.
        let statusAt = Date(timeIntervalSince1970: 1_000)
        await stream(words.map { .textAppended(id: "a", text: $0) } + [.statusTimestamp(statusAt)], into: sut)

        // Then: the rows changed for the user's message and the first piece, which shows at once.
        XCTAssertEqual(texts(in: sut), ["Hello", "0 "])
        XCTAssertEqual(sut.transcriptRevision, 2)
        XCTAssertEqual(sut.liveReply.revision, 0)

        // And: the silence watch still sees every event, and the newest status, as they arrive.
        XCTAssertEqual(sut.streamFrameCount, 202)
        XCTAssertEqual(sut.streamStatusAt, statusAt)

        // When
        sut.flushText()

        // Then
        XCTAssertEqual(texts(in: sut), ["Hello", words.joined()])
        XCTAssertEqual(sut.liveReply.revision, 1)
        XCTAssertEqual(sut.transcriptRevision, 2)
    }

    func test_waitingText_showsWhenTheIntervalEnds() async {
        // Given
        let sut = makeSUT(textFlushInterval: .milliseconds(1))

        // When
        sut.apply(.textAppended(id: "a", text: "One"))
        sut.apply(.textAppended(id: "a", text: " two"))

        // Then
        await waitUntil { texts(in: sut) == ["One two"] }

        // And: text that comes after a quiet interval shows at once again.
        await waitUntil { sut.textBatch.flushTask == nil }
        sut.apply(.textAppended(id: "a", text: " three"))
        XCTAssertEqual(texts(in: sut), ["One two three"])
    }

    func test_batchedText_leavesTheRowsThatOneEventAtATimeWould() {
        // Given: replies and thinking that take turns, replace each other, and go back to an earlier row.
        let events: [AgentTurnEvent] = [
            .thoughtAppended(id: "a/thought", text: "Hm"), .thoughtAppended(id: "a/thought", text: "m"),
            .textAppended(id: "a", text: "One"), .textAppended(id: "a", text: " two"),
            .textAppended(id: "b", text: "Three"), .textReplaced(id: "b", text: "Four"),
            .textAppended(id: "b", text: " five"), .textAppended(id: "a", text: " and a half"),
            .textAppended(id: "b/thought", text: "Wait"), .thoughtReplaced(id: "a/thought", text: "Aha"),
            .thoughtAppended(id: "a/thought", text: "!"), .textAppended(id: "b", text: " six")
        ]
        let single = makeSUT()
        let batched = makeSUT()

        // When
        for event in events {
            single.apply(event)
            single.flushText()
            batched.apply(event)
        }
        batched.flushText()

        // Then
        XCTAssertEqual(batched.blocks, single.blocks)
        XCTAssertEqual(batched.streamingBlockID, single.streamingBlockID)
        XCTAssertEqual(batched.blocks, [
            .thought(id: "a/thought", text: "Aha!"),
            .agentText(id: "a", text: "One two and a half", isStreaming: false),
            .agentText(id: "b", text: "Four five six", isStreaming: true),
            .thought(id: "b/thought", text: "Wait")
        ])
    }

    // MARK: - Tests — Shown at once

    func test_eventThatIsNotText_showsTheWaitingTextBeforeIt() {
        let events: [(String, AgentTurnEvent)] = [
            ("tool call", .toolCall(toolCall)),
            ("tool result", .toolResult(AgentToolActivity(
                id: "a/2", callID: "call-2", name: "read", arguments: "{}", response: "Done", usage: nil
            ))),
            ("surface", .a2ui(A2UIBatch(id: "a/a2ui/1", messages: [Data("{}".utf8)], surfaceIDs: []))),
            ("question", .questionAsked(KagentTurnFixtures.singleRequest)),
            ("end", .finished(.completed)),
            ("failure", .failed(.unavailable))
        ]
        for (name, event) in events {
            // Given
            let sut = makeSUT()
            sut.apply(.textAppended(id: "a", text: "One"))
            sut.apply(.textAppended(id: "a", text: " two"))
            XCTAssertEqual(texts(in: sut), ["One"], name)

            // When
            sut.apply(event)

            // Then
            XCTAssertEqual(texts(in: sut), ["One two"], name)
            XCTAssertEqual(sut.blocks.first?.id, "a", name)
        }
    }

    func test_stop_showsTheWaitingTextAtOnce() async {
        // Given
        let sut = makeSUT()
        await stream([.textAppended(id: "a", text: "One"), .textAppended(id: "a", text: " two")], into: sut)

        // When
        sut.send(.stopTapped)

        // Then
        XCTAssertEqual(texts(in: sut), ["Hello", "One two"])
        await waitUntil { sut.phase == .idle }
        XCTAssertEqual(texts(in: sut), ["Hello", "One two"])
    }

    func test_steer_keepsTheWaitingTextOfTheTurnItReplaces() async {
        // Given
        let sut = makeSUT()
        await stream([.textAppended(id: "a", text: "One"), .textAppended(id: "a", text: " two")], into: sut)
        repository.willStream(events: [.taskStarted(id: "task-10", contextID: "ctx-1"), .finished(.completed)])

        // When
        sut.send(.draftChanged("Rather this"))
        sut.send(.sendTapped)

        // Then
        XCTAssertEqual(texts(in: sut), ["Hello", "One two", "Rather this"])
        await waitUntil { sut.phase == .idle }
    }

    func test_streamThatCloses_keepsTheWaitingText() async {
        // Given
        let sut = makeSUT()
        await stream([.textAppended(id: "a", text: "One"), .textAppended(id: "a", text: " two")], into: sut)

        // When: the chat gives its stream up for another chat's.
        sut.yieldTurnStream()

        // Then: the rows and the copy the device keeps hold all that arrived, and nothing waits any more.
        XCTAssertEqual(texts(in: sut), ["Hello", "One two"])
        XCTAssertNil(sut.textBatch.flushTask)
        await sut.mirrorTask?.value
        XCTAssertEqual(conversations.conversations.first?.messages.map(\.content), ["Hello", "One two"])
    }

    func test_mirrorWrittenDuringTheTurn_holdsTheWaitingText() async {
        // Given
        let sut = makeSUT()
        await stream([.textAppended(id: "a", text: "One"), .textAppended(id: "a", text: " two")], into: sut)

        // When
        await sut.persistMirror()

        // Then
        XCTAssertEqual(conversations.conversations.first?.messages.map(\.content), ["Hello", "One two"])
    }

    func test_loadedTranscript_dropsTheTextThatWaited() {
        // Given
        let sut = makeSUT()
        sut.apply(.textAppended(id: "a", text: "One"))
        sut.apply(.textAppended(id: "a", text: " two"))

        // When
        sut.load([.message(id: "reply-1", role: .agent, text: "Stored")])
        sut.flushText()

        // Then
        XCTAssertEqual(texts(in: sut), ["Stored"])
    }

    // MARK: - Private

    private func makeSUT(textFlushInterval: Duration = .seconds(3_600)) -> A2ATurnEngine {
        let sut = A2ATurnEngine(
            agent: agent, session: session, a2aRepository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: conversations, isSignedIn: { true }
        )
        sut.textFlushInterval = textFlushInterval
        return sut
    }

    /// Sends a message whose turn brings these events and stays open, and waits until the chat has taken them all.
    private func stream(_ events: [A2ATurnEvent], into sut: A2ATurnEngine) async {
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "ctx-1")] + events, keepingStreamOpen: true
        )
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamFrameCount == events.count + 1 }
    }

    /// The user's and the agent's text rows.
    private func texts(in sut: A2ATurnEngine) -> [String] {
        sut.blocks.compactMap(\.text)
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
