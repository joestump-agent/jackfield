//
//  SettingsViewModelTests+MemoryCloud.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
extension SettingsViewModelTests {
    func test_memoryCloudSyncToggled_enabling_persistsSettingAndResolvesAvailability() async {
        // Given
        let api = MockAPIClient()
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let harness = makeMemoryCloudHarness(api: api)
        harness.viewModel.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.isMemoryCloudSyncEnabled == false
        }

        // When
        harness.viewModel.send(.memoryCloudSyncToggled(true))

        // Then
        XCTAssertTrue(mockSettingsManager.memoryCloudSyncEnabled)
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.isMemoryCloudAvailable == true
        }
        await waitUntil { api.memoryListCallCount >= 1 }
        guard case .loaded(let loadedState) = harness.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertTrue(loadedState.isMemoryCloudSyncEnabled)
        XCTAssertNil(loadedState.memoryCloudErrorMessage)
        XCTAssertGreaterThanOrEqual(api.memoryListCallCount, 1)
        harness.cleanup()
    }

    func test_memoryCloudSyncToggled_serverWithoutMemoryAPI_reportsUpdateGuidance() async {
        // Given
        let api = MockAPIClient()
        api.requestError = APIError.httpError(statusCode: 404)
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let harness = makeMemoryCloudHarness(api: api)
        harness.viewModel.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.isMemoryCloudSyncEnabled == false
        }

        // When
        harness.viewModel.send(.memoryCloudSyncToggled(true))

        // Then
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.isMemoryCloudAvailable == false && state.memoryCloudErrorMessage != nil
        }
        guard case .loaded(let loadedState) = harness.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertTrue(loadedState.memoryCloudErrorMessage?.contains("1.83.14") == true)
        XCTAssertFalse(loadedState.isMemoryCloudSyncEnabled)
        XCTAssertFalse(mockSettingsManager.memoryCloudSyncEnabled)

        // When
        harness.viewModel.send(.memoryCloudSyncToggled(false))

        // Then
        guard case .loaded(let disabledState) = harness.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertFalse(disabledState.isMemoryCloudSyncEnabled)
        XCTAssertNil(disabledState.memoryCloudErrorMessage)
        XCTAssertFalse(mockSettingsManager.memoryCloudSyncEnabled)
        harness.cleanup()
    }

    func test_memoryCloudSyncToggled_refusedKey_turnsToggleOffAndNamesTheRoute() async {
        // Given
        let api = MockAPIClient()
        api.requestError = APIError.httpError(statusCode: 403)
        let harness = makeMemoryCloudHarness(api: api)
        harness.viewModel.send(.viewAppeared)
        await waitUntil {
            guard case .loaded = harness.viewModel.state else { return false }
            return true
        }

        // When
        harness.viewModel.send(.memoryCloudSyncToggled(true))

        // Then
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.memoryCloudErrorMessage != nil
        }
        guard case .loaded(let loadedState) = harness.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertFalse(loadedState.isMemoryCloudSyncEnabled)
        XCTAssertFalse(mockSettingsManager.memoryCloudSyncEnabled)
        XCTAssertEqual(loadedState.memoryCloudErrorMessage, MemoryCloudAccessError().localizedDescription)
        XCTAssertEqual(loadedState.memoryCloudRequiredRoute, "/v1/memory")

        // When
        api.requestError = nil
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        harness.viewModel.send(.memoryCloudSyncToggled(true))

        // Then
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.isMemoryCloudAvailable == true
        }
        guard case .loaded(let retriedState) = harness.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertTrue(retriedState.isMemoryCloudSyncEnabled)
        XCTAssertNil(retriedState.memoryCloudErrorMessage)
        XCTAssertNil(retriedState.memoryCloudRequiredRoute)
        harness.cleanup()
    }

    func test_loadSettings_withMemoryCloudEnabled_failedProbeKeepsSyncOn() async {
        // Given
        mockSettingsManager.memoryCloudSyncEnabled = true
        let api = MockAPIClient()
        api.requestError = APIError.serverUnreachable
        let harness = makeMemoryCloudHarness(api: api)

        // When
        harness.viewModel.send(.viewAppeared)

        // Then
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.memoryCloudErrorMessage != nil
        }
        guard case .loaded(let loadedState) = harness.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertTrue(loadedState.isMemoryCloudSyncEnabled)
        XCTAssertTrue(mockSettingsManager.memoryCloudSyncEnabled)
        XCTAssertNil(loadedState.memoryCloudRequiredRoute)
        harness.cleanup()
    }

    func test_memoryCloudNamespaceChanged_persistsNamespaceThroughSettingsManager() async {
        // Given
        let api = MockAPIClient()
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let harness = makeMemoryCloudHarness(api: api, namespace: "")
        harness.viewModel.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.memoryCloudNamespace.isEmpty
        }

        // When
        harness.viewModel.send(.memoryCloudNamespaceChanged("work"))

        // Then
        guard case .loaded(let loadedState) = harness.viewModel.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.memoryCloudNamespace, "work")
        XCTAssertEqual(mockSettingsManager.memoryCloudNamespace, "work")
        harness.cleanup()
    }

    func test_loadSettings_withMemoryCloudEnabled_probesAvailabilityOnLoad() async {
        // Given
        mockSettingsManager.memoryCloudSyncEnabled = true
        let api = MockAPIClient()
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let harness = makeMemoryCloudHarness(api: api)

        // When
        harness.viewModel.send(.viewAppeared)

        // Then
        await waitUntil {
            guard case .loaded(let state) = harness.viewModel.state else { return false }
            return state.isMemoryCloudAvailable == true
        }
        harness.cleanup()
    }

    func test_memoryCloudSyncToggled_withoutNamespace_staysOff() async {
        let harness = makeMemoryCloudHarness(api: MockAPIClient(), namespace: " ")
        harness.viewModel.send(.viewAppeared)

        harness.viewModel.send(.memoryCloudSyncToggled(true))

        XCTAssertFalse(mockSettingsManager.memoryCloudSyncEnabled)
        XCTAssertEqual(loadedMemoryCloudState(harness)?.isMemoryCloudSyncEnabled, false)
        XCTAssertEqual(loadedMemoryCloudState(harness)?.canToggleMemoryCloud, false)
        harness.cleanup()
    }

    func test_memoryCloudSyncToggled_storesTheNormalizedNamespace() async {
        let api = MockAPIClient()
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let harness = makeMemoryCloudHarness(api: api, namespace: " joe:work ")
        harness.viewModel.send(.viewAppeared)

        harness.viewModel.send(.memoryCloudSyncToggled(true))
        harness.viewModel.send(.memoryCloudNamespaceChanged("other"))

        XCTAssertEqual(mockSettingsManager.memoryCloudNamespace, "joe-work")
        XCTAssertEqual(loadedMemoryCloudState(harness)?.memoryCloudNamespace, "joe-work")
        harness.cleanup()
    }

    func test_loadSettings_syncOnWithoutNamespace_turnsSyncOff() async {
        mockSettingsManager.memoryCloudSyncEnabled = true
        let harness = makeMemoryCloudHarness(api: MockAPIClient(), namespace: "")

        harness.viewModel.send(.viewAppeared)

        XCTAssertFalse(mockSettingsManager.memoryCloudSyncEnabled)
        XCTAssertEqual(loadedMemoryCloudState(harness)?.isMemoryCloudSyncEnabled, false)
        harness.cleanup()
    }

    func test_loadSettings_emptyNamespace_suggestsTheLiteLLMUsername() async {
        let api = MockAPIClient()
        api.requestResult = LiteLLMUser(userId: "id", userAlias: "joe", userEmail: nil)
        mockSettingsManager.serverBaseURL = "https://example.com"
        let harness = makeMemoryCloudHarness(api: api, namespace: "")

        harness.viewModel.send(.viewAppeared)

        await waitUntil { self.loadedMemoryCloudState(harness)?.memoryCloudNamespace == "joe" }
        XCTAssertEqual(mockSettingsManager.memoryCloudNamespace, "joe")
        XCTAssertFalse(mockSettingsManager.memoryCloudSyncEnabled)
        harness.cleanup()
    }

    func test_saveSettings_afterServerSwitch_showsSyncTurnedOff() async {
        // Given
        mockSettingsManager.memoryCloudSyncEnabled = true
        let api = MockAPIClient()
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let harness = makeMemoryCloudHarness(api: api)
        harness.viewModel.send(.viewAppeared)

        // When: the stored configuration drops both values for another server.
        mockSettingsManager.memoryCloudSyncEnabled = false
        mockSettingsManager.memoryCloudNamespace = ""
        harness.viewModel.send(.saveTapped)

        // Then
        XCTAssertEqual(loadedMemoryCloudState(harness)?.isMemoryCloudSyncEnabled, false)
        XCTAssertNotNil(loadedMemoryCloudState(harness)?.memoryCloudNotice)
        harness.cleanup()
    }

    private func loadedMemoryCloudState(_ harness: MemoryCloudTestHarness) -> SettingsViewModel.LoadedState? {
        guard case .loaded(let state) = harness.viewModel.state else { return nil }
        return state
    }

    private struct MemoryCloudTestHarness {
        let viewModel: SettingsViewModel
        let documentsURL: URL
        let suiteName: String

        func cleanup() {
            try? FileManager.default.removeItem(at: documentsURL)
        }
    }

    private func makeMemoryCloudHarness(api: MockAPIClient, namespace: String = "home") -> MemoryCloudTestHarness {
        mockSettingsManager.memoryCloudNamespace = namespace
        let documentsURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
        let suiteName = "SettingsViewModelTestsMemoryCloud.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let memoryCloud = MemoryCloudSyncManager(settingsManager: mockSettingsManager, client: api)
        let memoryManager = MemoryManager(
            settingsManager: mockSettingsManager,
            cloudSyncManager: mockCloudSyncManager,
            memoryCloudSyncManager: memoryCloud,
            documentsURL: documentsURL,
            userDefaults: defaults
        )
        let viewModel = SettingsViewModel(
            saveServerConfigurationUseCase: mockSaveServerConfig,
            testServerConnectionUseCase: mockTestConnection,
            checkLiteLLMHealthUseCase: mockCheckLiteLLMHealth,
            fetchSearchToolsUseCase: mockFetchSearchTools,
            fetchMCPToolsUseCase: mockFetchMCPTools,
            fetchSkillsUseCase: mockFetchSkills,
            memoryCloudSyncManager: memoryCloud,
            memoryManager: memoryManager,
            settingsManager: mockSettingsManager,
            cloudSyncManager: mockCloudSyncManager,
            synchronizeAppDataUseCase: mockSynchronizeAppData,
            cloudSyncCoordinator: mockEnableCloudSync,
            userProfileManager: mockUserProfileManager,
            cloudSyncRuntimeStore: cloudSyncRuntimeStore,
            cloudAccountAssociation: mockCloudAccountAssociation,
            resetAppUseCase: mockResetUseCase,
            appIconManager: mockAppIconManager
        )
        return MemoryCloudTestHarness(viewModel: viewModel, documentsURL: documentsURL, suiteName: suiteName)
    }
}
