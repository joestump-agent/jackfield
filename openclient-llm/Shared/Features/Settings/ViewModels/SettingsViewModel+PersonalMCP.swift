//
//  SettingsViewModel+PersonalMCP.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - PersonalMCPServerDraft

nonisolated struct PersonalMCPServerDraft: Equatable, Identifiable {
    var id: UUID
    var displayName: String
    var url: String
    var transport: MCPServerTransport
    var authType: MCPServerAuthType
    var bearerToken: String
    var iconSource: MCPServerIconSource
    var iconName: String
    var isOAuthSignedIn: Bool
    /// The URL the stored OAuth credentials were issued for.
    var signedInURL: String?
    var isNew: Bool

    var configuration: MCPServerConfiguration {
        MCPServerConfiguration(
            id: id,
            displayName: displayName,
            url: url,
            transport: transport,
            authType: authType,
            updatedAt: .now,
            iconSource: iconSource,
            iconName: MCPServerIconReference.normalizedName(iconName)
        )
    }
}

// MARK: - SettingsViewModel

extension SettingsViewModel {
    func observePersonalMCPConfigurations() {
        personalMCPObservationTask?.cancel()
        personalMCPObservationTask = Task { [weak self] in
            let notifications = NotificationCenter.default.notifications(
                named: .personalMCPConfigurationsDidChange
            )
            for await _ in notifications {
                guard let self, case .loaded(let loadedState) = self.state else { continue }
                let currentServers = self.settingsManager.getPersonalMCPServers()
                guard currentServers != loadedState.personalMCPServers else { continue }
                guard case .loaded(var updatedState) = self.state else { continue }
                updatedState.personalMCPServers = currentServers
                self.state = .loaded(updatedState)
                self.fetchMCPTools(replacingCurrent: true)
            }
        }
    }

    func handlePersonalMCPServerEvent(_ event: Event) {
        switch event {
        case .personalMCPServerEditorOpened(let serverId):
            openPersonalMCPServerEditor(serverId: serverId)
        case .personalMCPServerEditorCancelled:
            cancelPersonalMCPServerEditor()
        case .personalMCPServerDisplayNameChanged(let displayName):
            mutatePersonalMCPServerDraft { $0.displayName = displayName }
        case .personalMCPServerURLChanged(let url):
            mutatePersonalMCPServerDraft { $0.url = url }
        case .personalMCPServerTransportChanged(let transport):
            mutatePersonalMCPServerDraft { $0.transport = transport }
        case .personalMCPServerAuthTypeChanged(let authType):
            mutatePersonalMCPServerDraft { $0.authType = authType }
        case .personalMCPServerBearerTokenChanged(let bearerToken):
            mutatePersonalMCPServerDraft { $0.bearerToken = bearerToken }
        case .personalMCPServerIconSourceChanged(let iconSource):
            mutatePersonalMCPServerDraft { $0.iconSource = iconSource }
        case .personalMCPServerIconNameChanged(let iconName):
            mutatePersonalMCPServerDraft { $0.iconName = iconName }
        default:
            handlePersonalMCPServerConnectionEvent(event)
        }
    }

    func handlePersonalMCPServerConnectionEvent(_ event: Event) {
        switch event {
        case .personalMCPServerSaved:
            savePersonalMCPServer()
        case .personalMCPServerDeleted:
            deletePersonalMCPServer()
        case .personalMCPServerTestConnectionTapped:
            testPersonalMCPServerConnection()
        case .personalMCPServerOAuthSignInTapped:
            signInPersonalMCPServerOAuth()
        case .personalMCPServerOAuthSignOutTapped:
            signOutPersonalMCPServerOAuth()
        default:
            break
        }
    }

