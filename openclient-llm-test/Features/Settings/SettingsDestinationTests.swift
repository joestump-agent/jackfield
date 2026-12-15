//
//  SettingsDestinationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsDestinationTests: XCTestCase {
    // MARK: - Tests

    func test_rootGroups_noAppIcon_listsTheEightRowsInTheirGroups() {
        // When
        let groups = SettingsDestination.rootGroups

        // Then
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0], [.server, .cloudSync])
        XCTAssertEqual(groups[1], [.agents, .personalization, .tools, .skills])
        XCTAssertEqual(groups[2], [.general, .supportAbout])
    }

    func test_rootGroups_everyDestinationIsPushedFromARootRowOrTheToolsPage() {
        // Given
        let rootRows = SettingsDestination.rootGroups.flatMap { $0 }
        let toolsRows: [SettingsDestination] = SettingsToolsRow.allCases.compactMap {
            switch $0 {
            case .webSearch: .webSearch
            case .mcpServers: .mcpServers
            case .builtIn: nil
            }
        }

        // Then
        XCTAssertEqual(Set(rootRows).count, rootRows.count)
        XCTAssertEqual(Set(rootRows).union(toolsRows), Set(SettingsDestination.allCases))
    }
}
