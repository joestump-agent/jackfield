//
//  AgentChatLiveReplyTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Observation
import SwiftUI
import XCTest
@testable import openclient_llm

/// What streamed text draws again in an agent chat. As in `ChatLiveReplyTests`, a test evaluates a view's body and asks
/// whether anything it read has changed since.
@MainActor
final class AgentChatLiveReplyTests: XCTestCase {
    // MARK: - Properties

    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let question = AgentChatBlock.userMessage(
        id: "question", text: "Question", sentAt: Date(timeIntervalSince1970: 1_000)
    )

    // MARK: - Tests — What streamed text draws

    func test_streamedText_drawsOnlyTheLiveRowAgain() {
        // Given
        let sut = makeSession()
        stream([.textAppended(id: "a", text: "Hello")], into: sut)
        let rows = makeRows(sut)
        XCTAssertEqual(rows.map { $0.liveReply != nil }, [false, true])
        let draws = Draws()
        let bodies = Draws()
        for (index, row) in rows.enumerated() {
            draws.track("row \(index)") { _ = row.body }
        }
        bodies.track("transcript") { _ = self.makeTranscript(sut).body }
        bodies.track("shell") { self.readShell(sut) }

        // When
        stream([.textAppended(id: "a", text: " world")], into: sut)

        // Then
        XCTAssertEqual(draws.names, ["row 1"])
        XCTAssertEqual(bodies.names, [])
        XCTAssertEqual(sut.engine.liveReply.text.content, "Hello world")
        XCTAssertEqual(sut.blocks.last?.text, "Hello world")

        // And a change they do show reaches them, which proves that they were being watched
        sut.engine.clearTurn(succeeded: true)
        XCTAssertEqual(Set(bodies.names), ["transcript", "shell"])
    }

    func test_streamedText_doesNoMoreWorkInALongerChat() {
        for count in [2, 300] {
            // Given
            let earlier = (0..<count).map {
                AgentChatBlock.agentText(id: "earlier-\($0)", text: "Reply \($0)", isStreaming: false)
            }
            let sut = makeSession(earlier: earlier)
            stream([.textAppended(id: "a", text: "0 ")], into: sut)
            _ = sut.transcriptValue
            let builds = sut.transcriptBuilder.buildCount
            let searches = sut.transcriptBuilder.checkpointSearchCount
            let revision = sut.engine.transcriptRevision

            // When
            stream((1..<20).map { .textAppended(id: "a", text: "\($0) ") }, into: sut)

            // Then: nothing tells the transcript to be read again, so no row is mapped and no reply is searched.
            XCTAssertEqual(sut.engine.transcriptRevision, revision)
            XCTAssertEqual(sut.engine.liveReply.revision, 19)
            XCTAssertEqual(sut.transcriptBuilder.buildCount, builds)
            XCTAssertEqual(sut.transcriptBuilder.checkpointSearchCount, searches)
        }
    }

    func test_composerChange_leavesTheTranscriptAlone() {
        // Given
        let sut = makeSession()
        let bodies = Draws()
        bodies.track("transcript") { _ = self.makeTranscript(sut).body }

        // When
        sut.setComposerText("Next question")

        // Then
        XCTAssertEqual(bodies.names, [])
    }

    // MARK: - Tests — The live row

    func test_thinkingOnItsOwn_isTheLiveRowUntilTheReplyTakesItOver() {
        // Given: two thoughts, which the transcript shows as one.
        let sut = makeSession()
        stream([
            .thoughtAppended(id: "a/thought", text: "First"), .thoughtAppended(id: "b/thought", text: "Then")
        ], into: sut)
        let before = sut.transcriptValue

        // When
        stream([.thoughtAppended(id: "b/thought", text: " this")], into: sut)

        // Then
        XCTAssertEqual(before.items.last, .thinking(id: "a/thought", text: "First\n\nThen", isActive: true))
        XCTAssertEqual(sut.engine.liveReply.snapshot, ChatLiveReply.Snapshot(
            itemID: "a/thought", text: ChatLiveReply.Text(content: "First\n\nThen this")
        ))

        // When
        stream([.textAppended(id: "b", text: "Done")], into: sut)

        // Then
        XCTAssertEqual(sut.transcriptValue.items.count, 2)
        XCTAssertEqual(sut.engine.liveReply.snapshot, ChatLiveReply.Snapshot(
            itemID: "b", text: ChatLiveReply.Text(content: "Done", reasoning: "First\n\nThen this")
        ))
    }

