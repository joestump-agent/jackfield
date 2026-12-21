//
//  KagentOpenChatsViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The owner of the agent chats that are open: one chat per agent conversation, the scene and
/// session events every open chat hears, and what is running or waiting in them. Wake and
/// network-path events are covered by `KagentOpenChatsViewModelTests+Connectivity`, the
/// reconciliation into local conversations and one chat per session by
/// `KagentOpenChatsViewModelTests+History`, the stream cap by
/// `KagentOpenChatsViewModelTests+StreamCap` and `KagentOpenChatsHistoryTests`.
@MainActor
final class KagentOpenChatsViewModelTests: XCTestCase {
    // MARK: - Tests - one chat per conversation

    func test_chat_sameConversation_isTheSameChat_andAnotherConversationHasItsOwn() {
        // Given
        let sut = makeSUT()
        let conversation = Conversation(title: "First", modelId: "kagent:default/reviewer")

        // When
        let first = sut.chat(for: conversation, agent: Self.agents[0])
        let again = sut.chat(for: conversation, agent: Self.agents[0])

        // Then: leaving a chat and coming back finds the turn it left.
        XCTAssertTrue(first === again)

        // When: the same agent, in another conversation.
        let other = sut.chat(
            for: Conversation(title: "Second", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )

        // Then
        XCTAssertFalse(first === other)
        XCTAssertEqual(sut.openChats.count, 2)
    }

    func test_chat_otherAgentsInTheirOwnConversations_getTheirOwnChats() {
        // Given
        let sut = makeSUT()
        let conversation = Conversation(title: "First", modelId: "kagent:default/reviewer")

        // When
        let reviewer = sut.chat(for: conversation, agent: Self.agents[0])
        let support = sut.chat(
            for: Conversation(title: "Support", modelId: "kagent:team-support/support"), agent: Self.agents[1]
        )

        // Then
        XCTAssertFalse(reviewer === support)
        XCTAssertEqual(support.agent, Self.agents[1])
        XCTAssertEqual(sut.openChats.count, 2)
    }

    func test_chat_newConversation_passesNoSessionAndTheChatTakesTheConversationsID() {
        // Given
        let sut = makeSUT()
        let conversation = Conversation(title: "Fresh", modelId: "kagent:default/reviewer")

        // When
        let chat = sut.chat(for: conversation, agent: Self.agents[0])

        // Then: its first message creates the session, and its transcript is mirrored locally.
        XCTAssertNil(chat.session)
        XCTAssertEqual(chat.conversationID, conversation.id)
    }

    // MARK: - Tests - one chat per context

    func test_chat_twoConversationsOfOneContext_openTheSameChat() {
        // Given: the reconcile bound two conversations to one session, whose id is the context.
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), conversation: conversation)
        })
        let first = Conversation(title: "First", modelId: "kagent:default/reviewer")
        let second = Conversation(title: "Second", modelId: "kagent:default/reviewer")
        sut.boundSessionIDs[first.id] = Self.sessionID
        sut.boundSessionIDs[second.id] = Self.sessionID
        let opened = sut.chat(for: first, agent: Self.agents[0])

        // When: a second conversation bound to the same context opens.
        let reopened = sut.chat(for: second, agent: Self.agents[0])

        // Then: a context has one chat, so both conversations find the same one.
        XCTAssertTrue(opened === reopened)
    }

    func test_dropChatsForAgent_removesItsChatsAndClosesTheirStreams() async {
        // Given: two agents' chats open, one of them streaming.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(
                agent: agent, session: Self.session(agentID: agent.id), conversation: conversation,
                repository: chatRepository
            )
        })
        let reviewer = sut.chat(
            for: Conversation(title: "Reviewer", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        let support = sut.chat(
            for: Conversation(title: "Support", modelId: "kagent:team-support/support"), agent: Self.agents[1]
        )
        XCTAssertEqual(sut.openChats.count, 2)
        reviewer.send(.draftChanged("Hello"))
        reviewer.send(.sendTapped)
        await waitUntil { reviewer.streamingBlockID == "a" }

        // When: the agent is removed from the store.
        sut.dropChats(forAgent: Self.agents[0].id)

        // Then: its chat and its live state are gone, its stream closed without stopping the run,
        // and the other agent's chat stays.
        XCTAssertEqual(sut.openChats.count, 1)
        XCTAssertTrue(sut.openChats.contains { $0 === support })
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
        XCTAssertTrue(chatRepository.isClientStreamCancelled)
        XCTAssertEqual(chatRepository.recordedCancelledRuns, [])
    }

    // MARK: - Tests - session change

    func test_send_sessionChanged_dropsTheOpenChats_andForwardsSignedOutToEach() {
        // Given: each agent's chat is open in its own conversation, on the session it was given.
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), conversation: conversation)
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
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, conversation in
            Self.makeChat(
                agent: agent, session: Self.session(agentID: agent.id), conversation: conversation,
                repository: chatRepository
            )
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "a" }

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
        let repository = ScriptedKagentRepository()
        var builds = 0
        let sut = makeSUT(makeRepository: {
            builds += 1
            return repository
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
        let repository = ScriptedKagentRepository()
        var builds = 0
        let sut = makeSUT(makeRepository: {
            builds += 1
            return repository
        })
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // When
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // Then: the sessions are read again, from the repository built for this session.
        XCTAssertEqual(builds, 1)
        XCTAssertEqual(repository.recordedCalls.filter { $0 == "listSessions" }.count, 2)
    }

    func test_send_sessionChanged_newSession_reconcilesFromANewRepository() async {
        // Given: the sessions of the server that was signed in when the app came up.
        let previous = ScriptedKagentRepository()
        let current = ScriptedKagentRepository()
        var repositories: [any KagentRepository] = [previous, current]
        let sut = makeSUT(makeRepository: { repositories.removeFirst() })
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()

        // When: the user signed out and in again, possibly to another server.
        sut.send(.sessionChanged)
        await sut.settleHistoryReconciliation()

        // Then: the previous server is not asked again, and the new one is.
        XCTAssertEqual(previous.recordedCalls.filter { $0 == "listSessions" }.count, 1)
        XCTAssertEqual(current.recordedCalls.filter { $0 == "listSessions" }.count, 1)
        XCTAssertTrue(repositories.isEmpty)
    }

    // MARK: - Tests - scene events

    func test_send_sceneEvents_reachEveryOpenChat() {
        // Given
        let sut = makeSUT()
        let chats = Self.agents.map { agent in
            sut.chat(for: Conversation(title: "Chat", modelId: "kagent:\(agent.id)"), agent: agent)
        }

        // When
        sut.send(.sceneEnteredBackground)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [false, false])

        // When
        sut.send(.sceneBecameActive)

        // Then
        XCTAssertEqual(chats.map(\.isInForeground), [true, true])
    }

    // MARK: - Tests - activity

    func test_activity_anOpenChatStreamingThatSession_isWorkingWithItsTask() async {
        // Given: the server is asked nothing; the open chat is streaming a turn that named its task.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "a" }

        // Then: the turn's task is named by its id, so a stop can cancel it.
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: Self.sessionID),
            KagentActiveSession(sessionID: Self.sessionID, state: .working, taskIDs: ["task-1"])
        )
    }

    func test_activity_anOpenChatWaitingForAnAnswer_isInputRequired() async {
        // Given: the open chat is parked on a question.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(events: [.taskStarted(id: "task-1"), .questionAsked(KagentTurnFixtures.request)])
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Asking", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Ask me"))
        chat.send(.sendTapped)
        await waitUntil { chat.isWaitingForAnswer }

        // Then
        let shown = sut.activity(agentID: Self.agents[0].id, session: Self.sessionID)
        XCTAssertEqual(shown, KagentActiveSession(sessionID: Self.sessionID, state: .inputRequired))
        XCTAssertEqual(shown?.isRunning, false)
    }

    func test_activity_noOpenChatHoldsTheSession_isNil() {
        // Given: one agent's chat is open on its session.
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id))
        })
        _ = sut.chat(
            for: Conversation(title: "Reviewer", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        XCTAssertEqual(sut.openChats.count, 1)

        // When / Then: a session nobody opened, even for the agent whose chat is open.
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: "unopened-session"))

        // When / Then: the open session under another agent's id.
        XCTAssertNil(sut.activity(agentID: Self.agents[1].id, session: Self.sessionID))

        // When / Then: another agent, none of whose chats is open.
        XCTAssertNil(sut.activity(agentID: Self.agents[1].id, session: "unopened-session"))
    }

    func test_activity_anOpenChatHoldingAnotherSession_isNilForTheOneItDoesNotHold() {
        // Given: an agent with a chat open on one session, and not on another.
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(
                agent: agent, session: Self.session(id: "another-session", agentID: agent.id),
                repository: ScriptedKagentRepository()
            )
        })
        _ = sut.chat(
            for: Conversation(title: "Reviewer", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )

        // When / Then
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
    }

    func test_activity_anOpenChatThatIsIdle_isNil() {
        // Given: an open chat on its session, with nothing running or waiting.
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id))
        })
        let chat = sut.chat(
            for: Conversation(title: "Reviewer", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        XCTAssertEqual(chat.session?.id, Self.sessionID)
        XCTAssertFalse(chat.isTurnActive)

        // When / Then
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
    }

    func test_activity_afterSessionChanged_theDroppedChatsSessionIsNoLongerRunning() async {
        // Given: an open chat streaming a turn.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT(makeChat: { agent, _, _ in
            Self.makeChat(agent: agent, session: Self.session(agentID: agent.id), repository: chatRepository)
        })
        let chat = sut.chat(
            for: Conversation(title: "Drafting", modelId: "kagent:default/reviewer"), agent: Self.agents[0]
        )
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "a" }
        XCTAssertNotNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))

        // When
        sut.send(.sessionChanged)

        // Then
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
    }

    // MARK: - Private

    private static let agents = [
        KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    private static let sessionID = "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"

    private static func session(id: String = sessionID, agentID: String) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: agentID, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    private static func makeChat(
        agent: KagentAgentSummary,
        session: KagentSessionSummary? = nil,
        conversation: Conversation? = nil,
        repository: ScriptedKagentRepository = ScriptedKagentRepository()
    ) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, conversation: conversation, repository: repository,
            settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// The owner over doubles, so no test builds a client for a real server or touches the real
    /// conversation store.
    private func makeSUT(
        makeRepository: KagentOpenChatsViewModel.MakeRepository? = nil,
        makeChat: KagentOpenChatsViewModel.MakeChat? = nil,
        isSignedIn: Bool = true
    ) -> KagentOpenChatsViewModel {
        KagentOpenChatsViewModel(
            makeRepository: makeRepository ?? { ScriptedKagentRepository() },
            makeChat: makeChat ?? { agent, _, conversation in
                Self.makeChat(agent: agent, conversation: conversation)
            },
            isSignedIn: { isSignedIn },
            signInID: { nil },
            conversationRepository: MockConversationRepository(),
            connectivity: MockKagentConnectivityMonitor()
        )
    }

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
