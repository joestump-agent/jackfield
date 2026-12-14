//
//  SettingsViewModel+MemoryCloud.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Memory Cloud

extension SettingsViewModel {
    func handleMemoryCloudEvent(_ event: Event) {
        switch event {
        case .memoryCloudSyncToggled(let enabled):
            toggleMemoryCloudSync(enabled)
        case .memoryCloudNamespaceChanged(let namespace):
            updateMemoryCloudNamespace(namespace)
        default:
            break
        }
    }

    /// Sync cannot run without a namespace, so a setting stored without one counts as off.
    func resumeMemoryCloud() {
        guard case .loaded(var loadedState) = state, loadedState.isMemoryCloudSyncEnabled else { return }
        guard loadedState.hasMemoryCloudNamespace else {
            revertMemoryCloudSync(&loadedState)
            state = .loaded(loadedState)
            return
        }
        probeMemoryCloudAvailability()
    }

    /// Saving another server turns sync off in the stored configuration. This shows the change and says why.
    func refreshMemoryCloudSettings(in loadedState: inout LoadedState) {
        let wasEnabled = loadedState.isMemoryCloudSyncEnabled
        loadedState.isMemoryCloudSyncEnabled = settingsManager.getIsMemoryCloudSyncEnabled()
        loadedState.memoryCloudNamespace = settingsManager.getMemoryCloudNamespace()
        guard wasEnabled, !loadedState.isMemoryCloudSyncEnabled else { return }
        loadedState.memoryCloudErrorMessage = nil
        loadedState.memoryCloudRequiredRoute = nil
        loadedState.memoryCloudNotice = String(localized: """
            Memory sync was turned off because you switched servers. Turn it on to send your memories to this one.
            """)
    }

    /// Fills an empty namespace with the LiteLLM username. The key may not be allowed to read it, and then
    /// the field stays empty for the user.
    func suggestMemoryCloudNamespace(serverURL: String) {
        guard case .loaded(let loadedState) = state, loadedState.canSuggestMemoryCloudNamespace,
              MCPToolInfo.normalizedServerURL(serverURL)
                == MCPToolInfo.normalizedServerURL(settingsManager.getServerBaseURL()) else { return }
        let revision = serverConfigurationRevision
        let manager = memoryCloudSyncManager
        Task { [weak self] in
            guard let user = try? await manager.currentUser(),
                  let self, revision == serverConfigurationRevision,
                  case .loaded(let currentState) = state, currentState.canSuggestMemoryCloudNamespace else { return }
            updateMemoryCloudNamespace(MemoryCloudSyncManager.normalizedNamespace(user.displayName))
        }
    }
}

// MARK: - State

extension SettingsViewModel.LoadedState {
    var hasMemoryCloudNamespace: Bool {
        !MemoryCloudSyncManager.normalizedNamespace(memoryCloudNamespace).isEmpty
    }

    var canToggleMemoryCloud: Bool {
        isMemoryCloudSyncEnabled || (isLiteLLMServer && hasMemoryCloudNamespace)
    }

    fileprivate var canSuggestMemoryCloudNamespace: Bool {
        !isMemoryCloudSyncEnabled && memoryCloudNamespace.isEmpty
    }
}

// MARK: - Private

private extension SettingsViewModel {
    func toggleMemoryCloudSync(_ enabled: Bool) {
        guard case .loaded(var loadedState) = state, !enabled || loadedState.hasMemoryCloudNamespace else { return }
        if enabled {
            loadedState.memoryCloudNamespace = MemoryCloudSyncManager.normalizedNamespace(
                loadedState.memoryCloudNamespace
            )
            settingsManager.setMemoryCloudNamespace(loadedState.memoryCloudNamespace)
        }
        settingsManager.setIsMemoryCloudSyncEnabled(enabled)
        loadedState.isMemoryCloudSyncEnabled = enabled
        loadedState.memoryCloudErrorMessage = nil
        loadedState.memoryCloudRequiredRoute = nil
        loadedState.memoryCloudNotice = nil
        state = .loaded(loadedState)
        if enabled {
            probeMemoryCloudAvailability(synchronizesWhenAvailable: true)
        }
    }

    /// The namespace stays fixed while sync is on, or each typed letter would become a namespace.
    func updateMemoryCloudNamespace(_ namespace: String) {
        guard case .loaded(var loadedState) = state, !loadedState.isMemoryCloudSyncEnabled else { return }
        settingsManager.setMemoryCloudNamespace(namespace)
        loadedState.memoryCloudNamespace = namespace
        state = .loaded(loadedState)
    }

    func probeMemoryCloudAvailability(synchronizesWhenAvailable: Bool = false) {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.isMemoryCloudAvailable = nil
        state = .loaded(loadedState)
        let manager = memoryCloudSyncManager
        Task { [weak self] in
            do {
                let available = try await manager.probeAvailability()
                guard let self, case .loaded(var currentState) = state else { return }
                currentState.isMemoryCloudAvailable = available
                if !available {
                    currentState.memoryCloudErrorMessage = String(localized: """
                        This server does not expose the memory API. Update LiteLLM to 1.83.14 or later \
                        with a Postgres database to use Memory Cloud.
                        """)
                    if synchronizesWhenAvailable { revertMemoryCloudSync(&currentState) }
                }
                state = .loaded(currentState)
                if available, synchronizesWhenAvailable, currentState.isMemoryCloudSyncEnabled {
                    synchronizeMemoryCloud()
                }
            } catch {
                guard let self, case .loaded(var currentState) = state else { return }
                currentState.isMemoryCloudAvailable = false
                showMemoryCloudError(error, in: &currentState)
                if synchronizesWhenAvailable { revertMemoryCloudSync(&currentState) }
                state = .loaded(currentState)
            }
        }
    }

    func synchronizeMemoryCloud() {
        let manager = memoryManager
        Task { [weak self] in
            do {
                try await manager.synchronizeMemoryCloud()
            } catch is CancellationError {
                return
            } catch {
                guard let self, case .loaded(var currentState) = state else { return }
                showMemoryCloudError(error, in: &currentState)
                state = .loaded(currentState)
            }
        }
    }

    func showMemoryCloudError(_ error: Error, in loadedState: inout LoadedState) {
        loadedState.memoryCloudErrorMessage = error.localizedDescription
        loadedState.memoryCloudRequiredRoute = error is MemoryCloudAccessError
            ? MemoryCloudAccessError.requiredRoute
            : nil
    }

    /// Enabling did not take effect, so the toggle must not claim that it did. A failed probe on load
    /// keeps the setting instead, because the server may only be unreachable for a moment.
    func revertMemoryCloudSync(_ loadedState: inout LoadedState) {
        settingsManager.setIsMemoryCloudSyncEnabled(false)
        loadedState.isMemoryCloudSyncEnabled = false
    }
}