    func openPersonalMCPServerEditor(serverId: UUID?) {
        guard case .loaded(var loadedState) = state else { return }
        if let serverId,
           let configuration = loadedState.personalMCPServers.first(where: { $0.id == serverId }) {
            loadedState.personalMCPServerDraft = PersonalMCPServerDraft(
                id: configuration.id,
                displayName: configuration.displayName,
                url: configuration.url,
                transport: configuration.transport,
                authType: configuration.authType,
                bearerToken: keychainManager.getMCPServerBearerToken(
                    serverId: configuration.id.uuidString
                ) ?? "",
                iconSource: configuration.iconSource,
                iconName: configuration.iconName ?? "",
                isOAuthSignedIn: keychainManager.getMCPServerOAuthCredentials(
                    serverId: configuration.id.uuidString
                ) != nil,
                signedInURL: configuration.url,
                isNew: false
            )
        } else {
            loadedState.personalMCPServerDraft = PersonalMCPServerDraft(
                id: UUID(),
                displayName: "",
                url: "",
                transport: .auto,
                authType: .none,
                bearerToken: "",
                iconSource: .automatic,
                iconName: "",
                isOAuthSignedIn: false,
                isNew: true
            )
        }
        loadedState.personalMCPServerConnectionStatus = .idle
        loadedState.personalMCPServerError = nil
        state = .loaded(loadedState)
    }

    func cancelPersonalMCPServerEditor() {
        guard case .loaded(var loadedState) = state else { return }
        if let draft = loadedState.personalMCPServerDraft, draft.isNew, draft.isOAuthSignedIn {
            mcpOAuthManager.signOut(serverId: draft.id.uuidString)
        }
        loadedState.personalMCPServerDraft = nil
        loadedState.personalMCPServerConnectionStatus = .idle
        loadedState.personalMCPServerError = nil
        state = .loaded(loadedState)
    }

    func mutatePersonalMCPServerDraft(_ mutate: (inout PersonalMCPServerDraft) -> Void) {
        guard case .loaded(var loadedState) = state,
              var draft = loadedState.personalMCPServerDraft else { return }
        mutate(&draft)
        loadedState.personalMCPServerDraft = draft
        state = .loaded(loadedState)
    }

