//
//  ChatViewTargetPickerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The chat shell's target picker: the switch rules between a model chat and an agent chat, and
/// the confirmation a chat awaiting its first model choice asks for.
@MainActor
final class ChatViewTargetPickerTests: XCTestCase {
    // MARK: - Properties

    private let a2aAgent = A2AAgentRecord(
        id: "kagent/coder",
        cardURL: "https://coder.test/.well-known/agent-card.json",
        endpointURL: "https://coder.test/a2a",
        tenant: "kagent",
        name: "coder",
        description: "Writes code",
        skills: [],
        authentication: .none
    )
    private var agent: A2AAgentSummary { A2AAgentSummary(a2a: a2aAgent) }
    private let model = LLMModel(id: "gpt-4")
    private let otherModel = LLMModel(id: "llama3")

    private var mockFetchModels: MockFetchModelsUseCase!
    private var mockPrepareImageAttachment: MockPrepareImageAttachmentUseCase!
    private var mockStreamMessage: MockStreamMessageUseCase!
    private var mockSaveConversation: MockSaveConversationUseCase!
    private var mockExportConversation: MockExportConversationUseCase!
    private var mockBranchConversation: MockBranchConversationUseCase!
    private var mockGetChatPreferences: MockGetChatPreferencesUseCase!
    private var mockGetConversationStarters: MockGetConversationStartersUseCase!
    private var mockAttachmentRepository: MockAttachmentRepository!
    private var mockStreamingBackground: MockStreamingBackgroundUseCase!
    private var mockNotifyStreamingCompleted: MockNotifyStreamingCompletedUseCase!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        mockFetchModels = MockFetchModelsUseCase()
        mockPrepareImageAttachment = MockPrepareImageAttachmentUseCase()
        mockStreamMessage = MockStreamMessageUseCase()
        mockSaveConversation = MockSaveConversationUseCase()
        mockExportConversation = MockExportConversationUseCase()
        mockBranchConversation = MockBranchConversationUseCase()
        mockGetChatPreferences = MockGetChatPreferencesUseCase()
        mockGetConversationStarters = MockGetConversationStartersUseCase()
        mockAttachmentRepository = MockAttachmentRepository()
        mockStreamingBackground = MockStreamingBackgroundUseCase()
        mockNotifyStreamingCompleted = MockNotifyStreamingCompletedUseCase()
    }

    override func tearDown() async throws {
        mockFetchModels = nil
        mockPrepareImageAttachment = nil
        mockStreamMessage = nil
        mockSaveConversation = nil
        mockExportConversation = nil
        mockBranchConversation = nil
        mockGetChatPreferences = nil
        mockGetConversationStarters = nil
        mockAttachmentRepository = nil
        mockStreamingBackground = nil
        mockNotifyStreamingCompleted = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// Yields until `condition` holds, or fails after a wall-clock bound.
    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }

    private func makeChatViewModel(
        conversation: Conversation? = nil,
        isPrivateChat: Bool = false,
        state: ChatViewModel.State = .loading
    ) throws -> ChatViewModel {
        ChatViewModel(
            conversation: conversation,
            isPrivateChat: isPrivateChat,
            draftStore: try makeTemporaryChatDraftStore(),
            state: state,
            fetchModelsUseCase: mockFetchModels,
            prepareImageAttachmentUseCase: mockPrepareImageAttachment,
            attachmentRepository: mockAttachmentRepository,
            streamMessageUseCase: mockStreamMessage,
            saveConversationUseCase: mockSaveConversation,
            exportConversationUseCase: mockExportConversation,
            branchConversationUseCase: mockBranchConversation,
            getChatPreferencesUseCase: mockGetChatPreferences,
            getConversationStartersUseCase: mockGetConversationStarters,
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted
        )
    }

    // MARK: - Tests — Model to model

    func test_selectModel_fromModelChat_switchesInPlace() throws {
        // Given
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = model
        loadedState.messages = [ChatMessage(role: .user, content: "Hi")]
        let viewModel = try makeChatViewModel(state: .loaded(loadedState))
        let session = AnyChatSession.model(ModelChatSession(viewModel))
        guard case .loaded(let stateBeforeSwitch) = viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        let chatIDBefore = stateBeforeSwitch.chatID

        // When
        let selection = ChatTargetSwitch.selectModel(from: session, otherModel)

        // Then: the same chat keeps its identity and its messages, with the new model.
        guard case .model(let switchedSession) = selection.session else {
            XCTFail("Expected a model session")
            return
        }
        XCTAssertEqual(switchedSession.selectedModel, otherModel)
        guard case .loaded(let loadedState) = viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.chatID, chatIDBefore)
        XCTAssertEqual(loadedState.messages.count, 1)
        XCTAssertNil(selection.pending)
        XCTAssertNil(selection.opened)
    }

    func test_selectModel_inEmptyChat_justSetsTheTarget() throws {
        // Given
        let viewModel = try makeChatViewModel(state: .loaded(ChatViewModel.LoadedState()))
        let session = AnyChatSession.model(ModelChatSession(viewModel))

        // When
        let selection = ChatTargetSwitch.selectModel(from: session, model)

        // Then
        guard case .loaded(let loadedState) = viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedModel, model)
        XCTAssertTrue(loadedState.messages.isEmpty)
        XCTAssertNil(selection.pending)
    }

    func test_selectModel_emptyChat_regeneratesStartersForNewTarget() async throws {
        // Given
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = model
        mockGetConversationStarters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let viewModel = try makeChatViewModel(state: .loaded(loadedState))
        let session = AnyChatSession.model(ModelChatSession(viewModel))

        // When
        let selection = ChatTargetSwitch.selectModel(from: session, otherModel)

        // Then
        await waitUntil { mockGetConversationStarters.regenerateIfNeededCallCount == 1 }
        XCTAssertEqual(mockGetConversationStarters.lastRegenerationContext, .model)
        guard case .model(let switchedSession) = selection.session else {
            XCTFail("Expected a model session")
            return
        }
        XCTAssertEqual(switchedSession.selectedModel, otherModel)
    }

    func test_selectModel_awaitingSelection_setsThePendingSwitch_thenConfirms() throws {
        // Given
        var loadedState = ChatViewModel.LoadedState()
        loadedState.awaitingModelSelection = true
        loadedState.availableModels = [model, otherModel]
        let viewModel = try makeChatViewModel(state: .loaded(loadedState))
        let session = AnyChatSession.model(ModelChatSession(viewModel))

        // When
        let selection = ChatTargetSwitch.selectModel(from: session, otherModel)

        // Then: a chat without a saved model asks for confirmation before the switch.
        let pending = try XCTUnwrap(selection.pending)
        XCTAssertEqual(pending.model, otherModel)
        guard case .loaded(let stateBeforeConfirm) = viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertNil(stateBeforeConfirm.selectedModel)

        // When
        ChatTargetSwitch.confirmModelSwitch(pending, in: selection.session)

        // Then
        guard case .loaded(let loadedState) = viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedModel, otherModel)
    }

    // MARK: - Tests — Model to agent

    func test_selectAgent_fromModelChat_startsANewAgentChat() throws {
        // Given
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = model
        loadedState.messages = [ChatMessage(role: .user, content: "Hi")]
        let viewModel = try makeChatViewModel(state: .loaded(loadedState))
        let session = AnyChatSession.model(ModelChatSession(viewModel))

        // When
        let agentSession = ChatTargetSwitch.selectAgent(.a2a(a2aAgent))

        // Then: the agent chat is new, empty, and carries the agent as its target.
        guard case .agent(let session) = agentSession else {
            XCTFail("Expected an agent session")
            return
        }
        XCTAssertEqual(session.chatTarget, .agent(agent))
        XCTAssertTrue(session.isEmptyChat)
        XCTAssertEqual(session.composerText, "")
        XCTAssertNil(session.modelViewModel)
    }

    // MARK: - Tests — Agent to model

    func test_selectModel_fromAgentChat_startsANewModelChat() throws {
        // Given
        let engine = A2ATurnEngine(
            agent: agent, a2aRepository: ScriptedA2ARepository(), conversationRepository: MockConversationRepository()
        )
        let agentSession = AnyChatSession.agent(
            AgentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: agent)
        )

        // When
        let selection = ChatTargetSwitch.selectModel(from: agentSession, model)

        // Then: the new model chat opens on a conversation that names the chosen model.
        guard case .model(let modelSession) = selection.session else {
            XCTFail("Expected a model session")
            return
        }
        XCTAssertEqual(modelSession.viewModel.pendingConversation?.modelId, model.id)
        XCTAssertNil(selection.pending)
    }

    func test_selectModel_fromAgentChat_namesTheModelChatTheRootOpens() throws {
        // Given
        let engine = A2ATurnEngine(
            agent: agent, a2aRepository: ScriptedA2ARepository(), conversationRepository: MockConversationRepository()
        )
        let agentSession = AnyChatSession.agent(
            AgentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: agent)
        )

        // When
        let selection = ChatTargetSwitch.selectModel(from: agentSession, model)

        // Then: the root opens a conversation the new model chat runs on, with no agent behind it.
        let opened = try XCTUnwrap(selection.opened)
        guard case .model(let modelSession) = selection.session else {
            XCTFail("Expected a model session")
            return
        }
        XCTAssertEqual(opened.conversation, modelSession.viewModel.pendingConversation)
        XCTAssertEqual(opened.conversation.modelId, model.id)
        XCTAssertNil(opened.agent)
    }

    // MARK: - Tests — The chat the root opens

    func test_openedChat_forAnAgentChat_runsOnItsOwnConversationAndNamesTheAgent() throws {
        // Given: the picker started an agent chat, which the owner of the open chats keeps.
        let owner = A2AOpenChatsViewModel(conversationRepository: MockConversationRepository())
        let session = ChatTargetSwitch.selectAgent(.a2a(a2aAgent), owner: owner)
        let agentChat = try XCTUnwrap(session.agentSession)

        // When
        let opened = ChatTargetSwitch.openedChat(forAgentChat: agentChat)

        // Then: it is an agent chat the drawer lists as one, on the chat's own conversation.
        XCTAssertEqual(opened.agent, agent)
        XCTAssertEqual(opened.conversation.id, agentChat.conversationID)
        XCTAssertTrue(opened.conversation.isAgentChat)
    }

    func test_openedChat_reopensTheSameAgentChatThePickerStarted() throws {
        // Given
        let owner = A2AOpenChatsViewModel(conversationRepository: MockConversationRepository())
        let session = ChatTargetSwitch.selectAgent(.a2a(a2aAgent), owner: owner)
        let agentChat = try XCTUnwrap(session.agentSession)
        let opened = ChatTargetSwitch.openedChat(forAgentChat: agentChat)

        // When: the root opens the chat on the conversation it runs on.
        let reopened = owner.chat(for: opened.conversation, agent: try XCTUnwrap(opened.agent))

        // Then: the chat on screen is the one the picker built, not a second one on the agent.
        XCTAssertTrue(reopened === agentChat)
        XCTAssertEqual(owner.openChats.count, 1)
    }

    // MARK: - Tests — Private chat

    func test_selectAgent_fromPrivateChat_turnsPrivateOff() throws {
        // Given
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = model
        let viewModel = try makeChatViewModel(isPrivateChat: true, state: .loaded(loadedState))
        let session = AnyChatSession.model(ModelChatSession(viewModel))
        guard case .model(let modelSession) = session else {
            XCTFail("Expected a model session")
            return
        }
        XCTAssertTrue(modelSession.isPrivateChat)

        // When
        let agentSession = ChatTargetSwitch.selectAgent(.a2a(a2aAgent))

        // Then: the agent chat has no private state, so the chat is no longer private.
        guard case .agent(let agentChat) = agentSession else {
            XCTFail("Expected an agent session")
            return
        }
        XCTAssertFalse(agentChat.isPrivateChat)
        XCTAssertFalse(agentChat.canTogglePrivateChat)
    }
}
