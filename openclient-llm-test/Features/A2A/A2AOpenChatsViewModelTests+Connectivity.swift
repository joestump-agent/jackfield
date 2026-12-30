//
//  A2AOpenChatsViewModelTests+Connectivity.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How wake and network-path events reach the chats: the owner of the open chats listens to a
/// connectivity monitor behind a protocol, hands each event to every open chat whether on screen
/// or not, and each chat catches up the way it does on return from the background. The monitor's own coalescing
/// of rapid path changes is covered by `A2AConnectivityManagerTests`.
@MainActor
extension A2AOpenChatsViewModelTests {
    // MARK: - Tests

    func test_connectivityMonitor_eventsReachEveryOpenChat_onScreenOrNot() async {
        // Given: an owner holding two agents' chats, neither of them showing.
        let monitor = MockA2AConnectivityMonitor()
        let firstRepository = Self.streamingRepository()
        let secondRepository = Self.streamingRepository()
        let sut = A2AOpenChatsViewModel(
            makeRepositories: { [.scripted(ScriptedA2ARepository(), agentID: "kagent/coder")] },
            makeChat: { agent, _, conversation in
                Self.makeChat(
                    agent: agent, conversation: conversation,
                    repository: agent.id == Self.firstAgent.id ? firstRepository : secondRepository
                )
            },
            isSignedIn: { true },
            signInID: { nil },
            conversationRepository: MockConversationRepository(),
            connectivity: monitor
        )
        let firstChat = sut.chat(for: Self.conversation, agent: Self.firstAgent)
        let secondChat = sut.chat(for: Self.supportConversation, agent: Self.secondAgent)
        await streamsTurn(firstChat, through: firstRepository)
        await streamsTurn(secondChat, through: secondRepository)

        // When the Mac wakes, after a sleep the scene never reported.
        monitor.wake()

        // Then: both chats re-attached their running turns, and neither stopped a run.
        await waitUntil { firstRepository.recordedSubscribedTaskIDs == ["task-9"] }
        await waitUntil { secondRepository.recordedSubscribedTaskIDs == ["task-9"] }
        XCTAssertTrue(firstRepository.isClientStreamCancelled)
        XCTAssertTrue(secondRepository.isClientStreamCancelled)
        XCTAssertEqual(firstRepository.recordedCancelledRuns, [])
        XCTAssertEqual(secondRepository.recordedCancelledRuns, [])
    }

    func test_connectivityMonitor_networkChange_idleChatsRunTheActivityCheck() async {
        // Given: a chat whose transcript is loaded and whose turn is idle.
        let monitor = MockA2AConnectivityMonitor()
        let repository = ScriptedA2ARepository()
        repository.willLoad(
            transcript: [
                .message(id: "user-1", role: .user, text: "Hello"),
                .message(id: "a", role: .agent, text: "Answered")
            ],
            for: Self.session(for: Self.firstAgent.id).id,
            lastActivityAt: Self.loadedAt
        )
        repository.willFindActivity(nil)
        let sut = A2AOpenChatsViewModel(
            makeRepositories: { [.scripted(ScriptedA2ARepository(), agentID: "kagent/coder")] },
            makeChat: { agent, _, conversation in
                Self.makeChat(agent: agent, conversation: conversation, repository: repository)
            },
            isSignedIn: { true },
            signInID: { nil },
            conversationRepository: MockConversationRepository(),
            connectivity: monitor
        )
        let chat = sut.chat(for: Self.conversation, agent: Self.firstAgent)
        chat.send(.viewAppeared)
        await waitUntil { chat.transcript == .loaded }

        // When a satisfied path moves to other interfaces, which moves no scene.
        monitor.networkPathChanged()

        // Then: the one cheap ask, for what is newer than the last thing the chat saw.
        await waitUntil { repository.recordedActivityChecks == [Self.loadedAt] }
        await settle()
        XCTAssertEqual(repository.recordedCalls, ["listTasks", "latestTaskStatus"])
    }

