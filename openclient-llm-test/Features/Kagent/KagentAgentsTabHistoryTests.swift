//
//  KagentAgentsTabHistoryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

@MainActor
final class KagentAgentsTabHistoryTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private var conversations: MockConversationRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let signIn = "https://kagent.example|user-1"

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
        repository.willList(agents: [agent])
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        conversations = nil
        try await super.tearDown()
    }

    // MARK: - Reconciliation

    func test_load_givesEveryServerSessionAConversationAndBinding() async throws {
        // Given
        repository.willList(sessions: [makeSession("s1", "First"), makeSession("s2", "Second")])
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then
        XCTAssertEqual(Set(conversations.conversations.map(\.title)), ["First", "Second"])
        XCTAssertTrue(conversations.conversations.allSatisfy { $0.modelId == "kagent:kagent/coder" })
        XCTAssertEqual(Set(conversations.agentBindings.compactMap(\.sessionID)), ["s1", "s2"])
        XCTAssertEqual(
            Set(conversations.agentBindings.map(\.conversationId)),
            Set(conversations.conversations.map(\.id))
        )
        XCTAssertTrue(conversations.agentBindings.allSatisfy { $0.agentID == agent.id && $0.signInID == signIn })
    }

    func test_reconcile_dropsTheConversationOfASessionTheServerNoLongerHolds() async throws {
        // Given: a conversation bound, under this sign-in, to a session that is gone from the server.
        repository.willList(sessions: [])
        let chat = Conversation(title: "Gone", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: chat.id, agentID: agent.id, sessionID: "gone-session", signInID: signIn
            )
        ]
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then
        XCTAssertEqual(conversations.deletedIds, [chat.id])
    }

    func test_reconcile_leavesTheChatsOfAnotherSignInAlone() async throws {
        // Given: two chats the server's list does not hold, one bound under another sign-in and one
        // written before any sign-in was recorded.
        repository.willList(sessions: [])
        let other = Conversation(title: "Other account", modelId: "kagent:kagent/coder")
        let unrecorded = Conversation(title: "No sign-in yet", modelId: "kagent:kagent/coder")
        conversations.conversations = [other, unrecorded]
        conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: other.id, agentID: agent.id, sessionID: "s-other", signInID: "https://other|user-2"
            ),
            ConversationAgentBinding(conversationId: unrecorded.id, agentID: agent.id, sessionID: "s-unrecorded")
        ]
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then: another account or server does not read as a deletion.
        XCTAssertEqual(conversations.deletedIds, [])
        XCTAssertEqual(Set(conversations.conversations.map(\.id)), [other.id, unrecorded.id])
    }

    func test_reconcile_recordsTheSignInOnABindingWrittenWithoutOne() async throws {
        // Given: a chat the device wrote itself, before a reconcile had seen its session.
        repository.willList(sessions: [makeSession("s1", "First")])
        let chat = Conversation(title: "First", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: "s1")
        ]
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then
        let binding = try XCTUnwrap(conversations.agentBindings.first)
        XCTAssertEqual(binding.signInID, signIn)
        XCTAssertEqual(binding.sessionID, "s1")
        XCTAssertEqual(conversations.deletedIds, [])
    }

    func test_reconcile_updatesTheBindingWhenTheServerNamesTheAgentsAgent() async throws {
        // Given: a binding that predates the server naming the session's agent.
        repository.willList(sessions: [makeSession("s1", "First")])
        let chat = Conversation(title: "First", modelId: "kagent:old/agent")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: "old/agent", sessionID: "s1", signInID: signIn)
        ]
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then: the binding and the conversation both name the server's agent, and no second
        // conversation is made.
        XCTAssertEqual(conversations.agentBindings.first?.agentID, agent.id)
        XCTAssertEqual(conversations.conversations.map(\.modelId), ["kagent:kagent/coder"])
        XCTAssertEqual(conversations.conversations.map(\.id), [chat.id])
    }

    func test_reconcile_signInChangesWhileTheServerIsAsked_recordsNothingUnderTheNewSignIn() async throws {
        // Given: the server's list is held while the sign-in changes, and a chat of the previous
        // sign-in waits to have its binding stamped.
        repository.willList(sessions: [makeSession("s1", "First")])
        let chat = Conversation(title: "First", modelId: "kagent:kagent/coder")
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: "s1")
        ]
        let currentSignInID = SignInBox(signIn)
        let sut = try makeSUT(signInID: currentSignInID)
        repository.willHoldListSessions()

        // When
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedCalls.contains("listSessions") }
        currentSignInID.value = "https://kagent.example|user-2"
        repository.releaseListSessions()
        await sut.settleHistoryReconciliation()

        // Then: the previous sign-in's binding is left as it was, under neither sign-in.
        XCTAssertEqual(conversations.agentBindings.first?.signInID, nil)
        XCTAssertEqual(conversations.conversations.map(\.id), [chat.id])
        XCTAssertEqual(conversations.deletedIds, [])
    }

    func test_sessionChanged_cancelsAReconcileStillInFlight() async throws {
        // Given: a reconcile held on the server's answer.
        repository.willList(sessions: [makeSession("s1", "First")])
        let sut = try makeSUT()
        repository.willHoldListSessions()
        sut.send(.viewAppeared)
        await waitUntil { repository.recordedCalls.contains("listSessions") }

        // When
        sut.send(.sessionChanged)

        // Then: it is cancelled at once, before the new session's own load could replace it.
        XCTAssertTrue(try XCTUnwrap(sut.historyReconcileTask).isCancelled)

        // When: the server's answer arrives all the same.
        repository.releaseListSessions()
        await sut.settleHistoryReconciliation()

        // Then: it wrote nothing; the second reconcile, of the new session, is the only one that
        // made the session's conversation.
        XCTAssertEqual(repository.recordedCancelledListSessions, 1)
        XCTAssertEqual(conversations.conversations.count, 1)
    }

    func test_reconcile_keepsOneConversationPerSession() async throws {
        // Given: two conversations bound to one session, as two devices or a first turn and a
        // reconcile can each make.
        repository.willList(sessions: [makeSession("s1", "First")])
        var withText = Conversation(title: "With text", modelId: "kagent:kagent/coder")
        withText.messages = [ChatMessage(role: .user, content: "Hello", timestamp: .now)]
        let empty = Conversation(title: "Empty", modelId: "kagent:kagent/coder")
        conversations.conversations = [withText, empty]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: empty.id, agentID: agent.id, sessionID: "s1", signInID: signIn),
            ConversationAgentBinding(
                conversationId: withText.id, agentID: agent.id, sessionID: "s1", signInID: signIn
            )
        ]
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then: the conversation with the transcript stays, and the other goes.
        XCTAssertEqual(conversations.deletedIds, [empty.id])
        XCTAssertEqual(conversations.conversations.map(\.id), [withText.id])
        XCTAssertEqual(conversations.agentBindings.map(\.conversationId), [withText.id])
    }

    func test_reconcile_aBindingWhoseConversationIsNotHeld_makesNoSecondConversation() async throws {
        // Given: a binding whose conversation has not reached this device, as one still on its way
        // from iCloud.
        repository.willList(sessions: [makeSession("s1", "First")])
        conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: UUID(), agentID: agent.id, sessionID: "s1", signInID: signIn
            )
        ]
        let binding = try XCTUnwrap(conversations.agentBindings.first)
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then: the session is left for the conversation that is coming, not given another.
        XCTAssertTrue(conversations.conversations.isEmpty)
        XCTAssertEqual(conversations.agentBindings, [binding])
    }

    func test_reconcile_thatBindsManySessions_tellsTheHistoryOnce() async throws {
        // Given
        repository.willList(sessions: (1...3).map { makeSession("s\($0)", "Chat \($0)") })
        let posts = Counter()
        let token = NotificationCenter.default.addObserver(
            forName: .conversationDidUpdate, object: nil, queue: nil
        ) { _ in posts.value += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        let sut = try makeSUT()

        // When
        await reconcile(sut)

        // Then: one reload for the history, not one per binding.
        XCTAssertEqual(conversations.conversations.count, 3)
        XCTAssertEqual(posts.value, 1)
    }

    // MARK: - Chats per session

    func test_chat_keepsOneChatPerSessionAndOneUnsavedNewChatPerAgent() throws {
        // Given
        let sut = try makeSUT()
        let firstSession = makeSession("s1", "First")
        let secondSession = makeSession("s2", "Second")

        // When
        let first = sut.chat(for: agent, session: firstSession)
        let firstAgain = sut.chat(for: agent, session: firstSession)
        let second = sut.chat(for: agent, session: secondSession)
        let fresh = sut.chat(for: agent)

        // Then
        XCTAssertTrue(first === firstAgain)
        XCTAssertFalse(first === second)
        XCTAssertFalse(fresh === first)
        XCTAssertNil(fresh.session)
    }

    func test_newChat_thatGotItsSession_becomesTheSessionsChat_andNewChatIsBlankAgain() async throws {
        // Given
        let created = makeSession("s9", "Drafting")
        repository.willCreate(session: created)
        repository.willStream(events: [.textAppended(id: "a", text: "One"), .finished(.completed)])
        let sut = try makeSUT()
        let first = sut.chat(for: agent)

        // When: its first message gives it a session.
        first.send(.draftChanged("Hi"))
        first.send(.sendTapped)
        await waitUntil { first.session?.id == "s9" }

        // Then: it is the chat of that session, and the agent's New Chat opens a blank one.
        XCTAssertTrue(sut.chat(for: agent, session: created) === first)
        XCTAssertTrue(sut.chats["s9"] === first)
        XCTAssertEqual(sut.newChats.count, 0)
        let fresh = sut.chat(for: agent)
        XCTAssertFalse(fresh === first)
        XCTAssertNil(fresh.session)
    }

    func test_chat_forAHistoryConversation_isKeptAndCountedByTheStreamCap() async throws {
        // Given: a row of the Chats history, with no session yet.
        let row = Conversation(title: "Row", modelId: "kagent:kagent/coder")
        repository.willCreate(session: makeSession("s1", "Row"))
        repository.willStream(
            events: [.textAppended(id: "a", text: "One"), .finished(.completed)], keepingStreamOpen: true
        )
        let sut = try makeSUT()
        let chat = sut.chat(for: agent, conversation: row)

        // When
        XCTAssertTrue(sut.chat(for: agent, conversation: row) === chat)
        XCTAssertEqual(chat.conversationID, row.id)
        chat.send(.viewAppeared)
        await waitUntil { !chat.isResolvingBoundSession }
        chat.send(.draftChanged("Hi"))
        chat.send(.sendTapped)
        await waitUntil { sut.streamingChats.count == 1 }

        // Then: the tab holds it, as it holds the chats it opens itself.
        XCTAssertTrue(sut.openChats.contains { $0 === chat })
        XCTAssertEqual(chat.conversationID, row.id)
    }

    func test_chat_forAHistoryConversation_whoseSessionIsOpen_isThatSessionsChat() async throws {
        // Given: the session's chat is open, and the reconcile has read the row's binding.
        let open = makeSession("s1", "Row")
        let row = Conversation(title: "Row", modelId: "kagent:kagent/coder")
        repository.willList(sessions: [open])
        conversations.conversations = [row]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: row.id, agentID: agent.id, sessionID: "s1", signInID: signIn)
        ]
        let sut = try makeSUT()
        let sessionChat = sut.chat(for: agent, session: open)
        await reconcile(sut)

        // When / Then: the row opens the chat that is already open, not a second one.
        XCTAssertTrue(sut.chat(for: agent, conversation: row) === sessionChat)
        XCTAssertEqual(sut.openChats.count, 1)
    }

    func test_sessionChanged_dropsEveryChatTheTabKeeps() async throws {
        // Given: a session's chat, a history row's chat, and an unsaved new chat.
        let live = makeSession("s1", "Row")
        let row = Conversation(title: "Row", modelId: "kagent:kagent/coder")
        let sut = try makeSUT()
        let bySession = sut.chat(for: agent, session: live)
        let byRow = sut.chat(for: agent, conversation: row)
        let fresh = sut.chat(for: agent)
        XCTAssertEqual(sut.openChats.count, 3)

        // When
        sut.send(.sessionChanged)

        // Then: nothing of the previous session stays.
        XCTAssertTrue(sut.openChats.isEmpty)
        XCTAssertTrue(sut.chats.isEmpty)
        XCTAssertTrue(sut.newChats.isEmpty)
        XCTAssertTrue(sut.chatsByConversation.isEmpty)
        XCTAssertTrue(sut.streamingChats.isEmpty)
        XCTAssertFalse(sut.chat(for: agent, session: live) === bySession)
        XCTAssertFalse(sut.chat(for: agent, conversation: row) === byRow)
        XCTAssertFalse(sut.chat(for: agent) === fresh)
    }

    // MARK: - Stream cap

    func test_streamCap_fourChatsStream_closesTheOldestWithoutStoppingItsRun() async throws {
        // Given: four sessions of one agent, each chat streaming over a held-open stream.
        let repositories = (0..<4).map { _ in ScriptedKagentRepository() }
        let store = try XCTUnwrap(conversations)
        let signInID = signIn
        let sut = KagentAgentsTabViewModel(
            makeRepository: { repositories[0] },
            makeChat: { agent, session in
                let index = (Int(session?.id ?? "") ?? 1) - 1
                let chatRepository = repositories[index]
                chatRepository.willCreate(session: session)
                chatRepository.willStream(
                    events: [.textAppended(id: "a", text: "streaming"), .finished(.completed)],
                    keepingStreamOpen: true
                )
                return KagentChatViewModel(
                    agent: agent, session: session, repository: chatRepository,
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: store, isSignedIn: { true }
                )
            },
            isSignedIn: { true },
            signInID: { signInID },
            conversationRepository: store,
            connectivity: MockKagentConnectivityMonitor()
        )
        let sessions = (1...4).map { number in
            KagentSessionSummary(
                id: "\(number)", agentID: agent.id, name: "Chat \(number)", state: .ready, updatedAt: nil,
                failureMessage: nil
            )
        }
        let chats = sessions.map { session in
            let chat = sut.chat(for: agent, session: session)
            chat.send(.draftChanged("go"))
            chat.send(.sendTapped)
            return chat
        }

        // When: all four begin streaming, over the cap of three.
        await waitUntil { chats.filter({ $0.isTurnActive }).count == 3 }

        // Then: exactly one chat had its stream closed, and its run was not stopped.
        let closed = chats.filter { !$0.isTurnActive }
        XCTAssertEqual(closed.count, 1)
        let closedChat = try XCTUnwrap(closed.first)
        XCTAssertTrue(closedChat.needsResume)
        let closedRepository = repositories[(Int(closedChat.session?.id ?? "") ?? 1) - 1]
        XCTAssertTrue(closedRepository.recordedCancelledRuns.isEmpty)
        XCTAssertTrue(closedRepository.isClientStreamCancelled)
    }

    func test_streamCap_theClosedChat_catchesUpWhenItIsInFrontAgain() async throws {
        // Given: a chat streaming over a held-open stream.
        let streamed = makeSession("s1", "Drafting")
        repository.willStream(
            events: [.taskStarted(id: "task-9"), .textAppended(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = try makeSUT()
        let chat = sut.chat(for: agent, session: streamed)
        chat.send(.viewAppeared)
        await waitUntil { chat.transcript == .loaded }
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        // The turn is active as soon as it is sent, before its stream is open: what the cap closes
        // is a stream that has delivered its frames.
        await waitUntil { chat.isTurnActive && chat.blocks.count == 2 }

        // When: the cap closes its stream, and the chat is in front again while the run goes on.
        chat.yieldTurnStream()
        XCTAssertFalse(chat.isTurnActive)
        XCTAssertTrue(chat.needsResume)
        await waitUntil { conversations.conversations.first?.messages.count == 2 }
        repository.willLoad(
            transcript: [
                .message(id: "user-1", role: .user, text: "Hello"),
                .message(id: "a", role: .agent, text: "Par"),
                .turnRunning(taskID: "task-9")
            ],
            for: streamed.id
        )
        repository.willSubscribe(events: [
            .taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Partial and the rest"), .finished(.completed)
        ])
        chat.send(.viewAppeared)

        // Then: what the stream delivered is in the history, and the chat attaches to the run again.
        XCTAssertEqual(conversations.conversations.first?.messages.map(\.content), ["Hello", "Par"])
        await waitUntil { repository.recordedSubscribedTaskIDs == ["task-9"] && chat.phase == .idle }
        XCTAssertEqual(chat.blocks.map(\.text), ["Hello", "Partial and the rest"])
        XCTAssertEqual(repository.recordedCancelledRuns, [])
    }

    // MARK: - Helpers

    private func makeSession(_ id: String, _ name: String) -> KagentSessionSummary {
        KagentSessionSummary(id: id, agentID: agent.id, name: name, state: .ready, updatedAt: nil, failureMessage: nil)
    }

    /// Brings the tab up as its view does, and waits until its reconcile of the server's sessions
    /// has settled.
    private func reconcile(_ sut: KagentAgentsTabViewModel) async {
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded([agent]) }
        await sut.settleHistoryReconciliation()
    }

    private func makeSUT(signInID: SignInBox = SignInBox(nil)) throws -> KagentAgentsTabViewModel {
        let server = try XCTUnwrap(repository)
        let store = try XCTUnwrap(conversations)
        if signInID.value == nil { signInID.value = signIn }
        let box = signInID
        return KagentAgentsTabViewModel(
            makeRepository: { server },
            makeChat: { agent, session in
                KagentChatViewModel(
                    agent: agent, session: session, repository: server,
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: store, isSignedIn: { true }
                )
            },
            makeConversationChat: { agent, conversation in
                KagentChatViewModel(
                    agent: agent, conversation: conversation, repository: server,
                    settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
                    conversationRepository: store, isSignedIn: { true }
                )
            },
            isSignedIn: { true },
            signInID: { box.value },
            conversationRepository: store,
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

/// The sign-in a tab view model reads, which a test changes while a call is in flight.
@MainActor
private final class SignInBox {
    var value: String?

    init(_ value: String?) {
        self.value = value
    }
}

/// A count a notification observer changes from the main queue.
private final class Counter: @unchecked Sendable {
    var value = 0
}