    func test_wholeReplySentEachTime_onlyGrowsTheLiveRowWhileItAddsToIt() {
        // Given
        let sut = makeSession()
        stream([.textReplaced(id: "a", text: "Café")], into: sut)
        let revision = sut.engine.transcriptRevision

        // When
        stream([.textReplaced(id: "a", text: "Café au"), .textReplaced(id: "a", text: "Café au lait")], into: sut)

        // Then
        XCTAssertEqual(sut.engine.transcriptRevision, revision)
        XCTAssertEqual(sut.blocks.last?.text, "Café au lait")
        XCTAssertEqual(sut.engine.liveReply.text.content, "Café au lait")

        // When: the agent takes something back.
        stream([.textReplaced(id: "a", text: "Tea")], into: sut)

        // Then
        XCTAssertGreaterThan(sut.engine.transcriptRevision, revision)
        XCTAssertEqual(sut.blocks.last?.text, "Tea")
        XCTAssertEqual(sut.engine.liveReply.text.content, "Tea")
    }

    func test_otherChange_settlesTheStreamedText() {
        // Given
        let sut = makeSession()
        stream([.textAppended(id: "a", text: "One"), .textAppended(id: "a", text: " two")], into: sut)

        // When
        stream([.toolCall(AgentToolActivity(
            id: "b/1", callID: "call-1", name: "read", arguments: "{}", response: nil
        ))], into: sut)

        // Then
        XCTAssertEqual(replyTexts(in: sut.transcriptValue), ["One two"])
        XCTAssertNil(sut.engine.liveReply.itemID)
    }

    func test_endOfTurn_handsTheReplyToTheTranscript() {
        for event in [AgentTurnEvent.textAppended(id: "a", text: "Done"), .thoughtAppended(id: "a", text: "Done")] {
            // Given
            let sut = makeSession()
            stream([event, event], into: sut)
            XCTAssertNotNil(sut.engine.liveReply.itemID)

            // When
            sut.engine.clearTurn(succeeded: true)

            // Then
            XCTAssertNil(sut.engine.liveReply.itemID)
            XCTAssertTrue(makeRows(sut).allSatisfy { $0.liveReply == nil })
            switch sut.transcriptValue.items.last {
            case .thinking(_, let text, let isActive)?:
                XCTAssertEqual(text, "DoneDone")
                XCTAssertFalse(isActive)
            default:
                XCTAssertEqual(replyTexts(in: sut.transcriptValue), ["DoneDone"])
            }
        }
    }

    func test_frozenTranscript_holdsTheReplyAsItWas() {
        // Given
        let sut = makeSession()
        stream([.textAppended(id: "a", text: "Be"), .textAppended(id: "a", text: "fore")], into: sut)

        // When
        let frozen = sut.frozenTranscript(sut.transcriptValue)
        stream([.textAppended(id: "a", text: " after")], into: sut)

        // Then
        XCTAssertTrue(frozen.isFrozen)
        XCTAssertEqual(replyTexts(in: frozen), ["Before"])
        XCTAssertEqual(sut.engine.liveReply.text.content, "Before after")
    }

    // MARK: - Tests — Checkpoints