    func test_connectivityMonitor_streamingTurn_reattachesTheRunStillGoing() async {
        // Given: a chat streaming a turn whose task the server named, with its reply arriving.
        let monitor = MockA2AConnectivityMonitor()
        let repository = ScriptedA2ARepository()
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial and the rest")],
            keepingStreamOpen: true
        )
        let sut = A2AOpenChatsViewModel(
            makeRepositories: { [.scripted(ScriptedA2ARepository(), agentID: "kagent/coder")] },
            makeChat: { agent, _, conversation in
                Self.makeChat(agent: agent, conversation: conversation, repository: repository)
            },
            isSignedIn: { true },
            signInID: { nil },
            conversationRepository: MockConversationRepository(),
            connectivity: monitor
        )
        let chat = sut.chat(for: Self.conversation, agent: Self.firstAgent)
        await streamsTurn(chat, through: repository)

        // When
        monitor.networkPathChanged()
        await waitUntil { chat.phase == .streaming && chat.blocks.map(\.text) == ["Hello", "Partial and the rest"] }

        // Then: the connection the chat kept is replaced without stopping the run, and the
        // snapshot rebuilds the reply rather than adding to it.
        XCTAssertTrue(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCancelledRuns, [])
        XCTAssertEqual(repository.recordedCalls, ["startTurn", "subscribeToTask"])
        XCTAssertEqual(chat.phase, .streaming)
    }

    func test_connectivityMonitor_whileTheSceneIsInBackground_chatsWaitForItsReturn() async {
        // Given: a chat streaming a turn, and the scene that has left the foreground.
        let monitor = MockA2AConnectivityMonitor()
        let repository = Self.streamingRepository()
        let sut = A2AOpenChatsViewModel(
            makeRepositories: { [.scripted(ScriptedA2ARepository(), agentID: "kagent/coder")] },
            makeChat: { agent, _, conversation in
                Self.makeChat(agent: agent, conversation: conversation, repository: repository)
            },
            isSignedIn: { true },
            signInID: { nil },
            conversationRepository: MockConversationRepository(),
            connectivity: monitor
        )
        let chat = sut.chat(for: Self.conversation, agent: Self.firstAgent)
        await streamsTurn(chat, through: repository)
        sut.send(.sceneEnteredBackground)

        // When
        monitor.wake()
        await settle()

        // Then: the backgrounded chat asks nothing; its scene's return runs the same catch-up.
        XCTAssertFalse(repository.isClientStreamCancelled)
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])

        // When the scene comes back.
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial and the rest")],
            keepingStreamOpen: true
        )
        sut.send(.sceneBecameActive)
        await waitUntil { repository.recordedSubscribedTaskIDs == ["task-9"] }
    }

    // MARK: - Private

    private static let firstAgent = A2AAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer")
    private static let secondAgent = A2AAgentSummary(
        id: "team-support/support", namespace: "team-support", name: "Support"
    )
    private static let loadedAt = Date(timeIntervalSince1970: 1_000)
    private static let conversation = Conversation(title: "Reviewer", modelId: "kagent:\(firstAgent.id)")
    private static let supportConversation = Conversation(title: "Support", modelId: "kagent:\(secondAgent.id)")

    private static func session(for agentID: String) -> A2AContextSummary {
        let id = agentID == firstAgent.id
            ? "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"
            : "8A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D"
        return A2AContextSummary(
            id: id, agentID: agentID, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )
    }

    /// A chat with a session, over doubles so no test builds a client for a real server.
    private static func makeChat(
        agent: A2AAgentSummary, conversation: Conversation, repository: ScriptedA2ARepository
    ) -> AgentChatSession {
        let engine = A2ATurnEngine(
            agent: agent, session: session(for: agent.id), conversation: conversation, a2aRepository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
        return AgentChatSession(
            ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
        )
    }

    /// A repository whose turn streams and names its task, with a subscription ready to attach
    /// to that task again.
    private static func streamingRepository() -> ScriptedA2ARepository {
        let repository = ScriptedA2ARepository()
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        repository.willSubscribe(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Partial")], keepingStreamOpen: true
        )
        return repository
    }

    /// Sends a message and waits until the chat is streaming the reply.
    private func streamsTurn(_ chat: AgentChatSession, through repository: ScriptedA2ARepository) async {
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID == "task-9/a" }
    }

    private func settle() async {
        for _ in 0..<400 {
            await Task.yield()
        }
    }

}
