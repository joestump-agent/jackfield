//
//  KagentChatViewModelA2AResumeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentChatViewModelA2AResumeTests: XCTestCase {
    private let agent = KagentAgentSummary(id: "a2a-agent", namespace: "a2a-agent", name: "A2A Agent")
    private let session = KagentSessionSummary(
        id: "context-1", agentID: "a2a-agent", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )

    func test_reattach_withA2ARepository_usesSubscribeToTask() async {
        // Given
        let a2a = A2AResumeRepository(events: [
            .taskStarted(id: "task-9"), .textReplaced(id: "a", text: "Partial and the rest"), .finished(.completed)
        ])
        let kagent = ScriptedKagentRepository()
        let sut = KagentChatViewModel(
            agent: agent, session: session, repository: kagent, a2aRepository: a2a,
            settingsManager: MockSettingsManager(), backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )

        // When
        sut.reattach(to: "task-9")
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(a2a.subscribedTaskIDs, ["task-9"])
        XCTAssertFalse(kagent.recordedCalls.contains("subscribeToTurn"))
        XCTAssertEqual(sut.blocks.last, .agentText(id: "a", text: "Partial and the rest", isStreaming: false))
    }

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

private final class A2AResumeRepository: A2ARepository {
    private let subscribed = LockedBox<[String]>([])
    var subscribedTaskIDs: [String] { subscribed.withValue { $0 } }
    private let events: [A2ATurnEvent]

    init(events: [A2ATurnEvent]) {
        self.events = events
    }

    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        subscribed.withValue { $0.append(id) }
        let events = events
        return A2ATurnStream { continuation in
            for event in events { continuation.yield(event) }
        }
    }

    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult { throw StubError() }
    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream { throw StubError() }
    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream { throw StubError() }
    func getTask(id: String, historyLength: Int?) async throws -> A2ATask { throw StubError() }
    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] { throw StubError() }
    func cancelTask(id: String) async throws -> A2ATask { throw StubError() }
}

private struct StubError: Error {}
