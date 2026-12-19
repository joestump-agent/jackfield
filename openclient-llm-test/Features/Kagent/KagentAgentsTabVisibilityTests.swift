//
//  KagentAgentsTabVisibilityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class KagentAgentsTabVisibilityTests: XCTestCase {
    // MARK: - Tests

    func test_isShown_signedIn_offersTab() {
        XCTAssertTrue(KagentAgentsTabVisibility.isShown(isSignedIn: true))
    }

    func test_isShown_signedOut_hidesTab() {
        XCTAssertFalse(KagentAgentsTabVisibility.isShown(isSignedIn: false))
    }

    func test_symbol_isASFSymbol() {
        XCTAssertNotNil(UIImage(systemName: KagentAgentsTabVisibility.symbol))
    }

    func test_symbol_matchesSettingsAgentsIcon() {
        XCTAssertEqual(KagentAgentsTabVisibility.symbol, SettingsDestination.agents.systemImage)
    }

    func test_selection_agentsSelected_signedOut_fallsBackToFirstTab() {
        XCTAssertEqual(
            KagentAgentsTabVisibility.selection(selected: 2, agents: 2, fallback: 0, isSignedIn: false), 0
        )
    }

    func test_selection_agentsSelected_signedIn_keepsSelection() {
        XCTAssertEqual(
            KagentAgentsTabVisibility.selection(selected: 2, agents: 2, fallback: 0, isSignedIn: true), 2
        )
    }

    func test_selection_otherTabSelected_signedOut_keepsSelection() {
        XCTAssertEqual(
            KagentAgentsTabVisibility.selection(selected: 1, agents: 2, fallback: 0, isSignedIn: false), 1
        )
    }
}
