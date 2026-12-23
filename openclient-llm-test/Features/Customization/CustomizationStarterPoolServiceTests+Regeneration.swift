//
//  CustomizationStarterPoolServiceTests+Regeneration.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Customization Starter Pool Service Tests - Regeneration
//
// Tests for pool regeneration triggers (missing, stale, forced), failed run handling,
// cancellation, and context-specific prompt summaries.
//
// @joestump 12/22/2026 - Added for issue #260 session starters caching.

extension CustomizationStarterPoolServiceTests {
    // MARK: - Regeneration Tests

    func test_regenerateIfNeeded_whenFresh_doesNotCallGenerator() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        try poolStore.savePool(for: .model, starters: makeValidStarters(count: 6), generatedAt: currentDate)
        currentDate = currentDate.addingTimeInterval(2 * 86_400)

        // When
        let result = try await sut.regenerateIfNeeded(for: .model)

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(generator.generateCallCount, 0)
    }

    func test_regenerateIfNeeded_whenMissing_generatesPool() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        generator.generatedPool = CustomizationStarterPool(starters: makeValidStarters(count: 12))

        // When
        let result = try await sut.regenerateIfNeeded(for: .model)

        // Then
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.count, 4)
        XCTAssertEqual(generator.generateCallCount, 1)
        XCTAssertNotNil(poolStore.pool(for: .model))
    }

    func test_regenerateIfNeeded_whenStale_replacesPoolWhole() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let oldStarters = [
            CustomizationStarter(icon: "lightbulb", text: "Old starter 1"),
            CustomizationStarter(icon: "pencil", text: "Old starter 2"),
            CustomizationStarter(icon: "globe", text: "Old starter 3"),
            CustomizationStarter(icon: "book", text: "Old starter 4")
        ]
        try poolStore.savePool(for: .model, starters: oldStarters, generatedAt: currentDate)
        currentDate = currentDate.addingTimeInterval(10 * 86_400)

        let newStarters = (1...12).map {
            CustomizationStarter(icon: "sparkles", text: "New starter \($0)")
        }
        generator.generatedPool = CustomizationStarterPool(starters: newStarters)

        // When
        let result = try await sut.regenerateIfNeeded(for: .model)

        // Then
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.count, 4)
        let updatedPool = poolStore.pool(for: .model)
        XCTAssertEqual(updatedPool?.generatedAt, currentDate)
        XCTAssertFalse(updatedPool?.starters.contains(where: { $0.text.hasPrefix("Old") }) ?? true)
    }

    func test_regenerateIfNeeded_whenExhausted_generatesPool() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let mockStore = MockCustomizationStarterPoolStore()
        mockStore.mockedPool = CustomizationStarterPoolRecord(
            context: .model,
            generatedAt: currentDate,
            starters: [CustomizationStarter(icon: "lightbulb", text: "Only one candidate")]
        )
        generator.generatedPool = CustomizationStarterPool(starters: makeValidStarters(count: 12))
        let dateBox = currentDateBox
        let service = CustomizationStarterPoolService(
            generator: generator,
            poolStore: mockStore,
            staticManager: staticManager,
            settingsManager: settingsManager,
            conversationRepository: conversationRepository,
            listAgents: { [] },
            now: { dateBox.withValue { $0 } }
        )

        // When
        let result = try await service.regenerateIfNeeded(for: .model)

        // Then
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.count, 4)
        XCTAssertEqual(generator.generateCallCount, 1)
        XCTAssertEqual(mockStore.saveCallCount, 1)
    }

    func test_regenerate_forced_regeneratesEvenWhenFresh() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        try poolStore.savePool(for: .model, starters: makeValidStarters(count: 6), generatedAt: currentDate)
        generator.generatedPool = CustomizationStarterPool(starters: makeValidStarters(count: 12))

        // When
        let result = try await sut.regenerate(for: .model, force: true)

        // Then
        XCTAssertNotNil(result)
        XCTAssertEqual(generator.generateCallCount, 1)
    }

    func test_regenerate_failedGeneratorRun_leavesPoolAndGeneratedAtUntouched() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let originalStarters = makeValidStarters(count: 6)
        let originalDate = currentDate
        try poolStore.savePool(for: .model, starters: originalStarters, generatedAt: originalDate)

        currentDate = currentDate.addingTimeInterval(8 * 86_400)
        generator.shouldThrow = NSError(domain: "test", code: -1)

        // When
        do {
            _ = try await sut.regenerate(for: .model, force: true)
            XCTFail("Expected error to be thrown")
        } catch {
            // Then
            let pool = poolStore.pool(for: .model)
            XCTAssertNotNil(pool)
            XCTAssertEqual(pool?.generatedAt, originalDate)
            XCTAssertEqual(pool?.starters, originalStarters)
        }
    }

    func test_regenerate_candidateGenerationStoredWithDedupeAndInvalidDropped() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        var candidates: [CustomizationStarter] = [
            CustomizationStarter(icon: "lightbulb", text: "Valid starter 1"),
            CustomizationStarter(icon: "unknown-icon-xyz", text: "Valid starter 2"),
            CustomizationStarter(icon: "pencil", text: "valid starter 1"),
            CustomizationStarter(icon: "globe", text: String(repeating: "Way too long starter ", count: 5))
        ]
        for index in 3...6 {
            candidates.append(CustomizationStarter(icon: "book", text: "Valid starter \(index)"))
        }
        generator.generatedPool = CustomizationStarterPool(starters: candidates)

        // When
        _ = try await sut.regenerate(for: .model, force: true)

        // Then
        let storedPool = poolStore.pool(for: .model)
        XCTAssertNotNil(storedPool)
        XCTAssertEqual(storedPool?.starters.count, 6)
        XCTAssertEqual(storedPool?.starters[1].icon, "sparkles")
    }

    func test_regenerate_agentContext_passesAgentCardAndRecentSummaries() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        generator.generatedPool = CustomizationStarterPool(starters: makeValidStarters(count: 12))

        let conversation = Conversation(
            id: UUID(),
            title: "Physics conversation",
            modelId: "gpt-4o",
            messages: [ChatMessage(role: .user, content: "Can you explain dark matter?")]
        )
        conversationRepository.conversations = [conversation]
        conversationRepository.agentBindings = [
            ConversationAgentBinding(conversationId: conversation.id, agentID: "agent-1")
        ]

        // When
        _ = try await sut.regenerate(for: .agent(id: "agent-1"), force: true)

        // Then
        XCTAssertEqual(generator.generateCallCount, 1)
        XCTAssertNotNil(generator.lastAgentContext)
        XCTAssertTrue(generator.lastAgentContext?.contains("Research Agent") ?? false)
        XCTAssertTrue(generator.lastAgentContext?.contains("Helps analyze scientific papers") ?? false)
        XCTAssertFalse(generator.lastRecentSummaries.isEmpty)
        XCTAssertTrue(generator.lastRecentSummaries[0].contains("Physics conversation"))
    }

    func test_regenerate_modelContext_passesModelSummariesWithoutAgentContext() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        generator.generatedPool = CustomizationStarterPool(starters: makeValidStarters(count: 12))

        let modelConversation = Conversation(
            id: UUID(),
            title: "Cooking pasta",
            modelId: "gpt-4o",
            messages: [ChatMessage(role: .user, content: "How to make carbonara?")]
        )
        conversationRepository.conversations = [modelConversation]

        // When
        _ = try await sut.regenerate(for: .model, force: true)

        // Then
        XCTAssertEqual(generator.generateCallCount, 1)
        XCTAssertNil(generator.lastAgentContext)
        XCTAssertFalse(generator.lastRecentSummaries.isEmpty)
        XCTAssertTrue(generator.lastRecentSummaries[0].contains("Cooking pasta"))
    }

    func test_regenerate_cancelledTask_throwsCancellationError() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        generator.shouldThrow = CancellationError()

        // When / Then
        do {
            _ = try await sut.regenerate(for: .model, force: true)
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Success
        } catch {
            XCTFail("Expected CancellationError but got \(error)")
        }
    }
}
