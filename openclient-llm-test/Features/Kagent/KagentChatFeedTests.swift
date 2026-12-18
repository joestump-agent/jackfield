//
//  KagentChatFeedTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// How a kagent transcript's rows become the activity feed the regular chat shows: tool calls
/// as cards of one round each, thinking with what it led to, and activity rows close together.
@MainActor
final class KagentChatFeedTests: XCTestCase {
    // MARK: - Properties

    private let sentAt = Date(timeIntervalSince1970: 1_797_363_424)
    private let usage = TokenUsage(promptTokens: 1450, completionTokens: 81, totalTokens: 1531)

    // MARK: - Rounds

    func test_toolCallsOfOneArtifact_areOneRound_andEachArtifactIsItsOwn() {
        // Given: two calls made by one model response, then one made by the next.
        let blocks: [KagentChatBlock] = [
            user("Find it"),
            tool("first/0", usage: usage), tool("first/1"),
            tool("second/0"),
            .agentText(id: "reply", text: "Found it", isStreaming: false)
        ]

        // When
        let items = KagentChatFeed.items(for: blocks)

        // Then
        XCTAssertEqual(items.map(\.id), ["u-Find it", "round/first/0", "round/second/0", "reply"])
        guard case .round(let first) = items[1], case .round(let second) = items[2] else {
            return XCTFail("Expected two rounds")
        }
        XCTAssertEqual(first.index, 1)
        XCTAssertEqual(first.tools.map(\.id), ["first/0", "first/1"])
        XCTAssertEqual(first.usage, usage)
        XCTAssertEqual(second.index, 2)
        XCTAssertEqual(second.tools.map(\.id), ["second/0"])
        XCTAssertNil(second.usage)
    }

    func test_rounds_areCountedWithinTheTurnAUserMessageStarts() {
        // Given
        let blocks: [KagentChatBlock] = [
            user("One"), tool("a/0"), tool("b/0"),
            user("Two"), tool("c/0")
        ]

        // When
        let rounds = KagentChatFeed.items(for: blocks).compactMap { item -> Int? in
            if case .round(let round) = item { return round.index }
            return nil
        }

        // Then
        XCTAssertEqual(rounds, [1, 2, 1])
    }

    // MARK: - Thinking

    func test_thinking_goesWithTheRoundOrTheReplyItLedTo() {
        // Given
        let blocks: [KagentChatBlock] = [
            user("Find it"),
            .thought(id: "a/thought", text: "I should search."), tool("a/0"),
            .thought(id: "b/thought", text: "That is enough."),
            .agentText(id: "b", text: "Found it", isStreaming: false)
        ]

        // When
        let items = KagentChatFeed.items(for: blocks)

        // Then: no thinking stands alone.
        XCTAssertEqual(items.count, 3)
        guard case .round(let round) = items[1] else { return XCTFail("Expected a round") }
        XCTAssertEqual(round.reasoning, "I should search.")
        XCTAssertEqual(items[2], .block(blocks[4], reasoning: "That is enough."))
    }

    func test_thinkingNothingFollowedYet_standsAlone_andAThoughtStartsANewRound() {
        // Given: thinking between two calls of the same artifact id prefix, then thinking still going.
        let blocks: [KagentChatBlock] = [
            user("Find it"),
            tool("a/0"),
            .thought(id: "t-1", text: "One more."), tool("a/1"),
            .thought(id: "t-2", text: "Hmm"), .thought(id: "t-3", text: "almost")
        ]

        // When
        let items = KagentChatFeed.items(for: blocks)

        // Then
        XCTAssertEqual(items.map(\.id), ["u-Find it", "round/a/0", "round/a/1", "t-2"])
        XCTAssertEqual(items.last, .thinking(id: "t-2", text: "Hmm\n\nalmost"))
    }

    func test_thinkingBeforeANotice_isKept() {
        // Given: the turn was stopped while the agent thought.
        let notice = KagentChatBlock.notice(.turnEnded(id: "end", state: .cancelled))
        let blocks: [KagentChatBlock] = [user("Find it"), .thought(id: "t", text: "Let me"), notice]

        // When / Then
        XCTAssertEqual(KagentChatFeed.items(for: blocks).map(\.id), ["u-Find it", "t", "end"])
    }

