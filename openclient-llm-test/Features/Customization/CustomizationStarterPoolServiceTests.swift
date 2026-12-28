//
//  CustomizationStarterPoolServiceTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Customization Starter Pool Service Tests
//
// Unit tests for the cached per-context starter pool: synchronous four-starter random pick,
// static fallbacks, background regeneration on missing/stale/exhausted pools only, keeping
// pool on failure, context switching, deduplication and validation.
//
// @joestump 12/22/2026 - Added for issue #260 session starters caching.

@MainActor
final class CustomizationStarterPoolServiceTests: XCTestCase {
    // MARK: - Properties

    var tempDirectory: URL!
    var poolStore: CustomizationStarterPoolStore!
    var generator: MockCustomizationGenerator!
    var staticManager: MockConversationStartersManager!
    var settingsManager: MockSettingsManager!
    var conversationRepository: MockConversationRepository!
    var mockAgents: [A2AAgentRecord]!
    var currentDateBox = LockedBox(Date(timeIntervalSince1970: 1_700_000_000))
    var currentDate: Date {
        get { currentDateBox.withValue { $0 } }
        set { _ = currentDateBox.swap(with: newValue) }
    }
    var sut: CustomizationStarterPoolService!

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StarterPoolServiceTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        poolStore = CustomizationStarterPoolStore(baseDirectory: tempDirectory)
        generator = MockCustomizationGenerator()
        staticManager = MockConversationStartersManager()
        settingsManager = MockSettingsManager()
        conversationRepository = MockConversationRepository()
        currentDateBox = LockedBox(Date(timeIntervalSince1970: 1_700_000_000))
        let agents = [
            A2AAgentRecord(
                id: "agent-1",
                cardURL: "https://example.com/card",
                endpointURL: "https://example.com/api",
                tenant: "tenant",
                name: "Research Agent",
                description: "Helps analyze scientific papers",
                skills: [A2AAgentSkillRecord(id: "skill-1", name: "Search", description: "Searches arXiv", tags: [])],
                authentication: .none
            )
        ]
        mockAgents = agents

