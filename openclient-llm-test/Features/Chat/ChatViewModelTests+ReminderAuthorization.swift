//
//  ChatViewModelTests+ReminderAuthorization.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/15/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - Tests — reminder authorization on load

@MainActor
extension ChatViewModelTests {
    func test_send_viewAppeared_refreshesReminderAuthorizationFromInjectedScheduler() async throws {
        // Given
        let scheduler = try XCTUnwrap(sut.reminderScheduler as? MockReminderScheduler)
        scheduler.authorization = .denied
        mockFetchModels.result = .success([LLMModel(id: "gpt-4")])

        // When
        sut.send(.viewAppeared)
        await sut.loadTask?.value

        // Then
        XCTAssertEqual(ReminderAuthorizationCache.latest, .denied)
        ReminderAuthorizationCache.update(.undecided)
    }

    func test_send_viewAppeared_pendingReminderAuthorization_publishesCatalogWithoutWaiting() async throws {
        // Given
        let scheduler = try XCTUnwrap(sut.reminderScheduler as? MockReminderScheduler)
        let release = AsyncStream<Void>.makeStream()
        let statusRequested = expectation(description: "Reminder authorization requested")
        statusRequested.assertForOverFulfill = false
        scheduler.onAuthorizationStatus = { statusRequested.fulfill() }
        scheduler.authorizationStatusGate = {
            for await _ in release.stream {}
        }
        mockFetchModels.result = .success([LLMModel(id: "gpt-4")])

        // When
        sut.send(.viewAppeared)
        let loadTask = try XCTUnwrap(sut.loadTask)
        await fulfillment(of: [statusRequested], timeout: 10)
        await waitUntil {
            if case .loaded = self.sut.state { return true }
            return false
        }

        // Then
        XCTAssertEqual(try requireLoadedState(of: sut).selectedModel?.id, "gpt-4")
        release.continuation.finish()
        await loadTask.value
    }
}