    // MARK: - Checkpoints

    func test_replyEndingInCompactionInfo_isACheckpoint_withTheThinkingBeforeIt() {
        // Given: the harness compacted its context, then the agent went on.
        let text = """
            Summary of the work

            <compaction_info replaced_messages="72">
            for the model
            </compaction_info>
            """
        let blocks: [KagentChatBlock] = [
            user("Keep going"),
            .thought(id: "a/thought", text: "Context is full."),
            .agentText(id: "a", text: text, isStreaming: false, sentAt: sentAt, usage: usage),
            .agentText(id: "b", text: "Done", isStreaming: false)
        ]

        // When
        let items = KagentChatFeed.items(for: blocks)

        // Then
        XCTAssertEqual(items.map(\.id), ["u-Keep going", "a", "b"])
        guard case .checkpoint(let checkpoint, let reasoning) = items[1] else {
            return XCTFail("Expected a checkpoint")
        }
        XCTAssertEqual(checkpoint.summary, "Summary of the work")
        XCTAssertEqual(checkpoint.replacedMessageCount, 72)
        XCTAssertEqual(checkpoint.usage, usage)
        XCTAssertEqual(reasoning, "Context is full.")
        XCTAssertEqual(items[2], .block(blocks[3], reasoning: nil))
        let transcript = KagentChatFeed.transcriptItems(for: blocks, isTurnActive: false, showsDebugDetails: false)
        let folded = ChatTranscriptItem<KagentChatMessage>.message(
            id: "a", .checkpoint(checkpoint, reasoning: "Context is full."), opensWithActivity: false
        )
        XCTAssertEqual(transcript[1], folded)
        XCTAssertEqual(ChatTranscriptItem.spacing(for: transcript)[2], ChatTranscriptLayout.messageSpacing)
    }

    // MARK: - Spacing

    func test_spacing_isTightBetweenActivityRows_andAMessageApartElsewhere() {
        // Given
        let blocks: [KagentChatBlock] = [
            user("Find it"),
            tool("a/0"), tool("b/0"),
            .thought(id: "c/thought", text: "Done."),
            .agentText(id: "c", text: "Found it", isStreaming: false),
            tool("d/0"),
            .agentText(id: "e", text: "And more", isStreaming: false)
        ]
        let items = KagentChatFeed.transcriptItems(for: blocks, isTurnActive: false, showsDebugDetails: false)

        // When
        let gaps = ChatTranscriptItem.spacing(for: items)

        // Then: the first item, then user to round, round to round, round to a reply that starts with
        // thinking, reply to round, round to a plain reply.
        XCTAssertEqual(gaps, [0, 16, 8, 8, 16, 16])
    }

    // MARK: - Transcript items

    func test_transcriptItems_mapTheFeedOntoTheSharedTranscript() {
        // Given
        let stopped = KagentChatNotice.turnEnded(id: "end", state: .cancelled)
        let blocks: [KagentChatBlock] = [
            user("Find it"),
            .thought(id: "a/thought", text: "Let me look"),
            tool("a/0"), tool("a/1"),
            .agentText(id: "b", text: "Found it", isStreaming: false),
            .notice(stopped)
        ]

        // When
        let items = KagentChatFeed.transcriptItems(for: blocks, isTurnActive: false, showsDebugDetails: true)

        // Then
        XCTAssertEqual(items.map(\.id), ["u-Find it", "round/a/0", "b", "end"])
        guard case .round(_, let round) = items[1] else { return XCTFail("Expected a round") }
        XCTAssertEqual(round.roundIndex, 1)
        XCTAssertEqual(round.reasoning, "Let me look")
        XCTAssertEqual(round.toolCalls.map(\.id), ["a/0", "a/1"])
        XCTAssertTrue(round.showsDebugDetails)
        guard case .notice(_, let text, let symbolName) = items[3] else { return XCTFail("Expected a notice") }
        XCTAssertEqual(text, stopped.text)
        XCTAssertEqual(symbolName, "stop.circle")
    }

