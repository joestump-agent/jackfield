//
//  ModelsRowStatusTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ModelsRowStatusTests: XCTestCase {
    // MARK: - Tests

    func test_chat_noSelectedModel_hasNoStatus() {
        // When
        let status = ModelsRowStatus.chat(loadedState: .init())

        // Then
        XCTAssertNil(status)
    }

    func test_chat_selectedModelInCatalog_showsItsDisplayName() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(
            models: [LLMModel(id: "gpt-5.2")],
            selectedModelId: "gpt-5.2"
        )

        // Then
        XCTAssertEqual(ModelsRowStatus.chat(loadedState: loadedState), "gpt-5.2")
    }

    func test_chat_selectedModelMissingFromCatalog_showsItsNameFromTheID() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(
            models: [LLMModel(id: "other")],
            selectedModelId: "gpt-5.2"
        )

        // Then
        XCTAssertEqual(ModelsRowStatus.chat(loadedState: loadedState), "gpt-5.2")
    }

    func test_images_nothingSelected_saysNone() {
        // When
        let status = ModelsRowStatus.images(loadedState: .init())

        // Then
        XCTAssertEqual(status, String(localized: "None"))
    }

    func test_images_bothSelected_namesGenerationThenVision() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(
            models: [
                LLMModel(id: "gpt-image-2", mode: .imageGeneration),
                LLMModel(id: "gpt-5.2", capabilities: [.vision])
            ],
            selectedVisionModelId: "gpt-5.2",
            selectedImageGenerationModelId: "gpt-image-2"
        )

        // Then
        XCTAssertEqual(ModelsRowStatus.images(loadedState: loadedState), "gpt-image-2, gpt-5.2")
    }

    func test_images_onlyVisionSelected_namesVision() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(selectedVisionModelId: "gpt-5.2")

        // Then
        XCTAssertEqual(ModelsRowStatus.images(loadedState: loadedState), "gpt-5.2")
    }

    func test_customization_noSelectedModel_saysNone() {
        // When
        let status = ModelsRowStatus.customization(loadedState: .init())

        // Then
        XCTAssertEqual(status, String(localized: "None"))
    }

    func test_customization_selectedModelInCatalog_showsItsDisplayName() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(
            models: [LLMModel(id: "gpt-5.2")],
            selectedCustomizationModelId: "gpt-5.2"
        )

        // Then
        XCTAssertEqual(ModelsRowStatus.customization(loadedState: loadedState), "gpt-5.2")
    }

    func test_customization_selectedModelMissingFromCatalog_showsItsNameFromTheID() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(
            models: [LLMModel(id: "other")],
            selectedCustomizationModelId: "gpt-5.2"
        )

        // Then
        XCTAssertEqual(ModelsRowStatus.customization(loadedState: loadedState), "gpt-5.2")
    }

    func test_personalizationRow_selectedCustomizationModel_showsItsDisplayName() {
        // Given
        let view = SettingsView(
            modelsViewModel: ModelsViewModel(
                state: .loaded(.init(models: [LLMModel(id: "gpt-5.2")], selectedCustomizationModelId: "gpt-5.2")),
                fetchModelsUseCase: MockFetchModelsUseCase(),
                settingsManager: MockSettingsManager()
            )
        )

        // Then
        XCTAssertEqual(view.customizationRowStatus, "gpt-5.2")
    }

    func test_personalizationRow_noCustomizationModel_saysNone() {
        // Given
        let view = SettingsView(
            modelsViewModel: ModelsViewModel(
                state: .loaded(.init()),
                fetchModelsUseCase: MockFetchModelsUseCase(),
                settingsManager: MockSettingsManager()
            )
        )

        // Then
        XCTAssertEqual(view.customizationRowStatus, String(localized: "None"))
    }

    func test_personalizationRow_catalogStillLoading_showsNoValue() {
        // Given
        let view = SettingsView()

        // Then
        XCTAssertNil(view.customizationRowStatus)
    }
}
