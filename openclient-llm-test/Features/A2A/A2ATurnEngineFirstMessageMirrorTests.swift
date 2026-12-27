//
//  A2ATurnEngineFirstMessageMirrorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A chat opened from the picker on a saved A2A agent, with no session: once its first turn ends
/// its transcript is in the local conversation store, which is what the sidebar lists.
@MainActor
final class A2ATurnEngineFirstMessageMirrorTests: XCTestCase {
    private var conversations: MockConversationRepository!

    override func setUp() async throws {
        try await super.setUp()
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        conversations = nil
        try await super.tearDown()
    }

    func test_finishedTurn_leavesTheChatInRecentsWithItsBinding() async throws {
        // Given
        let repository = ScriptedA2ARepository()
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "context-1"), .textReplaced(id: "a", text: "Hi"), .finished(.completed)
        ])
        let sut = makeSUT(repository)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { !self.conversations.agentBindings.isEmpty }

        // Then
        let conversation = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(conversation.messages.map(\.content), ["Hello", "Hi"])
        XCTAssertEqual(conversation.modelId, Conversation.agentModelID(for: sut.agentID))
        XCTAssertEqual(conversations.agentBindings.first?.conversationId, conversation.id)
        XCTAssertEqual(conversations.agentBindings.first?.agentID, sut.agentID)
        XCTAssertEqual(conversations.agentBindings.first?.contextID, "context-1")
    }

    // MARK: - Helpers

    private func makeSUT(_ repository: ScriptedA2ARepository) -> A2ATurnEngine {
        let agent = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "stumpy",
            description: "",
            skills: [],
            authentication: .none
        )
        return A2ATurnEngine(
            agent: KagentAgentSummary(a2a: agent),
            a2aRepository: repository,
            conversationRepository: conversations,
            isSignedIn: { true }
        )
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), "The chat never reached the local conversation store")
    }
}
