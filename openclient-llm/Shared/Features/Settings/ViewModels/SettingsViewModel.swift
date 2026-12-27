//
//  SettingsViewModel.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

@Observable
@MainActor
final class SettingsViewModel {
    // MARK: - Properties

    enum Event {
        case viewAppeared
        case serverURLChanged(String)
        case apiKeyChanged(String)
        case testConnectionTapped
        case saveTapped
        case advancedServerSettingsOpened
        case advancedServerSettingsCancelled
        case advancedServerSettingsApplied
        case customHeaderAdded
        case customHeaderRemoved(UUID)
        case customHeaderChanged(ServerHTTPHeader)
        case chatIDHeaderToggled(Bool)
        case chatIDHeaderNameChanged(String)
        case speechServerURLChanged(String)
        case speechServerAPIKeyChanged(String)
        case speechServerTranscriptionModelChanged(String)
        case speechServerSpeechModelChanged(String)
        case speechServerVoiceChanged(String)
        case cloudSyncToggled(Bool)
        case cloudSyncConflictResolved(keepLocal: Bool)
        case cloudSyncConflictCancelled
        case syncNowTapped
        case cloudSyncRetryTapped
        case cloudAccountReviewConfirmed
        case cloudAccountReviewCancelled
        case cloudAccountReviewDismissed
        case cloudAvailabilityRefresh
        case showTokenUsageToggled(Bool)
        case agentDebugDetailsToggled(Bool)
        case modelConfigurationChanged(ChatModelConfiguration)
        case webSearchToolNameChanged(String)
        case webSearchMaxResultsChanged(Int)
        case fetchSearchToolsTapped
        case resetConfirmed
        case requestNotificationPermissionTapped
        case notificationStatusRefresh
        case privacyScreenToggled(Bool)
        case fetchMCPToolsTapped
        case mcpToolToggled(toolId: String, enabled: Bool)
        case mcpToolsToggled(toolIds: [String], enabled: Bool)
        case mcpToolPermissionChanged(toolId: String, permission: MCPToolPermission)
        case mcpToolsPermissionChanged(toolIds: [String], permission: MCPToolPermission)
        case personalMCPServerEditorOpened(UUID?)
        case personalMCPServerEditorCancelled
        case personalMCPServerDisplayNameChanged(String)
        case personalMCPServerURLChanged(String)
        case personalMCPServerTransportChanged(MCPServerTransport)
        case personalMCPServerAuthTypeChanged(MCPServerAuthType)
        case personalMCPServerBearerTokenChanged(String)
        case personalMCPServerIconSourceChanged(MCPServerIconSource)
        case personalMCPServerIconNameChanged(String)
        case personalMCPServerSaved
        case personalMCPServerDeleted
        case personalMCPServerTestConnectionTapped
        case personalMCPServerOAuthSignInTapped
        case personalMCPServerOAuthSignOutTapped
        case fetchSkillsTapped
        case skillToggled(skillId: String, enabled: Bool)
        case skillsToggled(skillIds: [String], enabled: Bool)
        case skillUploadRequested(data: Data, fileName: String)
        case skillDeleteRequested(skillId: String)
        case fetchSkillHubTapped
        case skillHubQueryChanged(String)
        case skillHubTagChanged(String?)
        case skillHubSortChanged(field: SkillHubSortField, order: SkillHubSortOrder)
        case loadMoreSkillHubTapped
        case skillHubSkillSelected(name: String)
        case skillHubDetailDismissed
        case skillHubInstallRequested(name: String)
        case appIconSelected(AppIcon)
        case memoryCloudSyncToggled(Bool)
        case memoryCloudNamespaceChanged(String)
    }

    enum State: Equatable {
        case loading
        case loaded(LoadedState)
    }

