//
//  A2ATurnEngineMirrorTests+RefusedSession.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The mirror of a chat the server refuses: a session it will not let the user read, and a turn
/// it ends by refusing the token.
@MainActor
final class A2ATurnEngineMirrorRefusedSessionTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var conversations: MockConversationRepository!
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: "refused-session", agentID: "kagent/coder", name: "Bound chat", state: .ready,
        updatedAt: nil, failureMessage: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        repository = nil
        conversations = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_recentsChat_whoseBoundSessionIsRefused_canSendIntoANewSession() async throws {
        // Given: a recents row bound to a session the server will not let this user read.
        var chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        chat.messages = [ChatMessage(role: .user, content: "Hi", timestamp: .now)]
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        // A context needs no lookup on the A2A path: the chat opens on it, and a transcript the
        // server refuses to let this user read leaves the stored copy and the composer usable.
        repository.willFailTranscript(with: .permissionDenied)
        let sut = makeRecentsChat(on: chat)
        sut.send(.draftChanged("Again"))

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.isResolvingBoundSession && sut.transcript != .loading }

        // Then: the gate is released, so a send starts a session under the conversation.
        XCTAssertFalse(sut.awaitsBoundSession)
        XCTAssertTrue(sut.canSend)
    }

    func test_turnEndedUnauthenticated_leavesTheStoredTranscriptAsItWas() async throws {
        // Given: a recents chat with a stored transcript, whose turn the server ends by refusing
        // the token.
        var chat = Conversation(title: "Bound chat", modelId: "kagent:kagent/coder")
        chat.messages = [
            ChatMessage(role: .user, content: "Stored question", timestamp: .now),
            ChatMessage(role: .assistant, content: "Stored answer", timestamp: .now)
        ]
        conversations.conversations = [chat]
        conversations.agentBindings = [
            ConversationAgentBinding(conversationId: chat.id, agentID: agent.id, sessionID: session.id)
        ]
        repository.willLoad(
            transcript: [
                .message(id: "m1", role: .user, text: "Stored question"),
                .message(id: "m2", role: .agent, text: "Stored answer")
            ],
            for: session.id
        )
        repository.willStream(events: [
            .taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par"), .failed(.authenticationRequired)
        ])
        let sut = makeRecentsChat(on: chat, session: session)
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded && sut.phase == .idle }

        // When
        sut.send(.draftChanged("More"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.blocks.count == 1 }
        await sut.mirrorTask?.value

        // Then: the transcript is dropped here, but the conversation keeps what it stored, with
        // the message the user sent and nothing in place of the reply.
        XCTAssertEqual(sut.blocks.count, 1)
        guard case .notice(.failure(_, let message)) = sut.blocks.first else {
            return XCTFail("The row left is the failure's notice")
        }
        XCTAssertEqual(message, AgentChatError.unauthenticated.localizedDescription)
        let stored = try XCTUnwrap(conversations.conversations.first(where: { $0.id == chat.id }))
        XCTAssertEqual(stored.messages.map(\.content), ["Stored question", "Stored answer", "More"])
        XCTAssertFalse(conversations.savedConversations.contains { $0.messages.isEmpty })
    }

    // MARK: - Helpers

    /// A chat the Chats history opened: the row's conversation, and no session until its binding
    /// says one.
    private func makeRecentsChat(
        on conversation: Conversation,
        session: A2AContextSummary? = nil
    ) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, conversation: conversation, a2aRepository: repository,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: conversations, isSignedIn: { true }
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
