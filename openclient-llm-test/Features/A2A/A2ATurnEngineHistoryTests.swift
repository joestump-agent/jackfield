//
//  A2ATurnEngineHistoryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The order of the History sheet of a kagent chat.
@MainActor
final class A2ATurnEngineHistoryTests: XCTestCase {
    // MARK: - Properties

    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")

    // MARK: - Tests

    func test_history_listsTheSessionUpdatedLastFirst_andUndatedOnesAfterInServerOrder() async throws {
        // Given: the server lists the oldest session first, with two it did not date.
        let repository = ScriptedA2ARepository()
        let tasks = [
            task("oldest", updatedAt: Date(timeIntervalSince1970: 1_797_300_000)),
            task("undated-1", updatedAt: nil),
            task("newest", updatedAt: Date(timeIntervalSince1970: 1_797_363_424)),
            task("undated-2", updatedAt: nil),
            task("middle", updatedAt: Date(timeIntervalSince1970: 1_797_350_000))
        ]
        repository.willList(tasks: tasks)
        let sut = A2ATurnEngine(
            agent: agent, a2aRepository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )

        // When
        sut.send(.historyOpened)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while sut.historyState != .loaded, clock.now < deadline {
            await Task.yield()
        }

        // Then
        XCTAssertEqual(sut.historySessions.map(\.id), ["newest", "middle", "oldest", "undated-1", "undated-2"])
    }

    func test_newestFirst_sessionsUpdatedAtTheSameTime_keepTheServerOrder() {
        // Given
        let updatedAt = Date(timeIntervalSince1970: 1_797_363_424)
        let sessions = [session("a", updatedAt: updatedAt), session("b", updatedAt: updatedAt)]

        // When / Then
        XCTAssertEqual(A2ATurnEngine.newestFirst(sessions).map(\.id), ["a", "b"])
    }

    func test_history_overA2AWithNoTasks_listsNothing() async {
        // Given: the server holds no task yet.
        let repository = ScriptedA2ARepository()
        let sut = A2ATurnEngine(
            agent: agent, a2aRepository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )

        // When
        sut.send(.historyOpened)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while sut.historyState != .loaded, clock.now < deadline {
            await Task.yield()
        }

        // Then
        XCTAssertTrue(sut.historySessions.isEmpty)
        XCTAssertTrue(repository.recordedCalls.contains("listTasks"))
    }

    // MARK: - Private

    private func session(_ id: String, updatedAt: Date?) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: "kagent/coder", name: id, state: .ready, updatedAt: updatedAt, failureMessage: nil
        )
    }

    /// A task running in the context this id names, dated by the given status timestamp.
    private func task(_ contextID: String, updatedAt: Date?) -> A2ATask {
        A2ATask(
            id: "task-\(contextID)", contextID: contextID,
            status: A2ATaskStatus(state: .completed, message: nil, timestamp: updatedAt),
            artifacts: [], history: [], metadata: [:]
        )
    }
}