    func test_transcriptItems_thinkingAtTheEnd_isActiveOnlyWhileTheTurnRuns() {
        // Given
        let blocks: [KagentChatBlock] = [user("Find it"), .thought(id: "t", text: "Let me")]

        // When
        let running = KagentChatFeed.transcriptItems(for: blocks, isTurnActive: true, showsDebugDetails: false)
        let ended = KagentChatFeed.transcriptItems(for: blocks, isTurnActive: false, showsDebugDetails: false)

        // Then
        XCTAssertEqual(running.last, .thinking(id: "t", text: "Let me", isActive: true))
        XCTAssertEqual(ended.last, .thinking(id: "t", text: "Let me", isActive: false))
    }

    func test_visibleDate_isTheFirstDatedMessageInView() {
        // Given
        let asked = Date(timeIntervalSince1970: 1_000)
        let answered = Date(timeIntervalSince1970: 2_000)
        let blocks: [KagentChatBlock] = [
            .userMessage(id: "u", text: "Find it", sentAt: asked),
            .agentText(id: "live", text: "Looking", isStreaming: true),
            .agentText(id: "b", text: "Found it", isStreaming: false, sentAt: answered)
        ]
        let items = KagentChatFeed.transcriptItems(for: blocks, isTurnActive: false, showsDebugDetails: false)

        // When / Then
        XCTAssertEqual(KagentChatFeed.visibleDate(in: items, visibleIDs: ["u", "b"]), asked)
        XCTAssertEqual(KagentChatFeed.visibleDate(in: items, visibleIDs: ["live", "b"]), answered)
        XCTAssertNil(KagentChatFeed.visibleDate(in: items, visibleIDs: ["live"]))
    }

    // MARK: - Tool rows

    func test_callState_askUserReadsAsTheRegularChatsTool_andOtherNamesStayVerbatim() {
        // Given
        let ask = KagentChatToolRow(id: "a/0", activity: KagentToolActivity(
            id: "a/0", callID: "c", name: "ask_user", arguments: "{}", response: nil
        ))
        let bash = KagentChatToolRow(id: "b/0", activity: KagentToolActivity(
            id: "b/0", callID: "d", name: "bash", arguments: #"{"cmd":"ls"}"#, response: #"{"out":"x"}"#
        ))

        // When / Then
        XCTAssertEqual(ask.callState.displayName, BuiltInTool.askUser.displayName)
        XCTAssertFalse(ask.callState.showsMonospacedName)
        XCTAssertEqual(ask.callState.outcome, .running)
        XCTAssertEqual(bash.callState.displayName, "bash")
        XCTAssertTrue(bash.callState.showsMonospacedName)
        XCTAssertEqual(bash.callState.outcome, .completed)
        XCTAssertEqual(bash.artifactID, "b")
    }

    func test_callState_ofACallWhoseTurnEndedWithoutAResult_isSkipped_notRunning() {
        // Given
        var row = KagentChatToolRow(id: "a/0", activity: KagentToolActivity(
            id: "a/0", callID: "c", name: "bash", arguments: "{}", response: nil
        ))
        XCTAssertEqual(row.callState.outcome, .running)

        // When
        row.endedWithoutResult = true

        // Then
        XCTAssertEqual(row.callState.outcome, .skipped)
        XCTAssertEqual(row.callState.result, KagentChatToolRow.endedWithoutResultText)

        // When: a result did arrive after all.
        row.activity.response = "4"

        // Then
        XCTAssertEqual(row.callState.outcome, .completed)
    }

    // MARK: - Private

    private func user(_ text: String) -> KagentChatBlock {
        .userMessage(id: "u-\(text)", text: text, sentAt: sentAt)
    }

    private func tool(_ id: String, usage: TokenUsage? = nil) -> KagentChatBlock {
        .tool(KagentChatToolRow(id: id, activity: KagentToolActivity(
            id: id, callID: id, name: "search", arguments: "{}", response: nil, usage: usage
        )))
    }
}