    struct LoadedState: Equatable {
        var serverURL: String = ""
        var apiKey: String = ""
        var customHeaders: [ServerHTTPHeader] = []
        var customHeaderDraft: [ServerHTTPHeader]?
        var chatIDHeaderName: String?
        var chatIDHeaderNameDraft: String?
        /// The speech server as entered, before trimming. Absent values mean it is not configured.
        var speechServer: SpeechServerConfiguration = .empty
        var speechServerError: String?
        var connectionStatus: ConnectionStatus = .idle
        var isSaved: Bool = false
        var serverPersistenceError: String?
        var serverPersistenceFailureCount: Int = 0
        var isCloudSyncEnabled: Bool = false
        var showTokenUsage: Bool = true
        var showAgentDebugDetails = false
        var modelConfiguration: ChatModelConfiguration = .default
        var showCloudSyncConflictAlert: Bool = false
        var showCloudAccountReviewAlert: Bool = false
        var webSearchToolName: String = ""
        var webSearchMaxResults: Int = 10
        var availableSearchTools: [SearchToolItem] = []
        var isLoadingSearchTools: Bool = false
        var searchToolsError: String?
        var showLiteLLMHint: Bool = false
        var notificationPermissionStatus: NotificationPermissionStatus = .notDetermined
        var isPrivacyScreenEnabled: Bool = true
        var synchronizationResult: AppSynchronizationResult?
        var resetErrorMessage: String?
        var availableMCPTools: [MCPToolInfo] = []
        var availableMCPServers: [MCPServerInfo] = []
        var failedMCPServerIds: Set<String> = []
        var enabledMCPToolIds: Set<String> = []
        var mcpToolPermissions: [String: MCPToolPermission] = [:]
        var mcpDiscoveryScope: String?
        var mcpDiscoveryRevision: Int = 0
        var isLoadingMCPTools: Bool = false
        var mcpToolsError: String?
        var personalMCPServers: [MCPServerConfiguration] = []
        var personalMCPServerDraft: PersonalMCPServerDraft?
        var personalMCPServerConnectionStatus: ConnectionStatus = .idle
        var personalMCPServerError: String?
        var availableSkills: [SkillInfo] = []
        var enabledSkillIds: Set<String> = []
        var isLoadingSkills: Bool = false
        var skillsError: String?
        var isUploadingSkill: Bool = false
        var hubSkills: [SkillHubSkill] = []
        var hubTags: [String] = []
        var hubQuery: String = ""
        var hubSelectedTag: String?
        var hubSortBy: SkillHubSortField = .name
        var hubSortOrder: SkillHubSortOrder = .asc
        var hubNextOffset: Int?
        /// The query that produced `hubSkills`, so later pages continue the same list.
        var hubLoadedQuery: SkillHubQuery?
        var hubTotalCount: Int = 0
        var isLoadingHubSkills: Bool = false
        var hubError: String?
        var selectedHubSkill: SkillHubSkill?
        var hubSkillContent: String?
        var isLoadingHubSkillContent: Bool = false
        var hubContentError: String?
        var installingHubSkillNames: Set<String> = []
        var hubInstallError: String?
        var selectedAppIcon: AppIcon = .defaultIcon
        var canChangeAppIcon: Bool = false
        var isChangingAppIcon: Bool = false
        var appIconError: String?
        var isLiteLLMServer: Bool = false
        var isMemoryCloudSyncEnabled: Bool = false
        var memoryCloudNamespace: String = ""
        var isMemoryCloudAvailable: Bool?
        var memoryCloudErrorMessage: String?
        var memoryCloudRequiredRoute: String?
        var memoryCloudNotice: String?
    }

    enum ConnectionStatus: Equatable {
        case idle
        case testing
        case success
        case failure(String)
    }

    var state: State

    var cloudSyncStatus: CloudSyncStatus {
        cloudSyncRuntimeStore.status
    }

    var lastSuccessfulCloudSyncAt: Date? {
        settingsManager.getLastSuccessfulCloudSyncDate()
    }

