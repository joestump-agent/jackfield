//
//  CustomizationStarterPoolStoreTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Customization Starter Pool Store Tests
//
// Thread-safe local persistence and in-memory cache tests: validation, deduplication,
// icon fallback to sparkles, dropping pools with <4 candidates, and JSON file round-tripping.
//
// @joestump 12/22/2026 - Added for issue #260 session starters caching.

@MainActor
final class CustomizationStarterPoolStoreTests: XCTestCase {
    // MARK: - Properties

    private var tempDirectory: URL!
    private var sut: CustomizationStarterPoolStore!

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StarterPoolStoreTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        sut = CustomizationStarterPoolStore(baseDirectory: tempDirectory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        sut = nil
        super.tearDown()
    }

    // MARK: - Tests

    func test_contextKey_roundTrip_modelAndAgent() {
        // Given
        let modelContext = CustomizationStarterContext.model
        let agentContext = CustomizationStarterContext.agent(id: "agent-42")

        // When
        let modelKey = modelContext.key
        let agentKey = agentContext.key
        let parsedModel = CustomizationStarterContext(key: modelKey)
        let parsedAgent = CustomizationStarterContext(key: agentKey)

        // Then
        XCTAssertEqual(modelKey, "model")
        XCTAssertEqual(agentKey, "agent:agent-42")
        XCTAssertEqual(parsedModel, .model)
        XCTAssertEqual(parsedAgent, .agent(id: "agent-42"))
    }

    func test_savePool_validStarters_persistsAndLoadsRoundTrip() throws {
        // Given
        let starters = [
            CustomizationStarter(icon: "lightbulb", text: "Explain quantum computing"),
            CustomizationStarter(icon: "pencil.and.outline", text: "Draft an email to the team"),
            CustomizationStarter(icon: "globe", text: "Plan a trip to Japan"),
            CustomizationStarter(icon: "book", text: "Summarize this article")
        ]
        let generatedAt = Date(timeIntervalSince1970: 1_700_000_000)

        // When
        try sut.savePool(for: .model, starters: starters, generatedAt: generatedAt)

        // Then
        let pool = sut.pool(for: .model)
        XCTAssertNotNil(pool)
        XCTAssertEqual(pool?.starters.count, 4)
        XCTAssertEqual(pool?.generatedAt, generatedAt)
        XCTAssertEqual(pool?.context, .model)

        // And persistent across instances
        let secondStore = CustomizationStarterPoolStore(baseDirectory: tempDirectory)
        let reloaded = secondStore.pool(for: .model)
        XCTAssertEqual(reloaded?.starters, starters)
        XCTAssertEqual(reloaded?.generatedAt, generatedAt)
    }

    func test_savePool_deduplicatesAndFallsBackUnknownIcons() throws {
        // Given
        let starters = [
            CustomizationStarter(icon: "lightbulb", text: "Unique starter 1"),
            CustomizationStarter(icon: "unknown-icon-name", text: "Unique starter 2"),
            CustomizationStarter(icon: "pencil", text: "unique starter 1"), // Duplicate lowercased
            CustomizationStarter(icon: "globe", text: "Unique starter 3"),
            CustomizationStarter(icon: "book", text: "Unique starter 4")
        ]
        let generatedAt = Date()

        // When
        try sut.savePool(for: .model, starters: starters, generatedAt: generatedAt)

        // Then
        let pool = sut.pool(for: .model)
        XCTAssertNotNil(pool)
        XCTAssertEqual(pool?.starters.count, 4)
        XCTAssertEqual(pool?.starters[1].icon, CustomizationPrompt.defaultStarterIcon)
        XCTAssertEqual(pool?.starters[1].icon, "sparkles")
    }

    func test_savePool_fewerThanFourUsable_dropsPool() throws {
        // Given
        let starters = [
            CustomizationStarter(icon: "lightbulb", text: "Starter 1"),
            CustomizationStarter(icon: "pencil", text: "Starter 2"),
            CustomizationStarter(
                icon: "globe",
                text: String(repeating: "Too long text ", count: 10)
            ) // Exceeds character limit
        ]

        // When
        try sut.savePool(for: .model, starters: starters, generatedAt: Date())

        // Then
        XCTAssertNil(sut.pool(for: .model))
    }

    func test_removePool_removesSpecificContextOnly() throws {
        // Given
        let starters = [
            CustomizationStarter(icon: "lightbulb", text: "Starter 1"),
            CustomizationStarter(icon: "pencil", text: "Starter 2"),
            CustomizationStarter(icon: "globe", text: "Starter 3"),
            CustomizationStarter(icon: "book", text: "Starter 4")
        ]
        try sut.savePool(for: .model, starters: starters, generatedAt: Date())
        try sut.savePool(for: .agent(id: "agent-1"), starters: starters, generatedAt: Date())

        // When
        try sut.removePool(for: .model)

        // Then
        XCTAssertNil(sut.pool(for: .model))
        XCTAssertNotNil(sut.pool(for: .agent(id: "agent-1")))
    }

    func test_removeAllPools_clearsAllAndRemovesFile() throws {
        // Given
        let starters = [
            CustomizationStarter(icon: "lightbulb", text: "Starter 1"),
            CustomizationStarter(icon: "pencil", text: "Starter 2"),
            CustomizationStarter(icon: "globe", text: "Starter 3"),
            CustomizationStarter(icon: "book", text: "Starter 4")
        ]
        try sut.savePool(for: .model, starters: starters, generatedAt: Date())

        // When
        try sut.removeAllPools()

        // Then
        XCTAssertTrue(sut.allPools().isEmpty)
        let fileURL = tempDirectory.appendingPathComponent(CustomizationStarterPoolRecord.fileName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func test_agentCardContext_formatsAndTruncatesWithinBudget() {
        // Given
        let longDesc = String(repeating: "Detailed description of research assistant capabilities. ", count: 20)
        let record = A2AAgentRecord(
            id: "agent-1",
            cardURL: "https://example.com/card",
            endpointURL: "https://example.com/api",
            tenant: "tenant",
            name: "Research Agent",
            description: longDesc,
            skills: [
                A2AAgentSkillRecord(
                    id: "skill-1",
                    name: "Search",
                    description: "Searches arXiv database",
                    tags: []
                )
            ],
            authentication: .none
        )

        // When
        let context = CustomizationPrompt.agentCardContext(from: record)

        // Then
        XCTAssertTrue(context.contains("Name: Research Agent"))
        XCTAssertTrue(context.contains("Search: Searches arXiv database"))
        XCTAssertLessThanOrEqual(context.count, CustomizationPrompt.agentCardCharacterBudget)
    }
}
