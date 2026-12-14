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
        XCTAssertTrue(loadedState.memoryCloudErrorMessage?.contains("1.83.10") == true)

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

    func test_memoryCloudNamespaceChanged_persistsNamespaceThroughSettingsManager() async {
        // Given
        let api = MockAPIClient()
        api.requestResult = LiteLLMMemoryListResponse(memories: [], total: 0)
        let harness = makeMemoryCloudHarness(api: api)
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

    private struct MemoryCloudTestHarness {
        let viewModel: SettingsViewModel
        let documentsURL: URL
        let suiteName: String

        func cleanup() {
            try? FileManager.default.removeItem(at: documentsURL)
        }
    }

    private func makeMemoryCloudHarness(api: MockAPIClient) -> MemoryCloudTestHarness {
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
            appIconManager: mockAppIconManager,
            remoteConfigManager: mockRemoteConfigManager,
            isTipJarAvailable: true
        )
        return MemoryCloudTestHarness(viewModel: viewModel, documentsURL: documentsURL, suiteName: suiteName)
    }
}
