//
//  KagentChatScrollSnapshotTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The snapshot a kagent chat drives the shared transcript scroll view with.
@MainActor
final class KagentChatScrollSnapshotTests: XCTestCase {
    // MARK: - Properties

    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let sentAt = Date(timeIntervalSince1970: 1_000)

    // MARK: - Tests

    func test_scrollSnapshot_emptyChat_hasNoLastItem() {
        // Given
        let sut = makeSUT()

        // When
        let snapshot = sut.scrollSnapshot

        // Then
        XCTAssertNil(snapshot.lastMessageId)
        XCTAssertEqual(snapshot.responseRevision, 0)
        XCTAssertFalse(snapshot.isStreaming)
    }

    func test_scrollSnapshot_everyRowChange_isStreamedContent() {
        // Given
        let sut = makeSUT()
        sut.blocks = [.userMessage(id: "u", text: "Find it", sentAt: sentAt)]
        let before = sut.scrollSnapshot

        // When
        sut.blocks.append(.agentText(id: "a", text: "Look", isStreaming: true))
        let appended = sut.scrollSnapshot
        sut.blocks[1] = .agentText(id: "a", text: "Looking", isStreaming: true)
        let grown = sut.scrollSnapshot

        // Then
        XCTAssertGreaterThan(appended.streamingRevision, before.streamingRevision)
        XCTAssertGreaterThan(grown.streamingRevision, appended.streamingRevision)
        XCTAssertEqual(grown.lastMessageId, "a")
        XCTAssertEqual(grown.sessionId, before.sessionId)
    }

    func test_scrollSnapshot_eachUserMessage_startsAResponse() {
        // Given
        let sut = makeSUT()
        sut.blocks = [
            .userMessage(id: "u1", text: "Find it", sentAt: sentAt),
            .agentText(id: "a1", text: "Found it", isStreaming: false)
        ]
        let first = sut.scrollSnapshot

        // When
        sut.blocks.append(.userMessage(id: "u2", text: "And the other", sentAt: sentAt))

        // Then
        XCTAssertEqual(first.responseRevision, 1)
        XCTAssertEqual(sut.scrollSnapshot.responseRevision, 2)
    }

    func test_scrollSnapshot_anotherSession_isAnotherTranscript() {
        // Given
        let reopened = KagentSessionSummary(
            id: "session-1", agentID: agent.id, name: "Drafting", state: .ready, updatedAt: nil, failureMessage: nil
        )

        // When
        let newChat = makeSUT().scrollSnapshot
        let earlier = makeSUT(session: reopened).scrollSnapshot

        // Then
        XCTAssertNotEqual(newChat.sessionId, earlier.sessionId)
    }

    // MARK: - Private

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: ScriptedKagentRepository(),
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }
}
