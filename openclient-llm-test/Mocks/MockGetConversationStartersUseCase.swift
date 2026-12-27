//
//  MockGetConversationStartersUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: calls and results are confined to the serialized @MainActor test that owns this double.
final class MockGetConversationStartersUseCase: GetConversationStartersUseCaseProtocol, @unchecked Sendable {
    // MARK: - Properties

    var starters: [ConversationStarter] = [
        ConversationStarter(icon: "lightbulb", text: "Starter 1"),
        ConversationStarter(icon: "pencil", text: "Starter 2"),
        ConversationStarter(icon: "globe", text: "Starter 3"),
        ConversationStarter(icon: "book", text: "Starter 4"),
    ]
    var regenerateCallCount = 0
    var regenerateResult: [ConversationStarter]?
    var regenerateError: Error?
    /// What an automatic regeneration hands back, `nil` for no replacements.
    var regeneratedStarters: [ConversationStarter]?
    /// A deterministic gate for tests that trigger twice while generation is under way.
    var regenerationGate: TestAsyncGate?
    private(set) var regenerateIfNeededCallCount = 0
    private(set) var lastRegenerationContext: CustomizationStarterContext?
    var staleOrMissing = true

    // MARK: - GetConversationStartersUseCaseProtocol

    func execute(count: Int) -> [ConversationStarter] {
        Array(starters.prefix(count))
    }

    func isStaleOrMissing(context: CustomizationStarterContext) -> Bool {
        staleOrMissing
    }

    func regenerate(context: CustomizationStarterContext) async throws -> [ConversationStarter]? {
        regenerateCallCount += 1
        lastRegenerationContext = context
        if let regenerateError { throw regenerateError }
        await regenerationGate?.wait()
        return regenerateResult
    }

    func regenerateIfNeeded(context: CustomizationStarterContext) async throws -> [ConversationStarter]? {
        regenerateIfNeededCallCount += 1
        lastRegenerationContext = context
        if let regenerateError { throw regenerateError }
        await regenerationGate?.wait()
        return regeneratedStarters
    }
}
