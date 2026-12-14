//
//  ToolsViewModelTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 11/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ToolsViewModelTests: XCTestCase {
    func test_send_viewAppeared_loadsSavedToolPreferences() {
        // Given
        let settings = MockSettingsManager()
        settings.disabledBuiltInTools = [.saveMemory, .generateImage]
        let sut = ToolsViewModel(settingsManager: settings)

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.allCases).subtracting([.saveMemory, .generateImage]),
            toolPermissions: defaultPermissions
        )))
    }

    func test_send_toolToggled_persistsOnlySelectedToolAndUpdatesState() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(settingsManager: settings)
        sut.send(.viewAppeared)

        // When
        sut.send(.toolToggled(.deleteMemory, enabled: false))

        // Then
        XCTAssertEqual(settings.disabledBuiltInTools, [.deleteMemory])
        XCTAssertEqual(sut.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.allCases).subtracting([.deleteMemory]),
            toolPermissions: defaultPermissions
        )))
    }

    func test_send_reenableTool_restoresSavedPreference() {
        // Given
        let settings = MockSettingsManager()
        settings.disabledBuiltInTools = [.currentDatetime]
        let sut = ToolsViewModel(settingsManager: settings)
        sut.send(.viewAppeared)

        // When
        sut.send(.toolToggled(.currentDatetime, enabled: true))
        let reopened = ToolsViewModel(settingsManager: settings)
        reopened.send(.viewAppeared)

        // Then
        XCTAssertTrue(settings.disabledBuiltInTools.isEmpty)
        XCTAssertEqual(reopened.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.allCases),
            toolPermissions: defaultPermissions
        )))
    }

    func test_send_toolPermissionChanged_persistsPermissionAndUpdatesState() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(settingsManager: settings)
        sut.send(.viewAppeared)
        XCTAssertEqual(sut.state, .loaded(.init(enabledTools: Set(BuiltInTool.allCases), toolPermissions: defaultPermissions)))

        // When
        sut.send(.toolPermissionChanged(.webSearch, permission: .ask))
        let reopened = ToolsViewModel(settingsManager: settings)
        reopened.send(.viewAppeared)

        // Then
        XCTAssertEqual(settings.getBuiltInToolPermission(for: .webSearch), .ask)
        XCTAssertEqual(reopened.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.allCases),
            toolPermissions: defaultPermissions.merging([.webSearch: .ask]) { _, new in new }
        )))
    }

    func test_send_viewAppeared_lookupContactWithoutChanges_isEnabledAndAlwaysAllowed() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(settingsManager: settings)

        // When
        sut.send(.viewAppeared)

        // Then
        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded settings") }
        XCTAssertTrue(state.enabledTools.contains(.lookupContact))
        XCTAssertEqual(state.toolPermissions[.lookupContact], .alwaysAllow)
        XCTAssertEqual(settings.getBuiltInToolPermission(for: .lookupContact), .alwaysAllow)
    }

    func test_send_toolToggledDisablingLookupContact_persistsDisabledState() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(settingsManager: settings)
        sut.send(.viewAppeared)

        // When
        sut.send(.toolToggled(.lookupContact, enabled: false))
        let reopened = ToolsViewModel(settingsManager: settings)
        reopened.send(.viewAppeared)

        // Then
        XCTAssertEqual(settings.disabledBuiltInTools, [.lookupContact])
        XCTAssertEqual(reopened.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.allCases).subtracting([.lookupContact]),
            toolPermissions: defaultPermissions
        )))
    }
}

private extension ToolsViewModelTests {
    var defaultPermissions: [BuiltInTool: MCPToolPermission] {
        Dictionary(uniqueKeysWithValues: BuiltInTool.allCases.map { ($0, $0.defaultPermission) })
    }
}
