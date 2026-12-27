//
//  SettingsViewModel+Events.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 10/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension SettingsViewModel {
    // MARK: - Input

    func send(_ event: Event) {
        switch event {
        case .cloudSyncToggled, .cloudSyncConflictResolved, .cloudSyncConflictCancelled,
             .syncNowTapped, .cloudSyncRetryTapped, .cloudAccountReviewConfirmed,
             .cloudAccountReviewCancelled, .cloudAccountReviewDismissed:
            handleCloudSyncEvent(event)
        case .showTokenUsageToggled, .privacyScreenToggled, .agentDebugDetailsToggled:
            handlePreferenceToggleEvent(event)
        case .appIconSelected(let icon):
            changeAppIcon(to: icon)
        case .modelConfigurationChanged(let configuration):
            guard case .loaded(var loadedState) = state else { return }
            settingsManager.setGlobalChatModelConfiguration(configuration)
            loadedState.modelConfiguration = settingsManager.getGlobalChatModelConfiguration()
            state = .loaded(loadedState)
        case .webSearchToolNameChanged, .webSearchMaxResultsChanged, .fetchSearchToolsTapped,
             .fetchMCPToolsTapped, .mcpToolToggled, .mcpToolsToggled,
             .mcpToolPermissionChanged, .mcpToolsPermissionChanged,
             .fetchSkillsTapped, .skillToggled, .skillsToggled,
             .skillUploadRequested, .skillDeleteRequested,
             .fetchSkillHubTapped, .skillHubQueryChanged, .skillHubTagChanged,
             .skillHubSortChanged, .loadMoreSkillHubTapped,
             .skillHubSkillSelected, .skillHubDetailDismissed, .skillHubInstallRequested:
            handleServerDiscoveryEvent(event)
        case .memoryCloudSyncToggled, .memoryCloudNamespaceChanged:
            handleMemoryCloudEvent(event)
        case .speechServerURLChanged, .speechServerAPIKeyChanged, .speechServerTranscriptionModelChanged,
             .speechServerSpeechModelChanged, .speechServerVoiceChanged:
            handleSpeechServerEvent(event)
        case .personalMCPServerEditorOpened, .personalMCPServerEditorCancelled,
             .personalMCPServerDisplayNameChanged, .personalMCPServerURLChanged,
             .personalMCPServerTransportChanged, .personalMCPServerAuthTypeChanged,
             .personalMCPServerBearerTokenChanged, .personalMCPServerSaved,
             .personalMCPServerIconSourceChanged, .personalMCPServerIconNameChanged,
             .personalMCPServerDeleted, .personalMCPServerTestConnectionTapped,
             .personalMCPServerOAuthSignInTapped, .personalMCPServerOAuthSignOutTapped:
            handlePersonalMCPServerEvent(event)
        default:
            handleCoreEvent(event)
        }
    }

    // MARK: - Private

    private func handleCoreEvent(_ event: Event) {
        switch event {
        case .viewAppeared:
            loadSettings()
        case .serverURLChanged(let url):
            updateServerURL(url)
        case .apiKeyChanged(let key):
            updateAPIKey(key)
        case .testConnectionTapped:
            testConnection()
        case .saveTapped:
            saveSettings()
        case .advancedServerSettingsOpened, .advancedServerSettingsCancelled, .advancedServerSettingsApplied,
             .customHeaderAdded, .customHeaderRemoved, .customHeaderChanged,
             .chatIDHeaderToggled, .chatIDHeaderNameChanged:
            handleAdvancedServerEvent(event)
        case .cloudAvailabilityRefresh:
            refreshCloudAvailability()
        case .resetConfirmed:
            resetApp()
        case .requestNotificationPermissionTapped, .notificationStatusRefresh:
            handleNotificationEvent(event)
        default:
            break
        }
    }

    private func requestNotificationPermission() {
        Task {
            await notificationPermissionUseCase.execute()
            refreshNotificationStatus()
        }
    }

    private func handleNotificationEvent(_ event: Event) {
        switch event {
        case .requestNotificationPermissionTapped:
            requestNotificationPermission()
        case .notificationStatusRefresh:
            refreshNotificationStatus()
        default:
            break
        }
    }

    private func handleServerDiscoveryEvent(_ event: Event) {
        handleWebSearchEvent(event)
        handleMCPEvent(event)
        handleSkillsEvent(event)
    }

    private func handleMCPEvent(_ event: Event) {
        switch event {
        case .fetchMCPToolsTapped:
            fetchMCPTools()
        case .mcpToolToggled(let toolId, let enabled):
            toggleMCPTool(toolId: toolId, enabled: enabled)
        case .mcpToolsToggled(let toolIds, let enabled):
            toggleMCPTools(toolIds: toolIds, enabled: enabled)
        case .mcpToolPermissionChanged(let toolId, let permission):
            updateMCPToolPermission(toolId: toolId, permission: permission)
        case .mcpToolsPermissionChanged(let toolIds, let permission):
            updateMCPToolPermissions(toolIds: toolIds, permission: permission)
        default:
            break
        }
    }

    private func handleSkillsEvent(_ event: Event) {
        switch event {
        case .fetchSkillsTapped:
            fetchSkills()
        case .skillToggled(let skillId, let enabled):
            toggleSkill(skillId: skillId, enabled: enabled)
        case .skillsToggled(let skillIds, let enabled):
            toggleSkills(skillIds: skillIds, enabled: enabled)
        case .skillUploadRequested(let data, let fileName):
            uploadSkill(data: data, fileName: fileName)
        case .skillDeleteRequested(let skillId):
            deleteSkill(skillId: skillId)
        default:
            handleSkillHubEvent(event)
        }
    }

    private func handleSkillHubEvent(_ event: Event) {
        switch event {
        case .fetchSkillHubTapped:
            fetchSkillHub()
        case .skillHubQueryChanged(let query):
            updateSkillHubQuery(query)
        case .skillHubTagChanged(let tag):
            updateSkillHubTag(tag)
        case .skillHubSortChanged(let field, let order):
            updateSkillHubSort(field: field, order: order)
        case .loadMoreSkillHubTapped:
            loadMoreSkillHub()
        case .skillHubSkillSelected(let name):
            selectSkillHubSkill(name: name)
        case .skillHubDetailDismissed:
            dismissSkillHubDetail()
        case .skillHubInstallRequested(let name):
            installSkillHubSkill(name: name)
        default:
            break
        }
    }

    func enabledMCPToolIds(savedIds: [String], tools: [MCPToolInfo]) -> Set<String> {
        MCPToolInfo.migratedEnabledToolIds(savedIds: savedIds, tools: tools)
    }

    private func changeAppIcon(to icon: AppIcon) {
        guard case .loaded(var loadedState) = state,
              loadedState.canChangeAppIcon,
              !loadedState.isChangingAppIcon,
              loadedState.selectedAppIcon != icon else { return }

        loadedState.isChangingAppIcon = true
        loadedState.appIconError = nil
        state = .loaded(loadedState)

        Task {
            do {
                try await appIconManager.setIcon(icon)
                guard case .loaded(var currentState) = state else { return }
                currentState.selectedAppIcon = icon
                currentState.isChangingAppIcon = false
                state = .loaded(currentState)
            } catch {
                LogManager.error("Unable to change app icon: \(error.localizedDescription)")
                guard case .loaded(var currentState) = state else { return }
                currentState.isChangingAppIcon = false
                currentState.appIconError = String(localized: "The app icon could not be changed. Please try again.")
                state = .loaded(currentState)
            }
        }
    }
}
