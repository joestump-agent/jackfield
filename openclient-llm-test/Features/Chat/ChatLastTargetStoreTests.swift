//
//  ChatLastTargetStoreTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The memory of the last chat target New Chat opens with.
final class ChatLastTargetStoreTests: XCTestCase {
    // MARK: - Helpers

    /// A store over a UserDefaults suite of its own, removed with the test's data.
    private func makeStore(file: StaticString = #filePath, line: UInt = #line) throws -> ChatLastTargetStore {
        let suiteName = "ChatLastTargetStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        return ChatLastTargetStore(defaults: defaults)
    }

    private let agent = A2AAgentSummary(
        id: "kagent/coder", namespace: "kagent", name: "coder", description: "Writes code", modelName: "gpt"
    )

    // MARK: - Tests — Load

    func test_load_withoutARememberedTarget_isNil() throws {
        // Given
        let store = try makeStore()

        // Then
        XCTAssertNil(store.load())
    }

    // MARK: - Tests — Save and load

    func test_saveModel_thenLoad_returnsTheModelTarget() throws {
        // Given
        let store = try makeStore()

        // When
        store.save(.model)

        // Then
        XCTAssertEqual(store.load(), .model)
    }

    func test_saveAgent_thenLoad_returnsTheAgentWithItsIdentity() throws {
        // Given
        let store = try makeStore()

        // When
        store.save(.agent(agent))

        // Then
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded, .agent(agent))
        guard case .agent(let loadedAgent) = loaded else {
            XCTFail("Expected an agent target")
            return
        }
        XCTAssertEqual(loadedAgent.id, "kagent/coder")
        XCTAssertEqual(loadedAgent.namespace, "kagent")
        XCTAssertEqual(loadedAgent.name, "coder")
        XCTAssertEqual(loadedAgent.description, "Writes code")
        XCTAssertEqual(loadedAgent.modelName, "gpt")
    }

    func test_saveAgentWithoutTemplateDetails_thenLoad_keepsWhatTheServerReported() throws {
        // Given: an agent that references a shared template reports no description or model.
        let bareAgent = A2AAgentSummary(id: "kagent/ops", namespace: "kagent", name: "ops")
        let store = try makeStore()

        // When
        store.save(.agent(bareAgent))

        // Then
        XCTAssertEqual(store.load(), .agent(bareAgent))
    }

    func test_saveOverAnEarlierTarget_thenLoad_returnsTheNewest() throws {
        // Given
        let store = try makeStore()
        store.save(.agent(agent))

        // When
        store.save(.model)

        // Then
        XCTAssertEqual(store.load(), .model)
    }

    func test_saveModelOverAnAgent_thenLoad_returnsTheModel() throws {
        // Given
        let store = try makeStore()
        store.save(.model)

        // When
        store.save(.agent(agent))

        // Then
        XCTAssertEqual(store.load(), .agent(agent))
    }

    // MARK: - Tests — What records a target

    /// Only a choice in the picker records the last target. Opening a chat, an agent chat from
    /// Recents or a new one, leaves it alone, so New Chat follows what the user last chose.
    @MainActor
    func test_openingAChat_doesNotRecordItsTarget() throws {
        // Given: the user last chose a model, and the root renders an agent chat and a model chat.
        let shared = ChatLastTargetStore.shared
        let recorded = shared.load()
        addTeardownBlock { @MainActor in
            if let recorded {
                shared.save(recorded)
            }
        }
        shared.save(.model)
        let engine = A2ATurnEngine(
            agent: agent, a2aRepository: ScriptedA2ARepository(), conversationRepository: MockConversationRepository()
        )
        let agentChat = AgentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: agent)

        // When
        _ = ChatView(agentChat: agentChat)
        _ = ChatView(conversation: Conversation(modelId: "gpt-4"))

        // Then
        XCTAssertEqual(shared.load(), .model)
    }
}
