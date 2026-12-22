//
//  CustomizationGeneratorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Customization Generator Tests
//
// The generator behind every customization run: selection gating, the one non-streaming call
// through the chat repository, the timeout race, failure propagation and cancellation.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

@MainActor
final class CustomizationGeneratorTests: XCTestCase {
    // MARK: - Properties

    private var mockSettingsManager: MockSettingsManager!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        mockSettingsManager = MockSettingsManager()
    }

    override func tearDown() async throws {
        mockSettingsManager = nil
        try await super.tearDown()
    }

    // MARK: - Tests — selection gating

    func test_generateMetadata_noModelSelected_returnsNilWithoutCallingRepository() async throws {
        // Given
        let repository = MockChatRepository()
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)

        // When
        let metadata = try await sut.generateMetadata(
            targetContext: "gpt-5.2",
            existingTagNames: [],
            existingProjectNames: [],
            transcriptExcerpt: "Hello there"
        )

        // Then
        XCTAssertNil(metadata)
        XCTAssertEqual(repository.sendMessageCallCount, 0)
    }

    func test_generateStarterPool_noModelSelected_returnsNilWithoutCallingRepository() async throws {
        // Given
        let repository = MockChatRepository()
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)

        // When
        let pool = try await sut.generateStarterPool(agentContext: nil, recentConversationSummaries: [])

        // Then
        XCTAssertNil(pool)
        XCTAssertEqual(repository.sendMessageCallCount, 0)
    }

    // MARK: - Tests — the one-shot call

    func test_generateMetadata_modelSelected_sendsOneSystemAndUserMessage() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageResult = .success((#"{"title": "Trip", "tags": ["travel"], "project": null}"#, nil))
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)

        // When
        let metadata = try await sut.generateMetadata(
            targetContext: "gpt-5.2",
            existingTagNames: ["work"],
            existingProjectNames: ["Trips"],
            transcriptExcerpt: "Plan a trip to Japan"
        )

        // Then
        XCTAssertEqual(repository.sendMessageCallCount, 1)
        XCTAssertEqual(repository.lastSendMessageModel, "gpt-5.2")
        XCTAssertEqual(repository.lastSendMessageMessages.count, 2)
        XCTAssertEqual(repository.lastSendMessageMessages.first?.role, .system)
        XCTAssertEqual(repository.lastSendMessageMessages.last?.role, .user)
        XCTAssertEqual(
            repository.lastSendMessageMessages.last?.content.contains("Plan a trip to Japan"), true
        )
        XCTAssertEqual(repository.lastSendMessageParameters?.maxTokens, CustomizationPrompt.metadataMaxOutputTokens)
        XCTAssertEqual(metadata?.title, "Trip")
        XCTAssertEqual(metadata?.tags, ["travel"])
        XCTAssertNil(metadata?.project)
    }

    func test_generateStarterPool_modelSelected_capsOutputTokensAtPoolBound() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageResult = .success((#"{"starters": [{"icon": "lightbulb", "text": "Plan a trip"}]}"#, nil))
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)

        // When
        let pool = try await sut.generateStarterPool(
            agentContext: "A travel agent",
            recentConversationSummaries: ["Japan trip"]
        )

        // Then
        XCTAssertEqual(repository.sendMessageCallCount, 1)
        XCTAssertEqual(
            repository.lastSendMessageParameters?.maxTokens, CustomizationPrompt.starterPoolMaxOutputTokens
        )
        XCTAssertEqual(repository.lastSendMessageMessages.first?.role, .system)
        XCTAssertEqual(repository.lastSendMessageMessages.last?.role, .user)
        XCTAssertEqual(pool?.starters.count, 1)
        XCTAssertEqual(pool?.starters.first?.icon, "lightbulb")
    }

    func test_generateMetadata_oversizedTargetContext_boundsItToAgentCardBudget() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageResult = .success((#"{"title": "Trip"}"#, nil))
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)
        let budget = CustomizationPrompt.agentCardCharacterBudget

        // When
        _ = try await sut.generateMetadata(
            targetContext: String(repeating: "a", count: budget) + String(repeating: "z", count: 50),
            existingTagNames: [],
            existingProjectNames: [],
            transcriptExcerpt: "Plan a trip"
        )

        // Then
        let userPrompt = try XCTUnwrap(repository.lastSendMessageMessages.last?.content)
        XCTAssertTrue(userPrompt.contains(String(repeating: "a", count: budget)))
        XCTAssertFalse(userPrompt.contains("z"))
    }

    func test_generateStarterPool_oversizedAgentContext_boundsItToAgentCardBudget() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageResult = .success((#"{"starters": [{"icon": "map", "text": "Go"}]}"#, nil))
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)
        let budget = CustomizationPrompt.agentCardCharacterBudget

        // When
        _ = try await sut.generateStarterPool(
            agentContext: String(repeating: "a", count: budget) + String(repeating: "z", count: 50),
            recentConversationSummaries: []
        )

        // Then
        let userPrompt = try XCTUnwrap(repository.lastSendMessageMessages.last?.content)
        XCTAssertTrue(userPrompt.contains(String(repeating: "a", count: budget)))
        XCTAssertFalse(userPrompt.contains("z"))
    }

    // MARK: - Tests — timeout and failure

    func test_generateMetadata_repositoryDelaysPastTimeout_throwsTimedOut() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageDelay = .seconds(2)
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(
            repository: repository, settingsManager: mockSettingsManager, timeoutInterval: 0.2
        )

        // When / Then
        do {
            _ = try await sut.generateMetadata(
                targetContext: "gpt-5.2", existingTagNames: [], existingProjectNames: [],
                transcriptExcerpt: "Hello"
            )
            XCTFail("Expected timedOut")
        } catch CustomizationGeneratorError.timedOut {
            // Expected
        }
    }

    func test_generateMetadata_repositoryThrows_propagatesError() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageResult = .failure(APIError.serverUnreachable)
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)

        // When / Then
        do {
            _ = try await sut.generateMetadata(
                targetContext: "gpt-5.2", existingTagNames: [], existingProjectNames: [],
                transcriptExcerpt: "Hello"
            )
            XCTFail("Expected the repository error")
        } catch APIError.serverUnreachable {
            // Expected
        }
    }

    func test_generateMetadata_unparseableAnswer_returnsNil() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageResult = .success(("No JSON here at all", nil))
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(repository: repository, settingsManager: mockSettingsManager)

        // When
        let metadata = try await sut.generateMetadata(
            targetContext: "gpt-5.2", existingTagNames: [], existingProjectNames: [],
            transcriptExcerpt: "Hello"
        )

        // Then
        XCTAssertNil(metadata)
        XCTAssertEqual(repository.sendMessageCallCount, 1)
    }

    // MARK: - Tests — cancellation

    func test_generateMetadata_taskCancelled_throwsCancellationError() async throws {
        // Given
        let repository = MockChatRepository()
        repository.sendMessageDelay = .seconds(5)
        mockSettingsManager.selectedCustomizationModelId = "gpt-5.2"
        let sut = CustomizationGenerator(
            repository: repository, settingsManager: mockSettingsManager, timeoutInterval: 60
        )

        // When
        let task = Task<Void, Error> {
            _ = try await sut.generateMetadata(
                targetContext: "gpt-5.2", existingTagNames: [], existingProjectNames: [],
                transcriptExcerpt: "Hello"
            )
        }
        task.cancel()

        // Then
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected
        }
    }
}
