//
//  KagentOpenChatsViewModelTests+StreamCap.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The bound on how many agent chats stream at once: the oldest stream is closed without
/// stopping its run, a chat whose turn already ended is not counted, and the chat closed catches
/// up when it is in front again. The cap closing the oldest of four is covered by
/// `KagentOpenChatsHistoryTests`.
@MainActor
extension KagentOpenChatsViewModelTests {
    // MARK: - Tests

    func test_streamCap_aChatWhoseTurnEnded_leavesTheList_andNoLiveStreamIsClosedForIt() async throws {
        // Given: four conversations of one agent, each on its own stream. The first chat's turn
        // ends on its own once its reply has arrived.
        let fixture = StreamCapFixture()
        let sut = fixture.makeSUT()
        let ended = sut.chat(for: fixture.conversation(1), agent: fixture.agent)
        fixture.chatRepository(1).willStream(
            events: [.taskStarted(id: "task-1"), .textAppended(id: "a", text: "done"), .finished(.completed)]
        )
        ended.send(.draftChanged("go"))
        ended.send(.sendTapped)
        await waitUntil { ended.streamingBlockID == "task-1:a" }
        XCTAssertEqual(sut.streamingChats.count, 1)
        await waitUntil { !ended.isTurnActive }
        let streaming = (2...4).map { number in
            let chat = sut.chat(for: fixture.conversation(number), agent: fixture.agent)
            fixture.chatRepository(number).willStream(
                events: [.textAppended(id: "a", text: "streaming"), .finished(.completed)], keepingStreamOpen: true
            )
            chat.send(.draftChanged("go"))
            chat.send(.sendTapped)
            return chat
        }

        // When: the fourth stream opens, which would be over the cap with the ended one counted.
        await waitUntil { sut.streamingChats.count == 3 }

        // Then: only the three live streams are counted, in the order they began, and none was
        // closed for a turn that had ended.
        XCTAssertEqual(sut.streamingChats.map(\.chat.conversationID), streaming.map(\.conversationID))
        let live = try (2...4).map { try XCTUnwrap(fixture.chatRepositories[$0]) }
        XCTAssertTrue(live.allSatisfy { !$0.isClientStreamCancelled })
        XCTAssertTrue(fixture.chatRepository(1).recordedCancelledRuns.isEmpty)
    }

    func test_streamCap_theClosedChat_catchesUpWhenItIsInFrontAgain() async throws {
        // Given: a chat streaming over a held-open stream that names its task.
        let fixture = StreamCapFixture()
        let streamed = fixture.session(1)
        fixture.repository.willStream(
            events: [.taskStarted(id: "task-9"), .textAppended(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = fixture.makeSUT(makeChat: { agent, _, conversation in
            fixture.makeChat(
                agent: agent, session: streamed, conversation: conversation, repository: fixture.repository
            )
        })
        let chat = sut.chat(for: fixture.conversation(1), agent: fixture.agent)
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
        await waitUntil { fixture.conversations.conversations.first?.messages.count == 2 }
        fixture.repository.willLoad(
            transcript: [
                .message(id: "user-1", role: .user, text: "Hello"),
                .message(id: "a", role: .agent, text: "Par"),
                .turnRunning(taskID: "task-9")
            ],
            for: streamed.id
        )
        fixture.repository.willSubscribe(events: [
            .taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Partial and the rest"), .finished(.completed)
        ])
        chat.send(.viewAppeared)

        // Then: what the stream delivered is in the local copy, and the chat attaches to the run
        // again without stopping it.
        XCTAssertEqual(fixture.conversations.conversations.first?.messages.map(\.content), ["Hello", "Par"])
        await waitUntil { fixture.repository.recordedSubscribedTaskIDs == ["task-9"] && chat.phase == .idle }
        XCTAssertEqual(chat.blocks.map(\.text), ["Hello", "Partial and the rest"])
        XCTAssertEqual(fixture.repository.recordedCancelledRuns, [])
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

/// One test's server and local store, with a chat per conversation over its own repository.
@MainActor
private final class StreamCapFixture {
    /// The server the sessions are reconciled from, and the one the chat under test streams from.
    let repository = ScriptedA2ARepository()
    let conversations = MockConversationRepository()
    let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private(set) var chatRepositories: [Int: ScriptedA2ARepository] = [:]

    /// The session of conversation number `number`.
    func session(_ number: Int) -> KagentSessionSummary {
        KagentSessionSummary(
            id: "s\(number)", agentID: agent.id, name: "Chat \(number)", state: .ready, updatedAt: nil,
            failureMessage: nil
        )
    }

    func conversation(_ number: Int) -> Conversation {
        Conversation(title: "Chat \(number)", modelId: "kagent:\(agent.id)")
    }

    /// The repository the chat of conversation number `number` streams from.
    func chatRepository(_ number: Int) -> ScriptedA2ARepository {
        if let existing = chatRepositories[number] { return existing }
        let made = ScriptedA2ARepository()
        chatRepositories[number] = made
        return made
    }

    /// The owner over doubles, its chats on the sessions of their conversation numbers.
    func makeSUT(
        makeChat: KagentOpenChatsViewModel.MakeChat? = nil
    ) -> KagentOpenChatsViewModel {
        let store = conversations
        return KagentOpenChatsViewModel(
            makeRepository: { self.repository },
            makeChat: makeChat ?? { agent, _, conversation in
                let number = Int(conversation.title.split(separator: " ").last ?? "") ?? 0
                return self.makeChat(
                    agent: agent, session: self.session(number), conversation: conversation,
                    repository: self.chatRepository(number)
                )
            },
            isSignedIn: { true },
            signInID: { nil },
            conversationRepository: store,
            connectivity: MockKagentConnectivityMonitor()
        )
    }

    func makeChat(
        agent: KagentAgentSummary,
        session: KagentSessionSummary,
        conversation: Conversation,
        repository: ScriptedA2ARepository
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
}
