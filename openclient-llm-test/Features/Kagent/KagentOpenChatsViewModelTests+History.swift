//
//  KagentOpenChatsViewModelTests+History.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The reconciliation of the server's sessions into local conversations and bindings, and the one
/// chat a session has however its conversations are opened. What a reconcile does to the device
/// is scoped to the sign-in the device is under, and is never recorded under another one.
@MainActor
extension KagentOpenChatsViewModelTests {
    // MARK: - Tests - reconciliation

    func test_reconcile_givesEveryServerSessionAConversationAndBinding_underTheSignIn() async throws {
        // Given
        let fixture = HistoryFixture()
        fixture.repository.willList(
            sessions: [fixture.makeSession("s1", "First"), fixture.makeSession("s2", "Second")]
        )
        let sut = try fixture.makeSUT()

        // When
        await fixture.reconcile(sut)

        // Then
        let titles = Set(fixture.conversations.conversations.map(\.title))
        XCTAssertEqual(titles, ["First", "Second"])
        let agentModelID = "kagent:\(fixture.agent.id)"
        XCTAssertTrue(fixture.conversations.conversations.allSatisfy { $0.modelId == agentModelID })
        let sessions = Set(fixture.conversations.agentBindings.compactMap(\.sessionID))
        XCTAssertEqual(sessions, ["s1", "s2"])
        let conversations = fixture.conversations
        XCTAssertEqual(
            Set(conversations.agentBindings.map(\.conversationId)),
            Set(conversations.conversations.map(\.id))
        )
        let agentID = fixture.agent.id
        let signIn = fixture.signIn
        XCTAssertTrue(fixture.conversations.agentBindings.allSatisfy { $0.agentID == agentID && $0.signInID == signIn })
        XCTAssertEqual(
            sut.boundSessionIDs.count, 2,
            "What a conversation's chat is found through is what the passes left"
        )
    }

