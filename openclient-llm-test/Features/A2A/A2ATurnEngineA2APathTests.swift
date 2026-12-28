//
//  A2ATurnEngineA2APathTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 25/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Turns over `a2aRepository`, the only path the app builds. The other engine tests mostly inject
/// the kagent compatibility repository, which the app never has.
@MainActor
final class A2ATurnEngineA2APathTests: XCTestCase {
    private let reply: [A2ATurnEvent] = [
        .taskStarted(id: "task-1", contextID: "context-1"),
        .textReplaced(id: "a", text: "Hi"),
        .finished(.completed)
    ]

    func test_startTurn_openContext_sendsOverA2A() async throws {
        let repository = ScriptedA2ARepository()
        repository.willStream(events: reply)
        let sut = makeSUT(repository, contextID: "context-1")

        for try await _ in sut.startTurn(makeRequest()) {}

        XCTAssertEqual(repository.recordedTurns.map(\.contextID), ["context-1"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Hi"])
    }

    func test_startTurn_newChat_letsTheServerNameTheContext() async throws {
        let repository = ScriptedA2ARepository()
        repository.willStream(events: reply)
        let sut = makeSUT(repository, contextID: nil)

        for try await _ in sut.startTurn(makeRequest()) {}

        XCTAssertEqual(repository.recordedTurns.map(\.contextID), [""])
        // The server names the context in the turn's first frame; no call ever names a session.
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
    }

    func test_refusedSend_isRetriedOverA2AUnderTheSameID() async {
        let repository = ScriptedA2ARepository()
        repository.willStreamTurns(events: [[.failed(.invalidParameters)], reply])
        let sut = makeSUT(repository, contextID: "context-1")
        sut.sendRetryWait = { _ in }

        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        for _ in 0..<500 where sut.phase != .idle { try? await Task.sleep(for: .milliseconds(10)) }

        XCTAssertEqual(repository.recordedTurns.count, 2)
        XCTAssertEqual(Set(repository.recordedTurns.map(\.messageID)).count, 1)
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Hi"])
    }

    func test_stop_cancelsTheTaskOverA2A() async {
        // Given: a turn whose stream stays open once the server named its task.
        let repository = ScriptedA2ARepository()
        repository.willStream(events: [.taskStarted(id: "task-1", contextID: "context-1")], keepingStreamOpen: true)
        let sut = makeSUT(repository, contextID: "context-1")
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .streaming }

        // When
        sut.send(.stopTapped)

        // Then: the server's task is what gets cancelled, over the client's `cancelTask`.
        await waitUntil { repository.recordedCancelledRuns.count == 1 && sut.phase == .idle }
        XCTAssertEqual(repository.recordedCancelledRuns.map(\.taskID), ["task-1"])
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "cancelTask"])
        XCTAssertEqual(sut.blocks.last, .notice(.turnEnded(id: sut.blocks.last?.id ?? "", state: .cancelled)))
    }

    func test_reopen_readsTheTranscriptOverA2A_andKeepsThinkingOutOfTheReply() async {
        // Given: the server stored a reply whose artifact holds a thought part and a text part.
        let repository = ScriptedA2ARepository()
        repository.willLoad(tasks: [
            KagentTurnFixtures.task(
                state: .completed,
                artifacts: [KagentTurnFixtures.artifact([
                    KagentTurnFixtures.thoughtPart("Weighing it"), KagentTurnFixtures.textPart("The answer")
                ])]
            )
        ], for: "context-1")
        let sut = makeSUT(repository, contextID: "context-1")

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then: the thinking is its own row and the reply holds only the reply.
        XCTAssertEqual(sut.blocks.compactMap(\.text), ["The answer"])
        XCTAssertEqual(sut.blocks.thoughtTexts, ["Weighing it"])
    }

    func test_reopen_whileTheRunGoesOn_attachesToTheTaskOverA2A() async {
        // Given: the session's last task is still working.
        let repository = ScriptedA2ARepository()
        repository.willLoad(tasks: [KagentTurnFixtures.task(state: .working)], for: "context-1")
        repository.willSubscribe(events: reply)
        let sut = makeSUT(repository, contextID: "context-1")

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.phase == .idle && sut.transcript == .loaded && !sut.blocks.isEmpty }

        // Then
        XCTAssertEqual(repository.recordedSubscribedTaskIDs, ["task-1"])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hi"])
        XCTAssertEqual(sut.turnOutcome, .completed)
    }

    func test_returnToTheChat_asksForNewerTasksOverA2A() async {
        // Given: a transcript already read, and a task the server dated after that.
        let repository = ScriptedA2ARepository()
        let stamp = Date(timeIntervalSince1970: 1_797_300_000)
        let task = KagentTurnFixtures.task(
            state: .completed, artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Earlier")])],
            statusTimestamp: stamp
        )
        repository.willLoad(tasks: [task], for: "context-1")
        repository.willFindActivity(Date(timeIntervalSince1970: 1_797_363_424))
        let sut = makeSUT(repository, contextID: "context-1")
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded && !sut.blocks.isEmpty }

        // When
        sut.send(.sceneBecameActive)

        // Then: one listing, asking only for what is newer than the task last seen.
        await waitUntil { repository.recordedActivityChecks.count == 1 }
        XCTAssertEqual(repository.recordedActivityChecks, [stamp])
    }

    // MARK: - Helpers

    /// Yields until the condition holds, and fails the test when it never does.
    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), "The engine never reached the expected state")
    }

    private func makeSUT(_ repository: ScriptedA2ARepository, contextID: String?) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
            session: contextID.map {
                A2AContextSummary(
                    id: $0, agentID: "kagent/coder", name: "", state: .ready, updatedAt: nil, failureMessage: nil
                )
            },
            a2aRepository: repository,
            settingsManager: MockSettingsManager(),
            conversationRepository: MockConversationRepository()
        )
    }

    private func makeRequest() -> ChatTurnRequest {
        ChatTurnRequest(
            chatID: UUID(), assistantMessageID: UUID(), messages: [ChatMessage(role: .user, content: "Hello")],
            model: LLMModel(id: "chat-model", capabilities: []), parameters: .default, systemPrompt: "",
            contextWindowTokens: nil, contextSummary: nil, contextSummaryCursorMessageID: nil, isPrivateChat: false,
            toolRegistry: ToolRegistry(tools: []), applyCompaction: { _, _, _ in }
        )
    }
}

private extension Array where Element == AgentChatBlock {
    var thoughtTexts: [String] {
        compactMap { block in
            guard case .thought(_, let text) = block else { return nil }
            return text
        }
    }
}