        let dateBox = currentDateBox
        sut = CustomizationStarterPoolService(
            generator: generator,
            poolStore: poolStore,
            staticManager: staticManager,
            settingsManager: settingsManager,
            conversationRepository: conversationRepository,
            listAgents: { agents },
            now: { dateBox.withValue { $0 } }
        )
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        sut = nil
        poolStore = nil
        generator = nil
        staticManager = nil
        settingsManager = nil
        conversationRepository = nil
        super.tearDown()
    }

    // MARK: - Helper

    func makeValidStarters(count: Int = 12) -> [CustomizationStarter] {
        (1...count).map { index in
            CustomizationStarter(icon: "lightbulb", text: "Starter prompt number \(index)")
        }
    }

    // MARK: - Fallback & Selection Tests

    func test_starters_noCustomizationModel_returnsEmpty() {
        // Given
        settingsManager.selectedCustomizationModelId = nil

        // When
        let starters = sut.starters(count: 4, for: .model)

        // Then
        XCTAssertTrue(starters.isEmpty)
        XCTAssertEqual(generator.generateCallCount, 0)
    }

    func test_starters_noPoolExists_returnsStaticFallbackWithoutModelCall() {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"

        // When
        let starters = sut.starters(count: 4, for: .model)

        // Then
        XCTAssertEqual(starters.count, 4)
        XCTAssertEqual(starters, staticManager.randomStarters(count: 4))
        XCTAssertEqual(generator.generateCallCount, 0)
    }

    func test_starters_poolExists_picksFourOfPoolWithoutModelCall() throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let candidates = makeValidStarters(count: 8)
        try poolStore.savePool(for: .model, starters: candidates, generatedAt: currentDate)

        // When
        let starters = sut.starters(count: 4, for: .model)

        // Then
        XCTAssertEqual(starters.count, 4)
        XCTAssertEqual(generator.generateCallCount, 0)
        let candidateTexts = Set(candidates.map(\.text))
        for starter in starters {
            XCTAssertTrue(candidateTexts.contains(starter.text))
        }
    }

    func test_starters_reshuffle_returnsFourWithoutModelCall() throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let candidates = makeValidStarters(count: 12)
        try poolStore.savePool(for: .model, starters: candidates, generatedAt: currentDate)

        // When
        let firstPick = sut.starters(count: 4, for: .model)
        let secondPick = sut.starters(count: 4, for: .model)

        // Then
        XCTAssertEqual(firstPick.count, 4)
        XCTAssertEqual(secondPick.count, 4)
        XCTAssertEqual(generator.generateCallCount, 0)
    }

    func test_starters_targetChange_showsContextSpecificPool() throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let modelStarters = [
            CustomizationStarter(icon: "lightbulb", text: "Model starter 1"),
            CustomizationStarter(icon: "pencil", text: "Model starter 2"),
            CustomizationStarter(icon: "globe", text: "Model starter 3"),
            CustomizationStarter(icon: "book", text: "Model starter 4")
        ]
        let agentStarters = [
            CustomizationStarter(icon: "gear", text: "Agent starter 1"),
            CustomizationStarter(icon: "magnifyingglass", text: "Agent starter 2"),
            CustomizationStarter(icon: "sparkles", text: "Agent starter 3"),
            CustomizationStarter(icon: "doc.text", text: "Agent starter 4")
        ]
        try poolStore.savePool(for: .model, starters: modelStarters, generatedAt: currentDate)
        try poolStore.savePool(for: .agent(id: "agent-1"), starters: agentStarters, generatedAt: currentDate)

        // When
        let pickedModel = sut.starters(count: 4, for: .model)
        let pickedAgent = sut.starters(count: 4, for: .agent(id: "agent-1"))

        // Then
        let modelTexts = Set(pickedModel.map(\.text))
        let agentTexts = Set(pickedAgent.map(\.text))
        XCTAssertTrue(modelTexts.isSubset(of: Set(modelStarters.map(\.text))))
        XCTAssertTrue(agentTexts.isSubset(of: Set(agentStarters.map(\.text))))
        XCTAssertTrue(modelTexts.isDisjoint(with: agentTexts))
    }

    func test_starters_exhaustedPool_returnsStaticFallback() {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let mockStore = MockCustomizationStarterPoolStore()
        mockStore.mockedPool = CustomizationStarterPoolRecord(
            context: .model,
            generatedAt: currentDate,
            starters: [CustomizationStarter(icon: "lightbulb", text: "Only one candidate")]
        )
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
        let starters = service.starters(count: 4, for: .model)

        // Then
        XCTAssertEqual(starters.count, 4)
        XCTAssertEqual(starters, staticManager.randomStarters(count: 4))
    }

    // MARK: - Staleness Tests

    func test_isStaleOrMissing_missingPool_returnsTrue() {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"

        // When / Then
        XCTAssertTrue(sut.isStaleOrMissing(for: .model))
    }

    func test_isStaleOrMissing_freshPool_returnsFalse() throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        try poolStore.savePool(for: .model, starters: makeValidStarters(count: 6), generatedAt: currentDate)

        // When (3 days later < 7 days)
        currentDate = currentDate.addingTimeInterval(3 * 86_400)

        // Then
        XCTAssertFalse(sut.isStaleOrMissing(for: .model))
    }

    func test_isStaleOrMissing_stalePool_returnsTrue() throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        try poolStore.savePool(for: .model, starters: makeValidStarters(count: 6), generatedAt: currentDate)

        // When (8 days later > 7 days)
        currentDate = currentDate.addingTimeInterval(8 * 86_400)

        // Then
        XCTAssertTrue(sut.isStaleOrMissing(for: .model))
    }

    func test_isStaleOrMissing_exhaustedPool_returnsTrue() {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-4o"
        let mockStore = MockCustomizationStarterPoolStore()
        mockStore.mockedPool = CustomizationStarterPoolRecord(
            context: .model,
            generatedAt: currentDate,
            starters: [CustomizationStarter(icon: "lightbulb", text: "Only one candidate")]
        )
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

        // When / Then
        XCTAssertTrue(service.isStaleOrMissing(for: .model))
    }

    // MARK: - Tap To Send Tests

    func test_tapToSend_modelTarget_suggestionTappedSendsPromptWithCurrentModel() async throws {
        // Given
        let mockFetchModels = MockFetchModelsUseCase()
        mockFetchModels.result = .success([LLMModel(id: "gpt-4")])
        let mockStreamMessage = MockStreamMessageUseCase()
        mockStreamMessage.chunks = [.token("Response")]
        let starterUseCase = GetConversationStartersUseCase(service: sut)

        let chatViewModel = ChatViewModel(
            fetchModelsUseCase: mockFetchModels,
            streamMessageUseCase: mockStreamMessage,
            getConversationStartersUseCase: starterUseCase
        )
        chatViewModel.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        chatViewModel.send(.suggestionTapped("Explain quantum computing"))
        try await Task.sleep(for: .milliseconds(200))

        // Then
        guard case .loaded(let loadedState) = chatViewModel.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertEqual(loadedState.messages.count, 2)
        XCTAssertEqual(loadedState.messages.first?.content, "Explain quantum computing")
        XCTAssertEqual(loadedState.messages.first?.role, ChatMessage.Role.user)
    }

    func test_tapToSend_agentTarget_draftAndSendTappedCreatesSessionOnFirstSend() async throws {
        // Given: the server names the new chat's context in the first frame of its first turn.
        let repo = ScriptedA2ARepository()
        repo.willNameContext("sess-new")
        repo.willStream(agentEvents: [.taskStarted(id: "task-1", contextID: ""), .finished(.completed)])
        let agent = A2AAgentSummary(
            id: "kagent/coder",
            namespace: "kagent",
            name: "coder",
            description: "Writes code",
            modelName: nil
        )
        let starterUseCase = GetConversationStartersUseCase(service: sut)
        let agentViewModel = A2ATurnEngine(
            agent: agent,
            session: nil,
            conversation: nil,
            a2aRepository: repo,
            getConversationStartersUseCase: starterUseCase
        )
        XCTAssertNil(agentViewModel.session)

        // When
        agentViewModel.send(.draftChanged("Plan a trip"))
        agentViewModel.send(.sendTapped)
        try await Task.sleep(for: .milliseconds(300))

        // Then
        XCTAssertNotNil(agentViewModel.session)
        XCTAssertFalse(agentViewModel.blocks.isEmpty)
        guard case .userMessage(_, let text, _) = agentViewModel.blocks.first else {
            return XCTFail("Expected user message")
        }
        XCTAssertEqual(text, "Plan a trip")
    }
}
