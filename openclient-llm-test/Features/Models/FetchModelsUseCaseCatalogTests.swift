//
//  FetchModelsUseCaseCatalogTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Covers what the screens share: one catalog and one request for each server and authorization scope.
@MainActor
final class FetchModelsUseCaseCatalogTests: XCTestCase {
    // MARK: - Properties

    private var repository: GatedModelsRepository!
    private var settings: MockSettingsManager!
    private var catalog: ModelCatalogStore!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = GatedModelsRepository()
        settings = MockSettingsManager()
        settings.serverBaseURL = "https://first.test"
        catalog = ModelCatalogStore()
    }

    override func tearDown() async throws {
        await repository.openAllGates()
        repository = nil
        settings = nil
        catalog = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Sharing

    func test_execute_callersAtTheSameTime_shareOneRequest() async throws {
        // Given
        repository.modelsGate = TestAsyncGate()
        let first = Task { try await makeSUT().execute() }
        let second = Task { try await makeSUT().execute() }
        await waitUntil { self.repository.fetchModelsCount == 1 }
        await yieldRepeatedly()

        // When
        await repository.openAllGates()
        let results = try await [first.value, second.value]

        // Then
        XCTAssertEqual(results.map { $0.map(\.id) }, [["model"], ["model"]])
        XCTAssertEqual(repository.fetchModelsCount, 1)
        XCTAssertEqual(repository.fetchModelInfoCount, 1)
    }

    func test_execute_cancelledCaller_returnsAtOnceAndLeavesTheRequestToTheOthers() async throws {
        // Given
        repository.modelsGate = TestAsyncGate()
        let leaving = Task { try await makeSUT().execute() }
        await waitUntil { self.repository.fetchModelsCount == 1 }
        let staying = Task { try await makeSUT().execute() }
        await yieldRepeatedly()

        // When
        leaving.cancel()
        let left = await leaving.result

        // Then
        XCTAssertThrowsError(try left.get()) { XCTAssertTrue($0 is CancellationError) }
        await repository.openAllGates()
        let models = try await staying.value
        XCTAssertEqual(models.map(\.id), ["model"])
        XCTAssertEqual(repository.fetchModelsCount, 1)
        XCTAssertFalse(repository.wasCancelled)
    }

    func test_execute_modelsStillLoading_alreadyRequestedModelInfo() async throws {
        // Given
        repository.modelsGate = TestAsyncGate()

        // When
        let request = Task { try await makeSUT().execute() }
        await waitUntil { self.repository.fetchModelInfoCount == 1 }

        // Then
        await repository.openAllGates()
        _ = try await request.value
    }

    // MARK: - Tests — Last known catalog

    func test_lastKnownModels_afterAFetch_isSharedAndFollowsManualCapabilities() async throws {
        // Given
        XCTAssertNil(makeSUT().lastKnownModels)
        _ = try await makeSUT().execute()

        // When
        settings.setModelCapabilityOverride([.vision], for: "model", serverBaseURL: settings.serverBaseURL)

        // Then
        XCTAssertEqual(makeSUT().lastKnownModels?.map(\.id), ["model"])
        XCTAssertEqual(makeSUT().lastKnownModels?.first?.capabilities, [.vision])
    }

    func test_lastKnownModels_afterTheKeyChanged_isNotOffered() async throws {
        // Given
        _ = try await makeSUT().execute()

        // When
        settings.setAPIKey("another-key")

        // Then
        XCTAssertNil(makeSUT().lastKnownModels)
    }

    func test_execute_failure_keepsTheLastKnownCatalog() async throws {
        // Given
        _ = try await makeSUT().execute()
        repository.failure = APIError.serverUnreachable

        // When
        let result = await Task { try await makeSUT().execute() }.result

        // Then
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(makeSUT().lastKnownModels?.map(\.id), ["model"])
    }

    func test_execute_withoutAReadableScope_sharesAndKeepsNothing() async throws {
        // Given
        settings.mcpAuthorizationScope = ""

        // When
        let models = try await makeSUT().execute()

        // Then
        XCTAssertEqual(models.map(\.id), ["model"])
        XCTAssertNil(makeSUT().lastKnownModels)
    }

    // MARK: - Tests — Changed configuration

    func test_execute_serverChangedMeanwhile_dropsTheOldCatalogAndReadsTheNewOne() async throws {
        // Given
        let oldGate = TestAsyncGate()
        repository.modelsGate = oldGate
        repository.models = [LLMModel(id: "old")]
        let request = Task { try await makeSUT().execute() }
        await waitUntil { self.repository.fetchModelsCount == 1 }

        // When
        settings.setServerBaseURL("https://second.test")
        repository.modelsGate = nil
        repository.models = [LLMModel(id: "new")]
        let other = try await makeSUT().execute()
        await oldGate.open()
        let models = try await request.value

        // Then
        XCTAssertEqual(other.map(\.id), ["new"])
        XCTAssertEqual(models.map(\.id), ["new"])
        XCTAssertEqual(makeSUT().lastKnownModels?.map(\.id), ["new"])
    }

    // MARK: - Tests — Ollama

    func test_execute_ollamaLookup_reportsTheUsableCatalogBeforeIt() async throws {
        // Given
        repository.modelInfo = []
        repository.detailsGate = TestAsyncGate()
        var usable: [[LLMModel]] = []

        // When
        let request = Task { try await makeSUT().execute { usable.append($0) } }
        await waitUntil { !usable.isEmpty }

        // Then
        XCTAssertEqual(usable.map { $0.map(\.id) }, [["model"]])
        XCTAssertEqual(makeSUT().lastKnownModels?.first?.capabilities, [])
        await repository.openAllGates()
        let models = try await request.value
        XCTAssertEqual(models.first?.capabilities, [.vision])
        XCTAssertEqual(makeSUT().lastKnownModels?.first?.capabilities, [.vision])
        XCTAssertEqual(usable.count, 1)
    }

    func test_execute_ollamaLookupWithAKnownCatalog_doesNotReportTheUnfinishedOne() async throws {
        // Given
        repository.modelInfo = []
        _ = try await makeSUT().execute()
        var usable: [[LLMModel]] = []

        // When
        let models = try await makeSUT().execute { usable.append($0) }

        // Then
        XCTAssertTrue(usable.isEmpty)
        XCTAssertEqual(models.first?.capabilities, [.vision])
    }
}

