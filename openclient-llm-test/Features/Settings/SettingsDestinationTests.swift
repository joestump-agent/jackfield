//
//  SettingsDestinationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsDestinationTests: XCTestCase {
    // MARK: - Tests

    func test_rootGroups_noAppIcon_listsTheRowsInTheirGroups() {
        // When
        let groups = SettingsDestination.rootGroups

        // Then
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0], [.server, .cloudSync])
        XCTAssertEqual(groups[1], [.models, .agents, .personalization, .tools, .skills])
#if DEBUG
        XCTAssertEqual(groups[2], [.general, .supportAbout, .a2uiSamples])
#else
        XCTAssertEqual(groups[2], [.general, .supportAbout])
#endif
    }

    func test_rootGroups_everyDestinationIsPushedFromARootRowOrAPage() {
        // Given
        let rootRows = SettingsDestination.rootGroups.flatMap { $0 }
        let pushedRows: [SettingsDestination] = SettingsToolsRow.allCases.compactMap {
            switch $0 {
            case .webSearch: .webSearch
            case .mcpServers: .mcpServers
            case .builtIn: nil
            }
        } + SettingsModelsRow.allCases.map(\.destination)
        // Personalization pushes the Customization picker.
        let personalizationPushedRows: [SettingsDestination] = [.modelsCustomization]

        // Then
        XCTAssertEqual(Set(rootRows).count, rootRows.count)
        XCTAssertEqual(
            Set(rootRows).union(pushedRows).union(personalizationPushedRows),
            Set(SettingsDestination.allCases)
        )
    }

    func test_isModelsPage_isTrueForModelsAndItsThreePages() {
        // Then
        XCTAssertEqual(
            SettingsDestination.allCases.filter(\.isModelsPage),
            [.models, .modelsChat, .modelsImages, .modelsSpeech]
        )
    }

    func test_modelsRows_pushChatImagesSpeechInOrder() {
        // Then
        XCTAssertEqual(
            SettingsModelsRow.allCases.map(\.destination),
            [.modelsChat, .modelsImages, .modelsSpeech]
        )
    }

    func test_modelsCustomization_keepsTheRowLabelPersonalizationShows() {
        // Then
        XCTAssertEqual(SettingsDestination.modelsCustomization.title, String(localized: "Customization"))
        XCTAssertEqual(SettingsDestination.modelsCustomization.systemImage, "wand.and.stars")
    }
}