    func test_reconcile_leavesTheChatsOfAnotherSignInAlone() async throws {
        // Given: two chats the server's list does not hold, one bound under another sign-in and one
        // written before any sign-in was recorded.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [])
        let other = Conversation(title: "Other account", modelId: "kagent:kagent/coder")
        let unrecorded = Conversation(title: "No sign-in yet", modelId: "kagent:kagent/coder")
        fixture.conversations.conversations = [other, unrecorded]
        fixture.conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: other.id, agentID: fixture.agent.id, sessionID: "s-other",
                signInID: "https://other|user-2"
            ),
            ConversationAgentBinding(
                conversationId: unrecorded.id, agentID: fixture.agent.id, sessionID: "s-unrecorded"
            )
        ]
        let sut = try fixture.makeSUT()

        // When
        await fixture.reconcile(sut)

        // Then: another account or server does not read as a deletion.
        XCTAssertEqual(fixture.conversations.deletedIds, [])
        XCTAssertEqual(Set(fixture.conversations.conversations.map(\.id)), [other.id, unrecorded.id])
    }

    func test_reconcile_recordsTheSignInOnABindingWrittenWithoutOne() async throws {
        // Given: a chat the device wrote itself, before a reconcile had seen its session.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [fixture.makeSession("s1", "First")])
        let chat = Conversation(title: "First", modelId: "kagent:kagent/coder")
        fixture.conversations.conversations = [chat]
        fixture.conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: fixture.agent.id, sessionID: "s1")
        ]
        let sut = try fixture.makeSUT()

        // When
        await fixture.reconcile(sut)

        // Then
        let binding = try XCTUnwrap(fixture.conversations.agentBindings.first)
        XCTAssertEqual(binding.signInID, fixture.signIn)
        XCTAssertEqual(binding.sessionID, "s1")
        XCTAssertEqual(fixture.conversations.deletedIds, [])
    }

    func test_reconcile_renamedAgent_movesTheConversationAndTheBinding() async throws {
        // Given: a binding that predates the server naming the session's agent.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [fixture.makeSession("s1", "First")])
        let chat = Conversation(title: "First", modelId: "kagent:old/agent")
        fixture.conversations.conversations = [chat]
        fixture.conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: chat.id, agentID: "old/agent", sessionID: "s1", signInID: fixture.signIn
            )
        ]
        let sut = try fixture.makeSUT()

        // When
        await fixture.reconcile(sut)

        // Then: the binding and the conversation both name the server's agent, and no second
        // conversation is made.
        XCTAssertEqual(fixture.conversations.agentBindings.first?.agentID, fixture.agent.id)
        XCTAssertEqual(fixture.conversations.conversations.map(\.modelId), ["kagent:\(fixture.agent.id)"])
        XCTAssertEqual(fixture.conversations.conversations.map(\.id), [chat.id])
    }

    func test_reconcile_signInChangesWhileTheServerIsAsked_recordsNothingUnderTheNewSignIn() async throws {
        // Given: the server's list is held while the sign-in changes, and a chat of the previous
        // sign-in waits to have its binding stamped.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [fixture.makeSession("s1", "First")])
        let chat = Conversation(title: "First", modelId: "kagent:kagent/coder")
        fixture.conversations.conversations = [chat]
        fixture.conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: fixture.agent.id, sessionID: "s1")
        ]
        let currentSignInID = SignInBox(fixture.signIn)
        let sut = try fixture.makeSUT(signInID: currentSignInID)
        fixture.repository.willHoldListSessions()

        // When
        sut.send(.viewAppeared)
        await waitUntil { fixture.repository.recordedCalls.contains("listSessions") }
        currentSignInID.value = "https://kagent.example|user-2"
        fixture.repository.releaseListSessions()
        await sut.settleHistoryReconciliation()

        // Then: the previous sign-in's binding is left as it was, under neither sign-in.
        XCTAssertEqual(fixture.conversations.agentBindings.first?.signInID, nil)
        XCTAssertEqual(fixture.conversations.conversations.map(\.id), [chat.id])
        XCTAssertEqual(fixture.conversations.deletedIds, [])
    }

    func test_send_sessionChanged_cancelsAReconcileStillInFlight() async throws {
        // Given: a reconcile held on the server's answer.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [fixture.makeSession("s1", "First")])
        let sut = try fixture.makeSUT()
        fixture.repository.willHoldListSessions()
        sut.send(.viewAppeared)
        await waitUntil { fixture.repository.recordedCalls.contains("listSessions") }
        let inFlight = try XCTUnwrap(sut.historyReconcileTask)

        // When
        sut.send(.sessionChanged)

        // Then: it is cancelled at once, before the new session's own load could replace it.
        XCTAssertTrue(inFlight.isCancelled)
        XCTAssertFalse(try XCTUnwrap(sut.historyReconcileTask).isCancelled, "The new session's reconcile is its own")

        // When: the server's answer arrives all the same.
        fixture.repository.releaseListSessions()
        await sut.settleHistoryReconciliation()
        // The cancelled reconcile unwinds on its own task, which settling the current one does
        // not wait for; its cancellation count is only final once that task has ended too.
        await inFlight.value

        // Then: it wrote nothing; the second reconcile, of the new session, is the only one that
        // made the session's conversation.
        XCTAssertEqual(fixture.repository.recordedCancelledListSessions, 1)
        XCTAssertEqual(fixture.conversations.conversations.count, 1)
        XCTAssertEqual(fixture.conversations.agentBindings.first?.signInID, fixture.signIn)
    }

    func test_reconcile_keepsOneConversationPerSession_andMovesTheOpenChat() async throws {
        // Given: two conversations bound to one session, as two devices or a first turn and a
        // reconcile can each make, and a chat open on the one with nothing in it.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [fixture.makeSession("s1", "First")])
        var withText = Conversation(title: "With text", modelId: "kagent:kagent/coder")
        withText.messages = [ChatMessage(role: .user, content: "Hello", timestamp: .now)]
        let empty = Conversation(title: "Empty", modelId: "kagent:kagent/coder")
        fixture.conversations.conversations = [withText, empty]
        fixture.conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: empty.id, agentID: fixture.agent.id, sessionID: "s1", signInID: fixture.signIn
            ),
            ConversationAgentBinding(
                conversationId: withText.id, agentID: fixture.agent.id, sessionID: "s1", signInID: fixture.signIn
            )
        ]
        let sut = try fixture.makeSUT()
        let chat = sut.chat(for: empty, agent: fixture.agent)
        XCTAssertEqual(chat.conversationID, empty.id)

        // When
        await fixture.reconcile(sut)

        // Then: the conversation with the transcript stays, the other goes, and the chat that was
        // open on it is now the one that stays.
        XCTAssertEqual(fixture.conversations.deletedIds, [empty.id])
        XCTAssertEqual(fixture.conversations.conversations.map(\.id), [withText.id])
        XCTAssertEqual(fixture.conversations.agentBindings.map(\.conversationId), [withText.id])
        XCTAssertEqual(chat.conversationID, withText.id)
        XCTAssertTrue(sut.chat(for: withText, agent: fixture.agent) === chat)
        XCTAssertEqual(sut.openChats.count, 1)
        XCTAssertEqual(sut.boundSessionIDs, [withText.id: "s1"])
    }

    func test_reconcile_aBindingWhoseConversationIsNotHeld_makesNoSecondConversation() async throws {
        // Given: a binding whose conversation has not reached this device, as one still on its way
        // from iCloud.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [fixture.makeSession("s1", "First")])
        fixture.conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: UUID(), agentID: fixture.agent.id, sessionID: "s1", signInID: fixture.signIn
            )
        ]
        let binding = try XCTUnwrap(fixture.conversations.agentBindings.first)
        let sut = try fixture.makeSUT()

        // When
        await fixture.reconcile(sut)

        // Then: the session is left for the conversation that is coming, not given another.
        XCTAssertTrue(fixture.conversations.conversations.isEmpty)
        XCTAssertEqual(fixture.conversations.agentBindings, [binding])
    }

    func test_reconcile_thatBindsManySessions_tellsTheHistoryOnce() async throws {
        // Given
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: (1...3).map { fixture.makeSession("s\($0)", "Chat \($0)") })
        let posts = Counter()
        let token = NotificationCenter.default.addObserver(
            forName: .conversationDidUpdate, object: nil, queue: nil
        ) { _ in posts.value += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        let sut = try fixture.makeSUT()

        // When
        await fixture.reconcile(sut)

        // Then: one reload for the history, not one per binding.
        XCTAssertEqual(fixture.conversations.conversations.count, 3)
        XCTAssertEqual(posts.value, 1)
    }

    // MARK: - Tests - one chat per session

    func test_chat_forAConversationBoundToAnOpenSession_isThatSessionsChat() async throws {
        // Given: a chat open on a session, and a conversation the reconcile finds bound to it.
        let fixture = HistoryFixture()
        let open = fixture.makeSession("s1", "Row")
        let row = Conversation(title: "Row", modelId: "kagent:kagent/coder")
        fixture.repository.willList(sessions: [open])
        fixture.conversations.conversations = [row]
        fixture.conversations.agentBindings = [
            ConversationAgentBinding(
                conversationId: row.id, agentID: fixture.agent.id, sessionID: "s1", signInID: fixture.signIn
            )
        ]
        let sut = try fixture.makeSUT(makeChat: { agent, _, conversation in
            fixture.makeChat(agent: agent, session: open, conversation: conversation)
        })
        let openChat = sut.chat(
            for: Conversation(title: "Opened first", modelId: "kagent:\(fixture.agent.id)"), agent: fixture.agent
        )
        await fixture.reconcile(sut)

        // When: the row is opened.
        let rowChat = sut.chat(for: row, agent: fixture.agent)

        // Then: it is the chat that is already open, not a second one.
        XCTAssertTrue(rowChat === openChat)
        XCTAssertEqual(sut.openChats.count, 1)
    }

    func test_chat_whoseConversationChanges_isKeptUnderTheNewOne_alone() throws {
        // Given: a chat open on a conversation.
        let fixture = HistoryFixture()
        let first = Conversation(title: "First", modelId: "kagent:kagent/coder")
        let second = Conversation(title: "Second", modelId: "kagent:kagent/coder")
        let sut = try fixture.makeSUT()
        let chat = sut.chat(for: first, agent: fixture.agent)

        // When: it takes over another conversation of its session, as a chat started new does.
        chat.adoptMirroredConversation(second)

        // Then: it is found under the new one and no longer under the old, and is held once.
        XCTAssertTrue(sut.chat(for: second, agent: fixture.agent) === chat)
        XCTAssertEqual(sut.openChats.count, 1)
        XCTAssertFalse(sut.chat(for: first, agent: fixture.agent) === chat)
        XCTAssertEqual(sut.openChats.count, 2)
    }

    func test_send_sessionChanged_forgetsTheSessionsTheBindingsNamed() async throws {
        // Given: a reconcile that read which session each conversation is bound to.
        let fixture = HistoryFixture()
        fixture.repository.willList(sessions: [fixture.makeSession("s1", "First")])
        let sut = try fixture.makeSUT()
        await fixture.reconcile(sut)
        XCTAssertEqual(sut.boundSessionIDs.count, 1)

        // When
        sut.send(.sessionChanged)

        // Then: nothing of the previous session's bindings stays to find a chat through, until
        // the new session's own reconcile reads them again.
        XCTAssertTrue(sut.boundSessionIDs.isEmpty)
        await sut.settleHistoryReconciliation()
        XCTAssertEqual(sut.boundSessionIDs.count, 1)
    }

    // MARK: - Private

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