// MARK: - Private

private extension FetchModelsUseCaseCatalogTests {
    func makeSUT() -> FetchModelsUseCase {
        FetchModelsUseCase(repository: repository, settingsManager: settings, catalog: catalog)
    }

    func waitUntil(
        _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }

    /// Gives a second request the chance to start, so its absence means something.
    func yieldRepeatedly() async {
        for _ in 0..<50 { await Task.yield() }
    }
}

/// Answers once its gates open, and counts how often it was asked.
@MainActor
private final class GatedModelsRepository: ModelsRepositoryProtocol {
    var models = [LLMModel(id: "model")]
    var modelInfo = [LLMModel(id: "model", capabilities: [.functionCalling])]
    var failure: Error?
    var modelsGate: TestAsyncGate?
    var detailsGate: TestAsyncGate?
    private(set) var fetchModelsCount = 0
    private(set) var fetchModelInfoCount = 0
    private(set) var wasCancelled = false

    func fetchModels() async throws -> [LLMModel] {
        fetchModelsCount += 1
        let answer = models
        await modelsGate?.wait()
        if Task.isCancelled { wasCancelled = true }
        if let failure { throw failure }
        return answer
    }

    func fetchModelInfo() async throws -> [LLMModel] {
        fetchModelInfoCount += 1
        return modelInfo
    }

    func fetchOllamaModelDetails(for modelId: String, rootURL: String) async -> OllamaShowResponse? {
        await detailsGate?.wait()
        return OllamaShowResponse(capabilities: ["vision"], details: nil)
    }

    func openAllGates() async {
        await modelsGate?.open()
        await detailsGate?.open()
    }
}
