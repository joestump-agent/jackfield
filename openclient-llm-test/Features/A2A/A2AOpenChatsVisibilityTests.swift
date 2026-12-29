//
//  A2AOpenChatsVisibilityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Which open agent chat counts as the one on screen: looking a chat up never changes it, and a
/// chat that leaves the conversation the home view opened stays the visible one.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class A2AOpenChatsVisibilityTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var conversationsRepository: MockConversationRepository!
    private var agent: A2AAgentSummary!

    // MARK: - Setup

    override func setUp() async throws {
        conversationsRepository = MockConversationRepository()
        agent = A2AAgentSummary(
            id: "kagent/coder", namespace: "kagent", name: "coder", description: nil, modelName: nil
        )
    }

    override func tearDown() async throws {
        conversationsRepository = nil
        agent = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_chatsThatAreNeitherVisibleNorStreaming_areReleased() async throws {
        // Given: two idle chats, the second one becoming the visible one.
        let viewModel = makeOpenChats()
        let firstConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let secondConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let firstChat = viewModel.chat(for: firstConversation, agent: agent)
        viewModel.markVisible(firstChat)
        let secondChat = viewModel.chat(for: secondConversation, agent: agent)

        // When
        viewModel.markVisible(secondChat)

        // Then: the hidden idle chat is released, and asking for its conversation again makes
        // a fresh chat.
        XCTAssertEqual(viewModel.openChats.count, 1)
        XCTAssertTrue(viewModel.openChats.first === secondChat)
        let reopened = viewModel.chat(for: firstConversation, agent: agent)
        XCTAssertTrue(reopened !== firstChat)
    }

    func test_chatLookupAfterAPickerSwitch_keepsTheChatOnScreen() async throws {
        // Given: a conversation's chat, moved to another agent by the picker.
        let viewModel = makeOpenChats()
        let conversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        viewModel.markVisible(viewModel.chat(for: conversation, agent: agent))
        let currentSession = AnyChatSession.agent(viewModel.chat(for: conversation, agent: agent))
        let picked = ChatTargetSwitch.selectAgent(.a2a(A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc", tenant: "", name: "Writer", description: "",
            skills: [], authentication: .none
        )), from: currentSession, owner: viewModel)
        let onScreen = try XCTUnwrap(picked.agentSession)

        // When: the home view renders again, still holding the first conversation.
        _ = viewModel.chat(for: conversation, agent: agent)

        // Then
        XCTAssertTrue(viewModel.visibleChat === onScreen)
        XCTAssertTrue(viewModel.openChats.contains { $0 === onScreen })
    }

    func test_chatLookupAfterNewChatInPlace_keepsTheChatOnScreen() async throws {
        // Given: a chat on screen that leaves its conversation for a new one.
        let viewModel = makeOpenChats()
        let conversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let onScreen = viewModel.chat(for: conversation, agent: agent)
        viewModel.markVisible(onScreen)
        onScreen.send(.newChatTapped)
        XCTAssertNotEqual(onScreen.conversationID, conversation.id)

        // When: the home view renders again, still holding the first conversation.
        _ = viewModel.chat(for: conversation, agent: agent)

        // Then
        XCTAssertTrue(viewModel.visibleChat === onScreen)
        XCTAssertTrue(viewModel.openChats.contains { $0 === onScreen })
    }

    func test_chatLookupAfterAdoptingAnotherConversation_keepsTheChatOnScreen() async throws {
        // Given: a chat on screen that moves to the conversation its context is bound to.
        let viewModel = makeOpenChats()
        let conversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let kept = Conversation(id: UUID(), title: "", modelId: conversation.modelId)
        let onScreen = viewModel.chat(for: conversation, agent: agent)
        viewModel.markVisible(onScreen)
        onScreen.adoptMirroredConversation(kept)
        XCTAssertEqual(onScreen.conversationID, kept.id)

        // When: the home view renders again, still holding the first conversation.
        _ = viewModel.chat(for: conversation, agent: agent)

        // Then
        XCTAssertTrue(viewModel.visibleChat === onScreen)
        XCTAssertTrue(viewModel.openChats.contains { $0 === onScreen })
    }

    func test_modelChatOnScreen_leavesNoAgentChatVisible() async throws {
        // Given: an idle agent chat on screen.
        let viewModel = makeOpenChats()
        let conversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let chat = viewModel.chat(for: conversation, agent: agent)
        viewModel.markVisible(chat)

        // When: a model chat takes the screen, and later the app goes to the background.
        viewModel.markVisible(nil)

        // Then: the chat only stops being the visible one; it is let go with the other idle ones.
        XCTAssertNil(viewModel.visibleChat)
        XCTAssertTrue(viewModel.openChats.contains { $0 === chat })
        viewModel.send(.sceneEnteredBackground)
        XCTAssertTrue(viewModel.openChats.isEmpty)
    }

    func test_hiddenChatWithADraft_isKept() async throws {
        // Given: an idle agent chat with text typed and not sent.
        let viewModel = makeOpenChats()
        let conversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let chat = viewModel.chat(for: conversation, agent: agent)
        viewModel.markVisible(chat)
        chat.send(.draftChanged("Not sent yet"))

        // When: a model chat takes the screen and the app goes to the background.
        viewModel.markVisible(nil)
        viewModel.send(.sceneEnteredBackground)

        // Then: opening the conversation again finds the same chat and its text.
        XCTAssertTrue(viewModel.chat(for: conversation, agent: agent) === chat)
        XCTAssertEqual(chat.composerText, "Not sent yet")
    }

    // MARK: - Helpers

    private func makeOpenChats() -> A2AOpenChatsViewModel {
        A2AOpenChatsViewModel(
            makeChat: { agent, session, conversation in
                let engine = A2ATurnEngine(
                    agent: agent, session: session, conversation: conversation,
                    a2aRepository: ScriptedA2ARepository(),
                    conversationRepository: self.conversationsRepository
                )
                return AgentChatSession(
                    ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
                )
            },
            conversationRepository: conversationsRepository,
            connectivity: FakeConnectivity()
        )
    }
}

// MARK: - FakeConnectivity

/// A connectivity monitor whose stream stays silent.
private final class FakeConnectivity: A2AConnectivityMonitoring, @unchecked Sendable {
    let events: AsyncStream<A2AConnectivityEvent>
    private let continuation: AsyncStream<A2AConnectivityEvent>.Continuation

    init() {
        var continuation: AsyncStream<A2AConnectivityEvent>.Continuation!
        events = AsyncStream<A2AConnectivityEvent> { continuation = $0 }
        self.continuation = continuation
    }

    func start() {}
    func stop() { continuation.finish() }
}