/// One test's server and local store, so no test depends on another's.
@MainActor
private final class HistoryFixture {
    let repository = ScriptedA2ARepository()
    let conversations = MockConversationRepository()
    let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    let signIn = "https://kagent.example|user-1"

    func makeSession(_ id: String, _ name: String) -> KagentSessionSummary {
        KagentSessionSummary(id: id, agentID: agent.id, name: name, state: .ready, updatedAt: nil, failureMessage: nil)
    }

    /// Brings the root up as its view does, and waits until its reconcile of the server's sessions
    /// has settled.
    func reconcile(_ sut: KagentOpenChatsViewModel) async {
        sut.send(.viewAppeared)
        await sut.settleHistoryReconciliation()
    }

    func makeChat(
        agent: KagentAgentSummary, session: KagentSessionSummary?, conversation: Conversation
    ) -> KagentChatSession {
        let engine = A2ATurnEngine(
            agentID: agent.id, session: session, conversation: conversation, repository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: conversations, isSignedIn: { true }
        )
        return KagentChatSession(
            ChatViewModel(conversation: conversation, turnEngine: engine), engine: engine, agent: agent
        )
    }

    func makeSUT(
        signInID: SignInBox? = nil,
        makeChat: KagentOpenChatsViewModel.MakeChat? = nil
    ) throws -> KagentOpenChatsViewModel {
        let box = signInID ?? SignInBox(signIn)
        return KagentOpenChatsViewModel(
            makeRepository: { self.repository },
            makeChat: makeChat ?? { agent, session, conversation in
                self.makeChat(agent: agent, session: session, conversation: conversation)
            },
            isSignedIn: { true },
            signInID: { box.value },
            conversationRepository: conversations,
            connectivity: MockKagentConnectivityMonitor()
        )
    }
}

/// The sign-in the owner of the open agent chats reads, which a test changes while a call is in
/// flight.
@MainActor
private final class SignInBox {
    var value: String?

    init(_ value: String?) {
        self.value = value
    }
}

/// A count a notification observer changes. Safety: the reconcile posts on the main actor and the
/// observer is given no queue, so its increment runs on the main thread, and the test reads the
/// count on the main actor after the reconcile has settled.
private final class Counter: @unchecked Sendable {
    var value = 0
}