    func test_checkpoint_isLookedForOnceAndOnlyInAFinishedReply() {
        // Given
        let summary = "Summary\n<compaction_info replaced_messages=\"3\"></compaction_info>"
        let sut = makeSession()
        stream([.textAppended(id: "a", text: summary)], into: sut)

        // Then: while it arrives it is a reply like any other.
        XCTAssertEqual(replyTexts(in: sut.transcriptValue), [summary])
        XCTAssertEqual(sut.transcriptBuilder.checkpointSearchCount, 0)

        // When
        sut.engine.clearTurn(succeeded: true)
        let settled = sut.transcriptValue
        sut.engine.blocks.append(question)
        _ = sut.transcriptValue

        // Then
        guard case .message(_, .checkpoint(let checkpoint, _), _)? = settled.items.last else {
            return XCTFail("Expected a checkpoint, got \(settled.items)")
        }
        XCTAssertEqual(checkpoint.replacedMessageCount, 3)
        XCTAssertEqual(sut.transcriptBuilder.checkpointSearchCount, 1)
    }

    // MARK: - Tests — Message ids

    func test_savedMessageID_winsOverOneGivenBefore() {
        // Given: a row that was given an id before the conversation was read.
        let sut = makeSession()
        let given = sut.engine.chatMessageID(forAgentTranscriptID: "a")
        let saved = ChatMessage(role: .assistant, content: "Reply", agentSourceID: "a")
        let later = ChatMessage(role: .assistant, content: "Reply", agentSourceID: "a")

        // When / Then
        sut.engine.mirroredConversation = Conversation(modelId: "a2a:kagent/coder", messages: [saved, later])
        XCTAssertEqual(sut.engine.chatMessageID(forAgentTranscriptID: "a"), saved.id)

        // And another conversation is not answered from the one before it.
        sut.engine.mirroredConversation = Conversation(modelId: "a2a:kagent/coder", messages: [later])
        XCTAssertEqual(sut.engine.chatMessageID(forAgentTranscriptID: "a"), later.id)
        sut.engine.mirroredConversation = nil
        XCTAssertEqual(sut.engine.chatMessageID(forAgentTranscriptID: "a"), given)
    }

    // MARK: - Private

    /// A chat whose turn is under way.
    private func makeSession(earlier: [AgentChatBlock] = []) -> AgentChatSession {
        let engine = A2ATurnEngine(
            agent: agent, a2aRepository: ScriptedA2ARepository(),
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
        engine.blocks = earlier + [question]
        engine.phase = .streaming
        return AgentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: agent)
    }

    /// Applies the events and shows each one's text as if the interval between two flushes had passed.
    private func stream(_ events: [AgentTurnEvent], into session: AgentChatSession) {
        for event in events {
            session.engine.apply(event)
            session.engine.flushText()
        }
    }

    private func makeRows(_ session: AgentChatSession) -> [AgentChatBlockView] {
        session.transcriptValue.items.compactMap { item in
            guard case .message(_, .block(let block, let reasoning), _) = item else { return nil }
            return session.row(for: block, reasoning: reasoning, liveReply: session.liveReply)
        }
    }

    private func replyTexts(in transcript: AgentChatTranscript) -> [String] {
        transcript.items.compactMap { item in
            guard case .message(_, .block(.agentText(_, let text, _, _, _), _), _) = item else { return nil }
            return text
        }
    }

    private func makeTranscript(_ session: AgentChatSession) -> ChatTranscriptView<AgentChatSession> {
        ChatTranscriptView(
            session: session, scrollToItemID: .constant(nil), todoPanelRevision: 0, onCustomizationSettingsTapped: nil
        )
    }

    /// What the chat's toolbar, picker and composer read from a session.
    private func readShell(_ session: AgentChatSession) {
        _ = (session.navigationTitle, session.isStreaming, session.isEmptyChat, session.isPickerDisabled)
        _ = (session.canSend, session.todoList)
    }
}

// MARK: - Draws

/// The views whose reads have changed since they were evaluated.
private nonisolated final class Draws: @unchecked Sendable {
    private(set) var names: [String] = []

    @MainActor
    func track(_ name: String, _ read: () -> Void) {
        withObservationTracking(read) { [self] in names.append(name) }
    }
}
