//
//  SettingsViewModelTests+AgentDebugDetails.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension SettingsViewModelTests {
    // MARK: - Tests — agentDebugDetailsToggled

    func test_send_agentDebugDetailsToggled_true_persistsAndUpdatesState() {
        // Given
        mockSettingsManager.showAgentDebugDetails = false
        sut.send(.viewAppeared)

        // When
        sut.send(.agentDebugDetailsToggled(true))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertTrue(loadedState.showAgentDebugDetails)
        XCTAssertTrue(mockSettingsManager.showAgentDebugDetails)
}

func test_send_viewAppeared_loadsHowagentdebugdetailsFromManager() {
    // Given
    mockSettingsManager.showAgentDebugDetails = true

    // When
    sut.send(.viewAppeared)

    // Then
    guard case .loaded(let loadedState) = sut.state else {
        XCTFail("Expected loaded state")
        return
    }
    XCTAssertTrue(loadedState.showAgentDebugDetails)
}
}
