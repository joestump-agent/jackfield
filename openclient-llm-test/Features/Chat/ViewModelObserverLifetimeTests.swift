//
//  ViewModelObserverLifetimeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A view model that observes notifications for as long as it lives ends its observers with it. An
/// observer left behind waits for a notification that may never come, and there is one more of them
/// for every view model released.
@MainActor
final class ViewModelObserverLifetimeTests: XCTestCase {
    func test_chatViewModel_released_endsItsObservers() async throws {
        // Given
        var chat: ChatViewModel? = ChatViewModel(
            draftStore: try makeTemporaryChatDraftStore(), settingsManager: MockSettingsManager()
        )
        let observers = [
            chat?.appDataResetObservationTask,
            chat?.mcpSettingsObservationTask,
            chat?.builtInToolSettingsObservationTask,
            chat?.modelConfigurationObservationTask
        ].compactMap { $0 }
        XCTAssertEqual(observers.count, 4)
        let isReleased = { [weak chat] in chat == nil }

        // When
        chat = nil

        // Then
        XCTAssertTrue(isReleased())
        await assertEnded(observers)
    }

    func test_conversationListViewModel_released_endsItsObservers() async {
        // Given
        var history: ConversationListViewModel? = ConversationListViewModel(
            settingsManager: MockSettingsManager(), folderRepository: ListFolderStoreDouble(),
            a2aAgentStore: StubA2AAgentStore()
        )
        let observers = [
            history?.appDataResetObservationTask, history?.conversationUpdateObservationTask
        ].compactMap { $0 }
        XCTAssertEqual(observers.count, 2)
        let isReleased = { [weak history] in history == nil }

        // When
        history = nil

        // Then
        XCTAssertTrue(isReleased())
        await assertEnded(observers)
    }
}

// MARK: - Private

private extension ViewModelObserverLifetimeTests {
    func assertEnded(_ tasks: [Task<Void, Never>]) async {
        let ended = expectation(description: "Every observer ended")
        ended.expectedFulfillmentCount = tasks.count
        for task in tasks {
            Task {
                await task.value
                ended.fulfill()
            }
        }
        await fulfillment(of: [ended], timeout: 5)
    }
}
