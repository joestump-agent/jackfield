//
//  ModelsViewModelCustomizationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Models View Model Customization Tests
//
// The customization selection seam in the Models view model: persistence on selection, seeding
// from settings on load, clearing to None and rejection of models that cannot run chat calls.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

@MainActor
final class ModelsViewModelCustomizationTests: XCTestCase {
    // MARK: - Properties

    private var sut: ModelsViewModel!
    private var mockFetchModels: MockFetchModelsUseCase!
    private var mockSettings: MockSettingsManager!
    private let chatModel = LLMModel(id: "chat-model")
    private let imageModel = LLMModel(id: "image-model", mode: .imageGeneration)
    private let realtimeModel = LLMModel(id: "realtime-model", mode: .realtime)

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()

        mockFetchModels = MockFetchModelsUseCase()
        mockFetchModels.result = .success([chatModel, imageModel, realtimeModel])
        mockSettings = MockSettingsManager()
        sut = ModelsViewModel(
            state: .loaded(.init(models: [chatModel, imageModel, realtimeModel])),
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettings
        )
    }

    override func tearDown() async throws {
        sut = nil
        mockFetchModels = nil
        mockSettings = nil

        try await super.tearDown()
    }

    // MARK: - Tests

    func test_send_customizationModelSelected_persistsSelection() {
        // When
        sut.send(.customizationModelSelected(chatModel.id))

        // Then
        XCTAssertEqual(loadedState?.selectedCustomizationModelId, chatModel.id)
        XCTAssertEqual(mockSettings.selectedCustomizationModelId, chatModel.id)
    }

    func test_send_customizationModelSelected_imageGenerationModel_rejectsSelection() {
        // When
        sut.send(.customizationModelSelected(imageModel.id))

        // Then
        XCTAssertNil(loadedState?.selectedCustomizationModelId)
        XCTAssertNil(mockSettings.selectedCustomizationModelId)
    }

    func test_send_customizationModelSelected_nonChatModel_rejectsSelection() {
        // When
        sut.send(.customizationModelSelected(realtimeModel.id))

        // Then
        XCTAssertNil(loadedState?.selectedCustomizationModelId)
        XCTAssertNil(mockSettings.selectedCustomizationModelId)
    }

    func test_send_customizationModelSelected_modelMissingFromCatalog_rejectsSelection() {
        // When
        sut.send(.customizationModelSelected("missing-model"))

        // Then
        XCTAssertNil(loadedState?.selectedCustomizationModelId)
        XCTAssertNil(mockSettings.selectedCustomizationModelId)
    }

    func test_send_customizationModelSelected_nil_clearsSelectionAndTurnsCustomizationOff() {
        // Given
        sut.send(.customizationModelSelected(chatModel.id))

        // When
        sut.send(.customizationModelSelected(nil))

        // Then
        XCTAssertNil(loadedState?.selectedCustomizationModelId)
        XCTAssertNil(mockSettings.selectedCustomizationModelId)
    }

    func test_refreshAsync_savedCustomizationSelection_seedsLoadedState() async {
        // Given
        mockSettings.selectedCustomizationModelId = chatModel.id
        sut = ModelsViewModel(fetchModelsUseCase: mockFetchModels, settingsManager: mockSettings)

        // When
        await sut.refreshAsync()

        // Then
        XCTAssertEqual(loadedState?.selectedCustomizationModelId, chatModel.id)
    }

    func test_send_viewAppeared_loadsCatalogAndSeedsSavedCustomizationSelection() async {
        // Given
        mockSettings.selectedCustomizationModelId = chatModel.id
        sut = ModelsViewModel(fetchModelsUseCase: mockFetchModels, settingsManager: mockSettings)

        // When
        sut.send(.viewAppeared)
        await sut.refreshAsync()

        // Then
        XCTAssertTrue(loadedState?.models.contains(chatModel) == true)
        XCTAssertEqual(loadedState?.selectedCustomizationModelId, chatModel.id)
    }

    func test_refreshAsync_unsavedCustomizationSelection_keepsCustomizationOff() async {
        // Given
        sut = ModelsViewModel(fetchModelsUseCase: mockFetchModels, settingsManager: mockSettings)

        // When
        await sut.refreshAsync()

        // Then
        XCTAssertNil(loadedState?.selectedCustomizationModelId)
        XCTAssertNil(mockSettings.selectedCustomizationModelId)
    }

    func test_deleteAll_clearsSavedCustomizationSelection() {
        // Given
        mockSettings.setSelectedCustomizationModelId(chatModel.id)

        // When
        mockSettings.deleteAll()

        // Then
        XCTAssertNil(mockSettings.getSelectedCustomizationModelId())
    }

    private var loadedState: ModelsViewModel.LoadedState? {
        guard case .loaded(let state) = sut.state else { return nil }
        return state
    }
}
