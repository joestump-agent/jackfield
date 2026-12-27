//
//  CustomizationStarterPoolMocks.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Customization Starter Pool Mocks
//
// Shared test doubles for CustomizationGenerator and CustomizationStarterPoolStore.
//
// @joestump 12/22/2026 - Added for issue #260 session starters caching.

final class MockCustomizationGenerator: CustomizationGeneratorProtocol, @unchecked Sendable {
    var generatedPool: CustomizationStarterPool?
    var shouldThrow: Error?
    var generateCallCount = 0
    var lastAgentContext: String?
    var lastRecentSummaries: [String] = []

    func generateMetadata(
        targetContext: String,
        existingTagNames: [String],
        existingProjectNames: [String],
        transcriptExcerpt: String
    ) async throws -> CustomizationMetadata? {
        nil
    }

    func generateStarterPool(
        agentContext: String?,
        recentConversationSummaries: [String]
    ) async throws -> CustomizationStarterPool? {
        generateCallCount += 1
        lastAgentContext = agentContext
        lastRecentSummaries = recentConversationSummaries
        if let shouldThrow { throw shouldThrow }
        return generatedPool
    }
}

final class MockCustomizationStarterPoolStore: CustomizationStarterPoolStoreProtocol, @unchecked Sendable {
    var mockedPool: CustomizationStarterPoolRecord?
    var saveCallCount = 0

    func pool(for context: CustomizationStarterContext) -> CustomizationStarterPoolRecord? {
        mockedPool
    }

    func allPools() -> [CustomizationStarterPoolRecord] {
        mockedPool.map { [$0] } ?? []
    }

    func savePool(
        for context: CustomizationStarterContext,
        starters: [CustomizationStarter],
        generatedAt: Date
    ) throws {
        saveCallCount += 1
        mockedPool = CustomizationStarterPoolRecord(
            context: context,
            generatedAt: generatedAt,
            starters: starters
        )
    }

    func removePool(for context: CustomizationStarterContext) throws {
        mockedPool = nil
    }

    func removeAllPools() throws {
        mockedPool = nil
    }
}

final class MockKagentSessionRepository: KagentRepository, @unchecked Sendable {
    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] { [] }

    func streamTurn(
        sessionID: String,
        agentID: String,
        text: String,
        messageID: String
    ) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }

    func answerQuestion(
        sessionID: String,
        agentID: String,
        request: KagentQuestionRequest,
        answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        .cancelled
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        KagentTranscript(entries: [], lastActivityAt: nil)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        nil
    }

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        []
    }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: "sess-new",
            agentID: agentID,
            name: name,
            state: .ready,
            updatedAt: nil,
            failureMessage: nil
        )
    }

    func getSession(id: String) async throws -> KagentSessionSummary {
        KagentSessionSummary(
            id: id,
            agentID: "kagent/coder",
            name: "Coder",
            state: .ready,
            updatedAt: nil,
            failureMessage: nil
        )
    }

    func subscribeToTurn(
        sessionID: String,
        agentID: String,
        taskID: String
    ) async throws -> KagentTurnStream {
        KagentTurnStream { _ in }
    }
}
