//
//  AgentToolCallStateCacheTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How often a chat works out what its tool calls show. The tests count the states made, which is what parses a call's
/// arguments and result, rather than timing it.
@MainActor
final class AgentToolCallStateCacheTests: XCTestCase {
    // MARK: - Tests — Streaming

    func test_streamedFlush_afterFiftyRounds_derivesNoFinishedCallAgain() {
        // Given
        let reply = ChatMessage(role: .assistant, content: "")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.messages = [ChatMessage(role: .user, content: "Go")] + (1...50).flatMap(makeRound) + [reply]
        loadedState.isStreaming = true
        let viewModel = ChatViewModel(state: .loaded(loadedState), settingsManager: MockSettingsManager())
        viewModel.activeAssistantMessageId = reply.id
        let sut = ModelChatSession(viewModel)
        let first = sut.transcriptValue
        XCTAssertEqual(sut.todoList?.items.map(\.content), ["Round 50"])
        XCTAssertEqual(viewModel.presentation.transcriptBuilder.callStates.derivationCount, 100)

        // When
        for _ in 1...20 {
            viewModel.applyStreamingTextUpdates([.token("word ")], assistantMessageId: reply.id)
            XCTAssertEqual(sut.transcriptValue.agentRounds, first.agentRounds)
            XCTAssertEqual(sut.todoList?.items.map(\.content), ["Round 50"])
        }

        // Then
        XCTAssertEqual(viewModel.presentation.transcriptBuilder.callStates.derivationCount, 100)
    }

    func test_agentChatFeed_passedAgain_derivesOnlyTheCallThatChanged() {
        // Given
        let sut = AgentToolCallStateCache()
        var blocks: [AgentChatBlock] = (1...3).map { makeToolBlock("call-\($0)", response: "Done") }
        blocks.append(makeToolBlock("call-4", response: nil))
        _ = makeFeed(blocks, sut)
        XCTAssertEqual(sut.derivationCount, 4)

        // When
        _ = makeFeed(blocks, sut)
        XCTAssertEqual(sut.derivationCount, 4)
        blocks[3] = makeToolBlock("call-4", response: "Done")
        let items = makeFeed(blocks, sut)

        // Then
        XCTAssertEqual(sut.derivationCount, 5)
        guard case .round(_, let round)? = items.last else { return XCTFail("Expected a round") }
        XCTAssertEqual(round.toolCalls.map(\.outcome), [.completed])
    }

    // MARK: - Tests — Changes a finished call still shows

    func test_state_resultArrives_showsTheNewOutcome() {
        // Given
        let sut = AgentToolCallStateCache()
        XCTAssertEqual(sut.state(for: makeSource(result: nil)).outcome, .running)

        // When / Then
        XCTAssertEqual(sut.state(for: makeSource(result: "Sunny")).outcome, .completed)
        XCTAssertEqual(sut.state(for: makeSource(result: "Error executing weather: offline")).outcome, .failed)
    }

    func test_state_everySourceField_isPartOfTheMatch() {
        // Given
        let icon = MCPServerIconReference(source: .selfhSt, name: "files")
        let sources = [
            makeSource(),
            makeSource(name: "other"),
            makeSource(displayName: "Weather"),
            makeSource(arguments: #"{"city":"Porto"}"#),
            makeSource(result: "Rain"),
            makeSource(showsMonospacedName: true),
            makeSource(displayDescription: "Reads the weather"),
            makeSource(serverIconReference: icon)
        ]
        let sut = AgentToolCallStateCache()

        // When
        let states = sut.pass { sources.map { sut.state(for: $0) } }

        // Then
        XCTAssertEqual(sut.derivationCount, sources.count)
        XCTAssertEqual(states, sources.map(AgentToolCallState.init))
    }

    func test_rounds_reusingCallIDs_keepTheirOwnArgumentsAndResults() {
        // Given: a server that numbers the calls of every round from zero
        let sut = AgentToolCallStateCache()
        let messages = ["Lisbon", "Porto"].flatMap { city in
            [
                ChatMessage(role: .assistant, content: "", toolCalls: [
                    makeCall("call_0", name: "Read", arguments: #"{"path":"\#(city).md"}"#)
                ]),
                ChatMessage(role: .tool, content: city, toolCallId: "call_0", toolName: "Read")
            ]
        }
        func rounds() -> [AgentRoundCardState] {
            let built = sut.pass {
                AgentRoundCardState.rounds(
                    in: messages, usages: [:], mcpTools: [:], showsDebugDetails: false, callStates: sut
                )
            }
            return messages.compactMap { built.byMessage[$0.id] }
        }

        // When
        _ = rounds()
        let titles = rounds().flatMap(\.toolCalls).map(\.title)

        // Then
        XCTAssertEqual(titles, ["Lisbon.md", "Porto.md"])
        XCTAssertEqual(sut.derivationCount, 2)
    }

    func test_pass_dropsTheStatesOfCallsThatAreGone() {
        // Given
        let sut = AgentToolCallStateCache()
        _ = sut.pass { sut.state(for: makeSource()) }

        // When
        sut.pass {}
        _ = sut.pass { sut.state(for: makeSource()) }

        // Then
        XCTAssertEqual(sut.derivationCount, 2)
    }

    // MARK: - Private

    private func makeRound(_ index: Int) -> [ChatMessage] {
        let write = makeCall("write-\(index)", name: "Write", arguments: #"{"path":"\#(index).md","content":"text"}"#)
        let todos = makeCall(
            "todos-\(index)",
            name: "todos",
            arguments: #"{"todos":[{"content":"Round \#(index)","status":"in_progress"}]}"#
        )
        return [
            ChatMessage(role: .assistant, content: "", toolCalls: [write, todos]),
            ChatMessage(role: .tool, content: "Written", toolCallId: write.id, toolName: "Write"),
            ChatMessage(role: .tool, content: "Task list updated.", toolCallId: todos.id, toolName: "todos")
        ]
    }

    private func makeCall(_ id: String, name: String, arguments: String) -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: name, arguments: arguments))
    }

    private func makeSource(
        name: String = "weather",
        displayName: String = "weather",
        arguments: String = "{}",
        result: String? = nil,
        showsMonospacedName: Bool = false,
        displayDescription: String? = nil,
        serverIconReference: MCPServerIconReference? = nil
    ) -> AgentToolCallState.Source {
        AgentToolCallState.Source(
            id: "call",
            name: name,
            displayName: displayName,
            arguments: arguments,
            result: result,
            showsMonospacedName: showsMonospacedName,
            displayDescription: displayDescription,
            serverIconReference: serverIconReference
        )
    }

    private func makeToolBlock(_ id: String, response: String?) -> AgentChatBlock {
        .tool(AgentChatToolRow(id: id, activity: AgentToolActivity(
            id: id, callID: id, name: "Read", arguments: #"{"path":"README.md"}"#, response: response
        )))
    }

    private func makeFeed(
        _ blocks: [AgentChatBlock], _ callStates: AgentToolCallStateCache
    ) -> [ChatTranscriptItem<AgentChatMessage>] {
        callStates.pass {
            AgentChatFeed.transcriptItems(
                for: blocks, isTurnActive: true, showsDebugDetails: false, callStates: callStates
            )
        }
    }
}
