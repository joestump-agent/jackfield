//
//  A2AOpenChatsViewModelTests+SessionChange.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

extension A2AOpenChatsViewModelTests {
    // MARK: - Tests - session change

    func test_send_sessionChanged_dropsTheOpenChats_andForwardsSignedOutToEach() {
        // Given: each agent's chat is open in its own conversation, on the session it was given.
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(agent: agent, session: Self.session(agent: agent), conversation: conversation)
        })
        let chats = Self.agents.map { agent in
            sut.chat(for: Conversation(title: agent.name, modelId: "kagent:\(agent.id)"), agent: agent)
        }
        XCTAssertEqual(sut.openChats.count, Self.agents.count)
        XCTAssertTrue(chats.allSatisfy { $0.session != nil })

        // When
        sut.send(.sessionChanged)

        // Then: the chats of the session that ended are gone, and each was told its session ended.
        XCTAssertTrue(sut.openChats.isEmpty)
        XCTAssertTrue(chats.allSatisfy { $0.session == nil })

        // When a conversation is opened in the new session.
        let conversation = Conversation(title: "Reviewer", modelId: "kagent:\(Self.agents[0].id)")
        let reopened = sut.chat(for: conversation, agent: Self.agents[0])

        // Then: it is a chat of the new session, not the one that was dropped.
        XCTAssertTrue(chats.allSatisfy { reopened !== $0 })
        XCTAssertEqual(reopened.conversationID, conversation.id)
    }

    func test_send_sessionChanged_closesTheStreamOfAChatStillStreaming() async {
        // Given: an open chat streaming over a held-open stream.
        let chatRepository = ScriptedA2ARepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")],
            keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(
                agent: agent, session: Self.session(agent: agent), conversation: conversation,
                repository: chatRepository
            )
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "task-9/a" }

        // When
        sut.send(.sessionChanged)

        // Then: the stream closes, the session is dropped, and the run is left to the server.
        XCTAssertNil(chat.session)
        XCTAssertTrue(chatRepository.isClientStreamCancelled)
        XCTAssertEqual(chatRepository.recordedCancelledRuns, [])
        XCTAssertTrue(chat.blocks.isEmpty)
    }

    // MARK: - Tests - repository of the session

    func test_send_viewAppeared_whenSignedOut_buildsNoRepositoryAndAsksNothing() async {
        // Given
        let repository = ScriptedA2ARepository()
        var builds = 0
        let sut = makeSUT(makeRepositories: {
            builds += 1
            return [.scripted(repository, agentID: "kagent/coder")]
        }, isSignedIn: false)

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then
        XCTAssertEqual(builds, 0)
        XCTAssertEqual(repository.recordedCalls, [])
    }

    func test_send_viewAppeared_againInTheSameSession_keepsItsRepository() async {
        // Given
        let repository = ScriptedA2ARepository()
        var builds = 0
        let sut = makeSUT(makeRepositories: {
            builds += 1
            return [.scripted(repository, agentID: "kagent/coder")]
        })
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then: the sessions are read again, from the repository built for this session.
        XCTAssertEqual(builds, 1)
        XCTAssertEqual(repository.recordedCalls.filter { $0 == "listTasks" }.count, 2)
    }

    func test_send_sessionChanged_newSession_reconcilesFromANewRepository() async {
        // Given: the sessions of the server that was signed in when the app came up.
        let previous = ScriptedA2ARepository()
        let current = ScriptedA2ARepository()
        var repositories = [previous, current]
        let sut = makeSUT(makeRepositories: { [.scripted(repositories.removeFirst(), agentID: Self.agents[0].id)] })
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // When: the user signed out and in again, possibly to another server.
        sut.send(.sessionChanged)
        await sut.settleHistoryReconciliation()

        // Then: the previous server is not asked again, and the new one is.
        XCTAssertEqual(previous.recordedCalls.filter { $0 == "listTasks" }.count, 1)
        XCTAssertEqual(current.recordedCalls.filter { $0 == "listTasks" }.count, 1)
        XCTAssertTrue(repositories.isEmpty)
    }

    // MARK: - Tests - scene events

    func test_send_sceneEvents_reachEveryOpenChat() {
        // Given
        let sut = makeSUT()
        let chats = Self.agents.map { agent in
            sut.chat(for: Conversation(title: "Chat", modelId: "kagent:\(agent.id)"), agent: agent)
        }
        chats.forEach { $0.send(.draftChanged("Draft")) }

        // When
        sut.send(.sceneEnteredBackground)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [false, false])

        // When
        sut.send(.sceneBecameActive)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [true, true])
    }

    func test_sceneBecameActive_refreshesTheAgentsBeforeTheChatsHearOfIt() {
        // Given: an open chat in the background.
        var chat: AgentChatSession?
        var chatWasInForeground: [Bool] = []
        let sut = A2AOpenChatsViewModel(
            makeRepositories: { [] },
            makeChat: { agent, _, conversation in Self.makeChat(agent: agent, conversation: conversation) },
            refreshAgents: { chatWasInForeground.append(chat?.isInForeground ?? true) },
            conversationRepository: MockConversationRepository(),
            connectivity: MockA2AConnectivityMonitor()
        )
        let opened = sut.chat(
            for: Conversation(title: "Chat", modelId: Conversation.agentModelID(for: agent.id)), agent: agent
        )
        chat = opened
        opened.send(.draftChanged("Draft"))
        sut.send(.sceneEnteredBackground)

        // When
        sut.send(.sceneBecameActive)

        // Then: the agents were read again once, while the chat still thought it was away.
        XCTAssertEqual(chatWasInForeground, [false])
        XCTAssertTrue(opened.isInForeground)
    }

    func test_streamCap_theVisibleChatKeepsItsStreamWhenItIsTheOldest() async throws {
        // Given: four conversations, each opened as its own chat, the first one on screen.
        let viewModel = makeOpenChats()
        var chats: [AgentChatSession] = []
        for index in 0..<4 {
            let conversation = Conversation(
                id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
            )
            let chat = viewModel.chat(for: conversation, agent: agent)
            chat.session = A2AContextSummary(
                id: "sess-\(index)", agentID: "kagent/coder", name: "Coder", state: .ready,
                updatedAt: nil, failureMessage: nil
            )
            chat.phase = .streaming
            chat.taskID = "task-\(index)"
            chats.append(chat)
        }
        viewModel.markVisible(chats[0])

        // When: each chat begins streaming in turn, past the cap of three.
        for chat in chats { chat.onTurnBeganStreaming?() }

        // Then: the visible chat keeps its stream even though it is the oldest, and the oldest
        // hidden stream is the one that yields.
        XCTAssertEqual(viewModel.streamingChats.count, 3)
        XCTAssertTrue(viewModel.streamingChats.contains { $0.chat === chats[0] })
        XCTAssertFalse(viewModel.streamingChats.contains { $0.chat === chats[1] })
        XCTAssertTrue(chats[1].needsResume)
    }

    func test_chatReusesTheChatAlreadyOpenOnTheBoundContext() async throws {
        // Given: two conversations bound to the same A2A context, as a first turn can leave.
        let viewModel = makeOpenChats()
        let first = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let second = Conversation(id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"))
        let openChat = viewModel.chat(for: first, agent: agent)
        openChat.agentContextID = "ctx-1"
        viewModel.boundContextIDs = [first.id: "ctx-1", second.id: "ctx-1"]

        // When
        let reused = viewModel.chat(for: second, agent: agent)

        // Then
        XCTAssertTrue(reused === openChat)
    }

    func test_noteChatTargetChanged_closesTheSupersededChat() async throws {
        // Given: two chats on the same context, one of them streaming.
        let viewModel = makeOpenChats()
        let firstConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let secondConversation = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder")
        )
        let firstChat = viewModel.chat(for: firstConversation, agent: agent)
        firstChat.session = A2AContextSummary(
            id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )
        firstChat.agentContextID = "ctx-1"
        firstChat.phase = .streaming
        firstChat.taskID = "task-1"
        firstChat.onTurnBeganStreaming?()
        let secondChat = viewModel.chat(for: secondConversation, agent: agent)
        secondChat.session = A2AContextSummary(
            id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
        )

        // When: the second chat's target changes onto the first chat's context.
        secondChat.onTargetChanged?()

        // Then: the superseded chat gives up its stream and leaves the owner.
        XCTAssertTrue(firstChat.needsResume)
        XCTAssertFalse(viewModel.openChats.contains { $0 === firstChat })
        XCTAssertTrue(viewModel.openChats.contains { $0 === secondChat })
        XCTAssertTrue(viewModel.contextChats["ctx-1"] === secondChat)
    }
}
