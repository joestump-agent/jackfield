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
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.supportedCases).subtracting([.saveMemory, .generateImage]),
            toolPermissions: defaultPermissions
        )))
    }

    func test_send_toolToggled_persistsOnlySelectedToolAndUpdatesState() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )
        sut.send(.viewAppeared)

        // When
        sut.send(.toolToggled(.deleteMemory, enabled: false))

        // Then
        XCTAssertEqual(settings.disabledBuiltInTools, [.deleteMemory])
        XCTAssertEqual(sut.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.supportedCases).subtracting([.deleteMemory]),
            toolPermissions: defaultPermissions
        )))
    }

    func test_send_reenableTool_restoresSavedPreference() {
        // Given
        let settings = MockSettingsManager()
        settings.disabledBuiltInTools = [.currentDatetime]
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )
        sut.send(.viewAppeared)

        // When
        sut.send(.toolToggled(.currentDatetime, enabled: true))
        let reopened = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )
        reopened.send(.viewAppeared)

        // Then
        XCTAssertTrue(settings.disabledBuiltInTools.isEmpty)
        XCTAssertEqual(reopened.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.supportedCases),
            toolPermissions: defaultPermissions
        )))
    }

    func test_send_viewAppeared_withSavedCodingFolder_exposesItsPath() {
        // Given
        let settings = MockSettingsManager()
        settings.desktopCodingWorkspacePath = "/Users/example/Projects"
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )

        // When
        sut.send(.viewAppeared)

        // Then
        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertEqual(state.codingWorkspacePath, "/Users/example/Projects")
        XCTAssertEqual(state.isCodingToolsSupported, DesktopCodingTools.isSupported)
    }

    func test_send_codingFolderSelected_persistsFolderPath() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )
        sut.send(.viewAppeared)

        // When
        sut.send(.codingFolderSelected(URL(fileURLWithPath: "/Users/example/Projects", isDirectory: true)))

        // Then
        XCTAssertEqual(settings.desktopCodingWorkspacePath, "/Users/example/Projects")
        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertEqual(state.codingWorkspacePath, "/Users/example/Projects")
    }

    func test_send_codingFolderCleared_removesFolderPath() {
        // Given
        let settings = MockSettingsManager()
        settings.desktopCodingWorkspacePath = "/Users/example/Projects"
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )
        sut.send(.viewAppeared)

        // When
        sut.send(.codingFolderSelected(nil))

        // Then
        XCTAssertNil(settings.desktopCodingWorkspacePath)
        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertNil(state.codingWorkspacePath)
    }

    func test_send_toolPermissionChanged_persistsPermissionAndUpdatesState() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )
        sut.send(.viewAppeared)
        XCTAssertEqual(sut.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.supportedCases), toolPermissions: defaultPermissions
        )))

        // When
        sut.send(.toolPermissionChanged(.webSearch, permission: .ask))
        let reopened = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: makeRemindersProvider()
        )
        reopened.send(.viewAppeared)

        // Then
        XCTAssertEqual(settings.getBuiltInToolPermission(for: .webSearch), .ask)
        XCTAssertEqual(reopened.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.supportedCases),
            toolPermissions: defaultPermissions.merging([.webSearch: .ask]) { _, new in new }
        )))
    }

    func test_send_viewAppeared_withEnabledRemindersAndUndecidedPermission_requestsAuthorization() async {
        // Given
        let scheduler = makeScheduler(.undecided)
        let requested = expectation(description: "Notification permission requested")
        scheduler.onRequestAuthorization = { requested.fulfill() }
        let sut = ToolsViewModel(
            settingsManager: MockSettingsManager(), reminderScheduler: scheduler,
            remindersProvider: makeRemindersProvider()
        )

        // When
        sut.send(.viewAppeared)

        // Then
        await fulfillment(of: [requested], timeout: 5)
        XCTAssertEqual(scheduler.requestAuthorizationCallCount, 1)
        XCTAssertEqual(sut.state, .loaded(.init(
            enabledTools: Set(BuiltInTool.supportedCases), toolPermissions: defaultPermissions
        )))
    }

    func test_send_viewAppeared_withRemindersDisabled_doesNotRequestAuthorization() {
        // Given
        let settings = MockSettingsManager()
        settings.setIsBuiltInToolEnabled(false, for: .setReminder)
        let scheduler = makeScheduler(.undecided)
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: scheduler, remindersProvider: makeRemindersProvider()
        )

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertNil(sut.notificationPermissionTask)
        XCTAssertEqual(scheduler.requestAuthorizationCallCount, 0)
    }

    func test_send_viewAppeared_withDecidedPermission_doesNotRequestAuthorization() async {
        // Given
        let scheduler = makeScheduler(.denied)
        let checked = expectation(description: "Notification permission read")
        scheduler.onAuthorizationStatus = { checked.fulfill() }
        let sut = ToolsViewModel(
            settingsManager: MockSettingsManager(), reminderScheduler: scheduler,
            remindersProvider: makeRemindersProvider()
        )

        // When
        sut.send(.viewAppeared)
        await fulfillment(of: [checked], timeout: 5)
        await sut.notificationPermissionTask?.value

        // Then
        XCTAssertEqual(scheduler.requestAuthorizationCallCount, 0)
        XCTAssertEqual(ReminderAuthorizationCache.latest, .denied)
        ReminderAuthorizationCache.update(.undecided)
    }

    func test_send_viewAppeared_withEnabledGetRemindersAndUndecidedPermission_requestsAuthorization() async {
        // Given
        let provider = makeRemindersProvider(.undecided)
        let requested = expectation(description: "Reminders permission requested")
        provider.onRequestAuthorization = { requested.fulfill() }
        let sut = ToolsViewModel(
            settingsManager: MockSettingsManager(), reminderScheduler: makeScheduler(), remindersProvider: provider
        )

        // When
        sut.send(.viewAppeared)

        // Then
        await fulfillment(of: [requested], timeout: 5)
        XCTAssertEqual(provider.requestAuthorizationCallCount, 1)
    }

    func test_send_viewAppeared_withGetRemindersDisabled_doesNotRequestAuthorization() {
        // Given
        let settings = MockSettingsManager()
        settings.setIsBuiltInToolEnabled(false, for: .getReminders)
        let provider = makeRemindersProvider(.undecided)
        let sut = ToolsViewModel(
            settingsManager: settings, reminderScheduler: makeScheduler(), remindersProvider: provider
        )

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertNil(sut.remindersPermissionTask)
        XCTAssertEqual(provider.requestAuthorizationCallCount, 0)
    }

    func test_send_viewAppeared_withDecidedRemindersPermission_doesNotRequestAuthorization() async {
        // Given
        let provider = makeRemindersProvider(.denied)
        let checked = expectation(description: "Reminders permission read")
        provider.onAuthorizationStatus = { checked.fulfill() }
        let sut = ToolsViewModel(
            settingsManager: MockSettingsManager(), reminderScheduler: makeScheduler(), remindersProvider: provider
        )

        // When
        sut.send(.viewAppeared)
        await fulfillment(of: [checked], timeout: 5)
        await sut.remindersPermissionTask?.value

        // Then
        XCTAssertEqual(provider.requestAuthorizationCallCount, 0)
    }
}

private extension ToolsViewModelTests {
    func makeScheduler(_ authorization: ReminderAuthorization = .granted) -> MockReminderScheduler {
        let scheduler = MockReminderScheduler()
        scheduler.authorization = authorization
        return scheduler
    }

    func makeRemindersProvider(_ authorization: ReminderAuthorization = .granted) -> MockRemindersProvider {
        let provider = MockRemindersProvider()
        provider.authorization = authorization
        return provider
    }

    var defaultPermissions: [BuiltInTool: MCPToolPermission] {
        Dictionary(uniqueKeysWithValues: BuiltInTool.supportedCases.map { ($0, $0.defaultPermission) })
    }
    func test_send_viewAppeared_lookupContactWithoutChanges_isEnabledAndAlwaysAllowed() {
        // Given
        let settings = MockSettingsManager()
        let sut = ToolsViewModel(settingsManager: settings)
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
            enabledTools: Set(BuiltInTool.supportedCases).subtracting([.lookupContact]),
            toolPermissions: defaultPermissions
        )))
    }
}
