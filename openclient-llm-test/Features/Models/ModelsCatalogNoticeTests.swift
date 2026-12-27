//
//  ModelsCatalogNoticeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ModelsCatalogNoticeTests: XCTestCase {
    // MARK: - Tests

    func test_notice_loadedFailure_takesPrecedenceOverTheOtherStates() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(
            errorMessage: "Could not load server models.",
            isServerConfigured: false
        )

        // Then
        XCTAssertEqual(ModelsCatalogNotice.notice(for: loadedState), .failed("Could not load server models."))
    }

    func test_notice_noServerConfigured_saysToAddAServer() {
        // When
        let notice = ModelsCatalogNotice.notice(for: .init(isServerConfigured: false))

        // Then
        XCTAssertEqual(notice, .serverNotConfigured)
    }

    func test_notice_noServerModels_saysTheServerReturnedNone() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(models: [LLMModel.appleSpeechRecognition])

        // Then
        XCTAssertEqual(ModelsCatalogNotice.notice(for: loadedState), .noModelsReturned)
    }

    func test_notice_refreshingAfterTheServerReturnedNone_showsNothing() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(isRefreshing: true)

        // Then
        XCTAssertNil(ModelsCatalogNotice.notice(for: loadedState))
    }

    func test_notice_withServerModels_showsNothing() {
        // Given
        let loadedState = ModelsViewModel.LoadedState(models: [LLMModel(id: "gpt-5.2")])

        // Then
        XCTAssertNil(ModelsCatalogNotice.notice(for: loadedState))
    }
}
