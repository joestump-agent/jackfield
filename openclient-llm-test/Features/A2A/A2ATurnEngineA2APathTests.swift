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
        XCTAssertTrue(repository.recordedSessionNames.isEmpty)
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

    // MARK: - Helpers

    private func makeSUT(_ repository: ScriptedA2ARepository, contextID: String?) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
            session: contextID.map {
                KagentSessionSummary(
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