    let saveServerConfigurationUseCase: SaveServerConfigurationUseCaseProtocol
    let testServerConnectionUseCase: TestServerConnectionUseCaseProtocol
    let checkLiteLLMHealthUseCase: CheckLiteLLMHealthUseCaseProtocol
    private let fetchSearchToolsUseCase: FetchSearchToolsUseCaseProtocol
    let fetchMCPToolsUseCase: FetchMCPToolsUseCaseProtocol
    let fetchSkillsUseCase: FetchSkillsUseCaseProtocol
    let memoryCloudSyncManager: MemoryCloudSyncManagerProtocol
    let memoryManager: MemoryManagerProtocol
    let settingsManager: SettingsManagerProtocol
    let keychainManager: KeychainManagerProtocol
    let mcpOAuthManager: MCPOAuthManager
    let cloudSyncManager: CloudSyncManagerProtocol
    let synchronizeAppDataUseCase: SynchronizeAppDataUseCaseProtocol
    let cloudSyncCoordinator: CloudSyncRuntimeCoordinating
    let userProfileManager: UserProfileManagerProtocol
    let cloudSyncRuntimeStore: CloudSyncRuntimeStoreProtocol
    let cloudAccountAssociation: CloudAccountAssociationProtocol
    private let resetAppUseCase: ResetAppDataUseCaseProtocol
    private let checkNotificationPermissionUseCase: NotificationStatusCheckProtocol
    let notificationPermissionUseCase: NotificationPermissionUseCaseProtocol
    let appIconManager: AppIconManagerProtocol
    var synchronizationTask: Task<Void, Never>?
    var cloudEnableTask: Task<Void, Never>?
    var cloudSyncGeneration = 0
    var mcpSettingsObservationTask: Task<Void, Never>?
    var mcpDiscoveryTask: Task<Void, Never>?
    var personalMCPObservationTask: Task<Void, Never>?
    var mcpDiscoveryGeneration = 0
    var observedMCPAuthorizationScope: String
    var skillsDiscoveryTask: Task<Void, Never>?
    var skillsDiscoveryGeneration = 0
    var skillsSettingsObservationTask: Task<Void, Never>?
    var skillHubTask: Task<Void, Never>?
    var skillHubGeneration = 0
    var skillHubDetailTask: Task<Void, Never>?
    var skillHubInstallTasks: [String: Task<Void, Never>] = [:]
    var serverConnectionTask: Task<Void, Never>?
    var serverHealthTask: Task<Void, Never>?
    var serverConfigurationRevision = 0

    // MARK: - Init

    init(
        state: State = .loading,
        saveServerConfigurationUseCase: SaveServerConfigurationUseCaseProtocol = SaveServerConfigurationUseCase(),
        testServerConnectionUseCase: TestServerConnectionUseCaseProtocol = TestServerConnectionUseCase(),
        checkLiteLLMHealthUseCase: CheckLiteLLMHealthUseCaseProtocol = CheckLiteLLMHealthUseCase(),
        fetchSearchToolsUseCase: FetchSearchToolsUseCaseProtocol = FetchSearchToolsUseCase(),
        fetchMCPToolsUseCase: FetchMCPToolsUseCaseProtocol = FetchMCPToolsUseCase(),
        fetchSkillsUseCase: FetchSkillsUseCaseProtocol = FetchSkillsUseCase(),
        memoryCloudSyncManager: MemoryCloudSyncManagerProtocol = MemoryCloudSyncManager(),
        memoryManager: MemoryManagerProtocol = MemoryManager(),
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        keychainManager: KeychainManagerProtocol = KeychainManager(),
        mcpOAuthManager: MCPOAuthManager = .shared,
        cloudSyncManager: CloudSyncManagerProtocol = CloudSyncManager(),
        synchronizeAppDataUseCase: SynchronizeAppDataUseCaseProtocol = SynchronizeAppDataUseCase(),
        cloudSyncCoordinator: CloudSyncRuntimeCoordinating = ConversationCloudObserver.shared,
        userProfileManager: UserProfileManagerProtocol = UserProfileManager(),
        cloudSyncRuntimeStore: CloudSyncRuntimeStoreProtocol = CloudSyncRuntimeStore.shared,
        cloudAccountAssociation: CloudAccountAssociationProtocol = CloudAccountAssociation.shared,
        resetAppUseCase: ResetAppDataUseCaseProtocol = ResetAppDataUseCase(),
        checkNotificationPermissionUseCase: NotificationStatusCheckProtocol = CheckNotificationPermissionUseCase(),
        notificationPermissionUseCase: NotificationPermissionUseCaseProtocol = NotificationPermissionUseCase(),
        appIconManager: AppIconManagerProtocol = AppIconManager()
    ) {
        self.state = state
        self.saveServerConfigurationUseCase = saveServerConfigurationUseCase
        self.testServerConnectionUseCase = testServerConnectionUseCase
        self.checkLiteLLMHealthUseCase = checkLiteLLMHealthUseCase
        self.fetchSearchToolsUseCase = fetchSearchToolsUseCase
        self.fetchMCPToolsUseCase = fetchMCPToolsUseCase
        self.fetchSkillsUseCase = fetchSkillsUseCase
        self.memoryCloudSyncManager = memoryCloudSyncManager
        self.memoryManager = memoryManager
        self.settingsManager = settingsManager
        self.keychainManager = keychainManager
        self.mcpOAuthManager = mcpOAuthManager
        self.observedMCPAuthorizationScope = settingsManager.getMCPAuthorizationScope()
        self.cloudSyncManager = cloudSyncManager
        self.synchronizeAppDataUseCase = synchronizeAppDataUseCase
        self.cloudSyncCoordinator = cloudSyncCoordinator
        self.userProfileManager = userProfileManager
        self.cloudSyncRuntimeStore = cloudSyncRuntimeStore
        self.cloudAccountAssociation = cloudAccountAssociation
        self.resetAppUseCase = resetAppUseCase
        self.checkNotificationPermissionUseCase = checkNotificationPermissionUseCase
        self.notificationPermissionUseCase = notificationPermissionUseCase
        self.appIconManager = appIconManager
        observeMCPToolSettingsChanges()
        observePersonalMCPConfigurations()
        observeSkillSettingsChanges()
    }

