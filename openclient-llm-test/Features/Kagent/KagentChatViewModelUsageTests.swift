//
//  KagentChatViewModelUsageTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The token usage and the times a kagent chat shows on its rows.
@MainActor
final class KagentChatViewModelUsageTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private var settingsManager: MockSettingsManager!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    private let usage = TokenUsage(promptTokens: 1428, completionTokens: 8, totalTokens: 1436)

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
        settingsManager = MockSettingsManager()
    }

    override func tearDown() async throws {
        repository = nil
        settingsManager = nil
        try await super.tearDown()
    }

    // MARK: - Live turns

    func test_turn_reportingItsUsage_putsItOnTheLastTextOfTheTurn() async throws {
        // Given: two text rows with a tool call between them, then what the turn used.
        let call = KagentToolActivity(id: "tools/0", callID: "call-1", name: "search", arguments: "{}", response: nil)
        repository.willStream(events: [
            .textReplaced(id: "a", text: "Looking"), .toolCall(call), .textReplaced(id: "b", text: "Found it"),
            .usageReported(usage), .finished(.completed)
        ])
        let sut = makeSUT()

        // When
        sut.send(.draftChanged("Find it"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(sut.blocks.count, 4)
        XCTAssertEqual(sut.blocks[1], .agentText(id: "a", text: "Looking", isStreaming: false))
        XCTAssertEqual(sut.blocks[3], .agentText(id: "b", text: "Found it", isStreaming: false, usage: usage))
    }

    func test_turn_reportingUsageWithoutAnyText_leavesTheTurnBeforeItAlone() async throws {
        // Given: a first turn whose reply shows its usage.
        repository.willStream(events: [
            .textReplaced(id: "a", text: "One"), .usageReported(usage), .finished(.completed)
        ])
        let sut = makeSUT()
        sut.send(.draftChanged("First"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle }

        // When: the next turn counts its tokens and writes nothing.
        let later = TokenUsage(promptTokens: 9000, completionTokens: 1, totalTokens: 9001)
        repository.willStream(events: [.usageReported(later), .finished(.completed)])
        sut.send(.draftChanged("Second"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && sut.blocks.count == 3 }

        // Then
        XCTAssertEqual(sut.blocks[1], .agentText(id: "a", text: "One", isStreaming: false, usage: usage))
    }

    // MARK: - Stored transcripts

    func test_reopen_storedTranscript_keepsTheTimesAndTheUsageTheServerGave() async throws {
        // Given
        let asked = Date(timeIntervalSince1970: 1_797_363_418)
        let answered = Date(timeIntervalSince1970: 1_797_363_424)
        repository.willLoad(transcript: [
            .message(id: "user-1", role: .user, text: "Find it", sentAt: asked),
            .message(id: "reply", role: .agent, text: "Found it", sentAt: answered, usage: usage)
        ], for: session.id)
        let sut = makeSUT(session: session)

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // Then
        XCTAssertEqual(sut.blocks, [
            .userMessage(id: "user-1", text: "Find it", sentAt: asked),
            .agentText(id: "reply", text: "Found it", isStreaming: false, sentAt: answered, usage: usage)
        ])
    }

    // MARK: - Setting

    func test_showsTokenUsage_followsTheSetting_eachTimeTheChatAppears() {
        // Given
        settingsManager.showTokenUsage = false
        let sut = makeSUT()
        XCTAssertFalse(sut.showsTokenUsage)

        // When
        settingsManager.showTokenUsage = true
        sut.send(.viewAppeared)

        // Then
        XCTAssertTrue(sut.showsTokenUsage)
    }

    // MARK: - Private

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        repository.willCreate(session: self.session)
        return KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: settingsManager,
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// Yields until `condition` holds, or fails the test after a bound.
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
