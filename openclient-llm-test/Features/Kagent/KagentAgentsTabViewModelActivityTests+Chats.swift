//
//  KagentAgentsTabViewModelActivityTests+Chats.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How the chats the tab keeps for its sessions count as running or waiting before the server's
/// answer does, one chat per session and the agent's unsaved chat among the ones it holds.
@MainActor
extension KagentAgentsTabViewModelActivityTests {
    func test_activity_aChatStreamingHere_isRunningBeforeTheServerSays() async {
        // Given: the server names nothing, and the tab's chat is streaming a turn.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(
            events: [.taskStarted(id: "task-1"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let repository = makeTabRepository()
        let sut = makeSUT(repository: repository, chatRepository: chatRepository)
        await appearsAndSettle(sut, repository: repository)
        let chat = sut.chat(for: session, agent: Self.agents[0])
        chat.send(.draftChanged("Hello"))
        chat.send(.sendTapped)
        await waitUntil { chat.streamingBlockID != nil }

        // Then: the chat's own turn is what the tab shows, and it is added to the agent's list.
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id, session: Self.sessionID),
            // The turn's task is named by its id, so a stop can cancel it.
            KagentActiveSession(sessionID: Self.sessionID, state: .working, taskIDs: ["task-1"])
        )
        XCTAssertEqual(
            sut.activity(agentID: Self.agents[0].id),
            [KagentActiveSession(sessionID: Self.sessionID, state: .working, taskIDs: ["task-1"])]
        )
    }

    func test_activity_aChatWaitingForAnAnswerHere_isWaitingBeforeTheServerSays() async {
        // Given: the server names nothing, and the tab's chat is parked on a question.
        let chatRepository = ScriptedKagentRepository()
        chatRepository.willStream(events: [.taskStarted(id: "task-1"), .questionAsked(KagentTurnFixtures.request)])
        let repository = makeTabRepository()
        let sut = makeSUT(repository: repository, chatRepository: chatRepository)
        await appearsAndSettle(sut, repository: repository)
        let chat = sut.chat(for: session, agent: Self.agents[0])
        chat.send(.draftChanged("Ask me"))
        chat.send(.sendTapped)
        await waitUntil { chat.isWaitingForAnswer }

        // Then
        let shown = sut.activity(agentID: Self.agents[0].id, session: Self.sessionID)
        XCTAssertEqual(shown, KagentActiveSession(sessionID: Self.sessionID, state: .inputRequired))
        XCTAssertTrue(shown?.isWaitingForAnswer ?? false)
        XCTAssertFalse(shown?.isRunning ?? true)
    }

    func test_activity_anIdleChat_andASessionItIsNotShowing_readTheServerAlone() async {
        // Given: the tab's chat sits on one session and the server names another.
        let repository = makeTabRepository(named: [
            Self.agents[0].id: [KagentActiveSession(sessionID: "session-7", state: .working)]
        ])
        let sut = makeSUT(repository: repository, chatRepository: ScriptedKagentRepository())
        await appearsAndSettle(sut, repository: repository)
        let chat = sut.chat(for: session, agent: Self.agents[0])
        XCTAssertTrue(chat.blocks.isEmpty)

        // Then: the session the server named reads as running, and the chat's own idle session adds
        // nothing to the agent's list.
        XCTAssertTrue(sut.activity(agentID: Self.agents[0].id, session: "session-7")?.isRunning ?? false)
        XCTAssertNil(sut.activity(agentID: Self.agents[0].id, session: Self.sessionID))
        XCTAssertEqual(sut.activity(agentID: Self.agents[0].id), [
            KagentActiveSession(sessionID: "session-7", state: .working)
        ])
    }
}