    isolated deinit {
        mcpSettingsObservationTask?.cancel()
        mcpDiscoveryTask?.cancel()
        personalMCPObservationTask?.cancel()
        skillsDiscoveryTask?.cancel()
        skillsSettingsObservationTask?.cancel()
        skillHubTask?.cancel()
        skillHubDetailTask?.cancel()
        skillHubInstallTasks.values.forEach { $0.cancel() }
        serverConnectionTask?.cancel()
        serverHealthTask?.cancel()
    }
}

// MARK: - Internal

extension SettingsViewModel {
    func loadSettings() {
        cancelServerChecks()
#if DEBUG
        let savedServerURL = settingsManager.getServerBaseURL()
        let getServerBaseURL = savedServerURL.isEmpty ? Constants.URLs.serverUrl : savedServerURL
#else
        let getServerBaseURL = settingsManager.getServerBaseURL()
#endif
        let loadedState = LoadedState(
            serverURL: getServerBaseURL,
            apiKey: settingsManager.getAPIKey(),
            customHeaders: settingsManager.getCustomHeaders(),
            chatIDHeaderName: settingsManager.getChatIDHeaderName(),
            speechServer: settingsManager.getSpeechServerConfiguration(),
            isCloudSyncEnabled: settingsManager.getIsCloudSyncEnabled(),
            showTokenUsage: settingsManager.getShowTokenUsage(),
            showAgentDebugDetails: settingsManager.getShowAgentDebugDetails(),
            modelConfiguration: settingsManager.getGlobalChatModelConfiguration(),
            webSearchToolName: settingsManager.getWebSearchToolName(),
            webSearchMaxResults: settingsManager.getWebSearchMaxResults(),
            availableSearchTools: settingsManager.getAvailableSearchTools(),
            isPrivacyScreenEnabled: settingsManager.getIsPrivacyScreenEnabled(),
            enabledMCPToolIds: Set(settingsManager.getEnabledMCPToolIds()),
            personalMCPServers: settingsManager.getPersonalMCPServers(),
            enabledSkillIds: Set(settingsManager.getEnabledSkillIds()),
            selectedAppIcon: appIconManager.selectedIcon,
            canChangeAppIcon: appIconManager.supportsAlternateIcons,
            isMemoryCloudSyncEnabled: settingsManager.getIsMemoryCloudSyncEnabled(),
            memoryCloudNamespace: settingsManager.getMemoryCloudNamespace()
        )
        state = .loaded(loadedState)
        publishCloudSyncAvailability(isEnabled: loadedState.isCloudSyncEnabled)
        let serverURL = loadedState.serverURL
        if !serverURL.isEmpty {
            refreshLiteLLMHint(serverURL: serverURL, customHeaders: loadedState.customHeaders)
        }
        resumeMemoryCloud()
        refreshNotificationStatus()
        fetchMCPTools()
        fetchSkills()
    }

    func publishCloudSyncAvailability(isEnabled: Bool) {
        if isEnabled {
            switch cloudAccountAssociation.state() {
            case .unassociated, .changed:
                cloudSyncRuntimeStore.publish(.failed(.init(
                    reason: .accountChanged,
                    affectedCategories: Set(CloudSyncStatus.DataCategory.allCases)
                )))
            case .unavailable, .matched:
                if cloudSyncRuntimeStore.status == .disabled {
                    cloudSyncRuntimeStore.publish(.checkingAvailability)
                }
            }
        } else {
            cloudSyncRuntimeStore.publish(.disabled)
        }
    }