    func savePersonalMCPServer() {
        guard case .loaded(var loadedState) = state,
              let draft = loadedState.personalMCPServerDraft else { return }
        let trimmedName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = draft.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            loadedState.personalMCPServerError = String(localized: "Enter a display name.")
            state = .loaded(loadedState)
            return
        }
        if let validationError = MCPServerConfiguration.validationError(url: trimmedURL) {
            loadedState.personalMCPServerError = validationError
            state = .loaded(loadedState)
            return
        }
        let trimmedIconName = draft.iconName.trimmingCharacters(in: .whitespacesAndNewlines)
        let iconName = MCPServerIconReference.normalizedName(trimmedIconName)
        guard trimmedIconName.isEmpty || iconName != nil else {
            loadedState.personalMCPServerError = String(localized: """
                The icon name may only contain letters, numbers, spaces, and hyphens.
                """)
            state = .loaded(loadedState)
            return
        }
        var servers = loadedState.personalMCPServers
        let configuration = MCPServerConfiguration(
            id: draft.id,
            displayName: trimmedName,
            url: trimmedURL,
            transport: draft.transport,
            authType: draft.authType,
            updatedAt: .now,
            iconSource: draft.iconSource,
            iconName: draft.iconSource == .off || trimmedIconName.isEmpty ? nil : iconName
        )
        if let index = servers.firstIndex(where: { $0.id == draft.id }) {
            servers[index] = configuration
        } else {
            servers.append(configuration)
        }
        // Credentials first: publishing the servers starts a discovery that must not see secrets for the previous URL.
        updatePersonalMCPServerSecrets(for: draft, url: trimmedURL)
        settingsManager.setPersonalMCPServers(servers)
        loadedState.personalMCPServers = settingsManager.getPersonalMCPServers()
        loadedState.personalMCPServerDraft = nil
        loadedState.personalMCPServerConnectionStatus = .idle
        loadedState.personalMCPServerError = nil
        state = .loaded(loadedState)
        fetchMCPTools(replacingCurrent: true)
    }

    func updatePersonalMCPServerSecrets(for draft: PersonalMCPServerDraft, url: String) {
        let serverId = draft.id.uuidString
        if draft.authType != .bearerToken || draft.bearerToken.isEmpty {
            keychainManager.deleteMCPServerBearerToken(serverId: serverId)
        } else {
            keychainManager.setMCPServerBearerToken(draft.bearerToken, serverId: serverId)
        }
        let isSignedInToSameOrigin = ServerRequestRedirectDelegate.hasSameOrigin(
            draft.signedInURL.flatMap { URL(string: $0) }, URL(string: url)
        )
        if draft.authType != .oauth || !isSignedInToSameOrigin {
            mcpOAuthManager.signOut(serverId: serverId)
        }
    }

    func deletePersonalMCPServer() {
        guard case .loaded(var loadedState) = state,
              let draft = loadedState.personalMCPServerDraft else { return }
        let serverId = draft.id
        let servers = loadedState.personalMCPServers.filter { $0.id != serverId }
        settingsManager.setPersonalMCPServers(servers)
        keychainManager.deleteMCPServerSecrets(serverId: serverId.uuidString)
        settingsManager.setPersonalMCPServerOAuthMetadata(nil, serverId: serverId.uuidString)
        loadedState.personalMCPServers = settingsManager.getPersonalMCPServers()
        loadedState.personalMCPServerDraft = nil
        loadedState.personalMCPServerConnectionStatus = .idle
        loadedState.personalMCPServerError = nil
        state = .loaded(loadedState)
        fetchMCPTools(replacingCurrent: true)
        if settingsManager.getIsCloudSyncEnabled() {
            let cloudSyncManager = self.cloudSyncManager
            let deletedAt = Date()
            Task {
                try? await cloudSyncManager.deleteMCPServerFromCloud(serverId, deletedAt: deletedAt)
            }
        }
    }

    func testPersonalMCPServerConnection() {
        guard case .loaded(var loadedState) = state,
              let draft = loadedState.personalMCPServerDraft else { return }
        loadedState.personalMCPServerConnectionStatus = .testing
        loadedState.personalMCPServerError = nil
        state = .loaded(loadedState)
        let configuration = draft.configuration
        let bearerToken = draft.authType == .bearerToken ? draft.bearerToken : nil
        let keychainManager = self.keychainManager
        let mcpOAuthManager = self.mcpOAuthManager
        Task {
            do {
                let repository = DirectMCPRepository(
                    keychainManager: keychainManager,
                    mcpOAuthManager: mcpOAuthManager
                )
                _ = try await repository.tools(for: configuration, bearerTokenOverride: bearerToken)
                guard case .loaded(var currentState) = state,
                      currentState.personalMCPServerDraft?.id == configuration.id else { return }
                currentState.personalMCPServerConnectionStatus = .success
                state = .loaded(currentState)
            } catch {
                guard case .loaded(var currentState) = state,
                      currentState.personalMCPServerDraft?.id == configuration.id else { return }
                currentState.personalMCPServerConnectionStatus = .failure(error.localizedDescription)
                state = .loaded(currentState)
            }
        }
    }

    func signInPersonalMCPServerOAuth() {
        guard case .loaded(var loadedState) = state,
              let draft = loadedState.personalMCPServerDraft else { return }
        let configuration = draft.configuration
        let serverId = draft.id
        let mcpOAuthManager = self.mcpOAuthManager
        Task {
            do {
                _ = try await mcpOAuthManager.authenticate(server: configuration)
                guard case .loaded(var currentState) = state,
                      currentState.personalMCPServerDraft?.id == serverId else { return }
                currentState.personalMCPServerDraft?.isOAuthSignedIn = true
                currentState.personalMCPServerDraft?.signedInURL = configuration.url
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                currentState.personalMCPServerError = nil
                state = .loaded(currentState)
            } catch {
                guard case .loaded(var currentState) = state,
                      currentState.personalMCPServerDraft?.id == serverId else { return }
                currentState.personalMCPServerError = error.localizedDescription
                state = .loaded(currentState)
            }
        }
    }

    func signOutPersonalMCPServerOAuth() {
        guard case .loaded(var loadedState) = state,
              let draft = loadedState.personalMCPServerDraft else { return }
        mcpOAuthManager.signOut(serverId: draft.id.uuidString)
        loadedState.personalMCPServerDraft?.isOAuthSignedIn = false
        state = .loaded(loadedState)
    }
}