    func toggleShowTokenUsage(_ show: Bool) {
        guard case .loaded(var loadedState) = state else { return }
        settingsManager.setShowTokenUsage(show)
        loadedState.showTokenUsage = show
        state = .loaded(loadedState)
    }

    func toggleAgentDebugDetails(_ show: Bool) {
        guard case .loaded(var loadedState) = state else { return }
        settingsManager.setShowAgentDebugDetails(show)
        loadedState.showAgentDebugDetails = show
        state = .loaded(loadedState)
    }

    func handlePreferenceToggleEvent(_ event: Event) {
        switch event {
        case .showTokenUsageToggled(let show):
            toggleShowTokenUsage(show)
        case .agentDebugDetailsToggled(let show):
            toggleAgentDebugDetails(show)
        case .privacyScreenToggled(let enabled):
#if os(iOS)
            togglePrivacyScreen(enabled)
#else
            _ = enabled
#endif
        default:
            break
        }
    }

#if os(iOS)
    func togglePrivacyScreen(_ enabled: Bool) {
        guard case .loaded(var loadedState) = state else { return }
        settingsManager.setIsPrivacyScreenEnabled(enabled)
        loadedState.isPrivacyScreenEnabled = enabled
        state = .loaded(loadedState)
    }
#endif

    func updateWebSearchToolName(_ name: String) {
        guard case .loaded(var loadedState) = state else { return }
        settingsManager.setWebSearchToolName(name)
        loadedState.webSearchToolName = name
        state = .loaded(loadedState)
    }

    func updateWebSearchMaxResults(_ count: Int) {
        guard case .loaded(var loadedState) = state else { return }
        settingsManager.setWebSearchMaxResults(count)
        loadedState.webSearchMaxResults = count
        state = .loaded(loadedState)
    }

    func handleWebSearchEvent(_ event: Event) {
        switch event {
        case .webSearchToolNameChanged(let name):
            updateWebSearchToolName(name)
        case .webSearchMaxResultsChanged(let count):
            updateWebSearchMaxResults(count)
        case .fetchSearchToolsTapped:
            fetchSearchTools()
        default:
            break
        }
    }

    func fetchSearchTools() {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.isLoadingSearchTools = true
        loadedState.searchToolsError = nil
        state = .loaded(loadedState)

        Task {
            do {
                let tools = try await fetchSearchToolsUseCase.execute()
                guard case .loaded(var currentState) = state else { return }
                settingsManager.setAvailableSearchTools(tools)
                currentState.availableSearchTools = tools
                currentState.isLoadingSearchTools = false
                // Auto-select the first tool if the current name doesn't match any returned tool
                if !tools.isEmpty,
                   !tools.contains(where: { $0.searchToolName == currentState.webSearchToolName }) {
                    let firstName = tools[0].searchToolName
                    settingsManager.setWebSearchToolName(firstName)
                    currentState.webSearchToolName = firstName
                }
                state = .loaded(currentState)
            } catch {
                guard case .loaded(var currentState) = state else { return }
                currentState.isLoadingSearchTools = false
                currentState.searchToolsError = error.localizedDescription
                state = .loaded(currentState)
                LogManager.error("FetchSearchTools failed: \(error)")
            }
        }
    }

    func resetApp() {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.resetErrorMessage = nil
        state = .loaded(loadedState)
        Task {
            do {
                try await resetAppUseCase.execute()
                loadSettings()
                NotificationCenter.default.post(name: .appDataDidReset, object: nil)
            } catch {
                LogManager.error("App data reset failed")
                guard case .loaded(var currentState) = state else { return }
                currentState.resetErrorMessage = String(
                    localized: "App data could not be completely reset. Your remaining data was not discarded."
                )
                state = .loaded(currentState)
            }
        }
    }

    func refreshNotificationStatus() {
        Task {
            let status = await checkNotificationPermissionUseCase.execute()
            guard case .loaded(var currentState) = state else { return }
            currentState.notificationPermissionStatus = status
            state = .loaded(currentState)
        }
    }

}
