//
//  ChatViewModel+Catalog.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Server catalog and model selection for ChatViewModel.
//
// Fetches the configured server's model list, resolves the initial selection for a chat,
// merges catalog refreshes, and handles chats that wait for the user to choose a model.
//
// @joestump-agent 12/14/2026 - Created when on-device models were removed. Carries the
// catalog functions that used to live inline in ChatViewModel.swift.
// @joestump-agent 12/14/2026 - Dropped the per-chat server-tools consent. Only on-device
// models needed it, and none can be selected.

extension ChatViewModel {
    /// Shows the saved chat with the last known models, so it does not wait for the server.
    ///
    /// A chat without messages has nothing to read yet, so it keeps waiting when no models are known.
    func publishSavedChat() {
        guard fetchModelsUseCase.isConfigured else {
            publishInitialState(models: [], localOnly: true)
            return
        }
        let knownModels = fetchModelsUseCase.lastKnownModels
        guard knownModels != nil || pendingConversation?.messages.isEmpty == false else { return }
        publishInitialState(models: knownModels ?? [], isCatalogPending: true)
    }

    func fetchAndBuildServerCatalog() async {
        guard fetchModelsUseCase.isConfigured else {
            if case .loaded(var current) = state {
                current.isModelCatalogPending = false
                state = .loaded(current)
            } else {
                publishInitialState(models: [], localOnly: true)
            }
            loadTask = nil
            return
        }
        let catalogScope = settingsManager.getMCPAuthorizationScope()
        observedMCPAuthorizationScope = catalogScope
        var resolvedModels: [LLMModel] = []
        var modelError: String?
        var hasUsableCatalog = false

        do {
            resolvedModels = try await fetchModelsUseCase.execute { models in
                guard !Task.isCancelled, catalogScope == settingsManager.getMCPAuthorizationScope() else { return }
                publishServerCatalog(models, scope: catalogScope, isComplete: false)
                refreshMCPTools()
                hasUsableCatalog = true
            }
        } catch {
            modelError = error.localizedDescription
        }

        guard !Task.isCancelled else { return }
        guard catalogScope == settingsManager.getMCPAuthorizationScope() else {
            restartServerCatalog()
            return
        }
        finishServerCatalog(
            resolvedModels, scope: catalogScope, error: modelError, refreshesTools: !hasUsableCatalog
        )
    }

    func finishServerCatalog(_ models: [LLMModel], scope: String, error: String?, refreshesTools: Bool = true) {
        publishServerCatalog(models, scope: scope, error: error)
        loadTask = nil
        if refreshesTools { refreshMCPTools() }
    }

    private func publishServerCatalog(
        _ models: [LLMModel], scope: String, error: String? = nil, isComplete: Bool = true
    ) {
        if case .loaded(var current) = state {
            current.isModelCatalogPending = !isComplete
            mergeServerCatalog(models, scope: scope, error: error, into: &current)
            state = .loaded(current)
            onChatLoaded?()
        } else {
            publishInitialState(models: models, isCatalogPending: !isComplete, error: error)
        }
    }

    /// Asks the server configured now for its models. Nothing that came from the previous one stays.
    func restartServerCatalog() {
        if case .loaded(var current) = state {
            current.availableModels = []
            current.modelCatalogScope = nil
            current.isModelCatalogPending = true
            current.modelCatalogError = nil
            current.selectedModel = nil
            applyAudioModels(from: [], to: &current)
            state = .loaded(current)
        }
        loadTask?.cancel()
        loadTask = Task { await fetchAndBuildServerCatalog() }
    }

    func resolveInitialSelection(in current: inout LoadedState) {
        current.resolveSelection(
            preferred: getChatPreferencesUseCase.getSelectedModelId(),
            requiresSelection: settingsManager.requiresModelSelection
        )
    }

    func publishInitialState(
        models: [LLMModel], localOnly: Bool = false, isCatalogPending: Bool = false, error: String? = nil
    ) {
        var current = makeLoadedState(
            models: models, pending: pendingConversation, errorMessage: error, localOnly: localOnly,
            isCatalogPending: isCatalogPending
        )
        current.modelCatalogError = error
        pendingConversation = nil
        restoreDraft(in: &current)
        restoreAttachedWorkspace(in: &current)
        state = .loaded(current)
        loadDraft()
        if error != nil { scheduleErrorDismiss() }
        onChatLoaded?()
    }

    func refreshToolsAfterModelChange(in current: LoadedState) {
        if !current.awaitingModelSelection {
            refreshMCPTools()
        } else if loadTask == nil, current.modelCatalogScope != nil || fetchModelsUseCase.isConfigured,
                  current.modelCatalogScope != settingsManager.getMCPAuthorizationScope() {
            reloadServerCatalogAwaitingSelection()
        }
    }

    func reloadServerCatalogAwaitingSelection() {
        stopSpeaking()
        cancelRecording()
        guard case .loaded(let current) = state, current.awaitingModelSelection else { return }
        restartServerCatalog()
    }

    func mergeServerCatalog(_ models: [LLMModel], scope: String, error: String?, into current: inout LoadedState) {
        current.modelCatalogScope = scope
        current.modelCatalogError = error
        guard error == nil else {
            // The chat keeps the last known models, and only says so when it can't be used without new ones.
            if current.selectedModel == nil && !current.awaitingModelSelection {
                current.errorMessage = error
                scheduleErrorDismiss()
            }
            return
        }
        current.availableModels = models.filter(\.isChatChoice)
        applyAudioModels(from: models, to: &current)
        guard !current.awaitingModelSelection else { return }
        if let listed = current.availableModels.first(where: { $0.id == current.selectedModel?.id }) {
            current.selectedModel = listed
        } else if !current.isStreaming {
            resolveInitialSelection(in: &current)
        }
        refreshContextUsage(in: &current)
    }

    private func applyAudioModels(from models: [LLMModel], to current: inout LoadedState) {
        let audio = resolveAudioModelIdsUseCase.execute(from: models)
        current.ttsModelId = audio.ttsModelId
        if !current.isRecording && !current.isTranscribing && !current.isStartingRecording {
            current.transcriptionModelId = audio.transcriptionModelId
        }
    }

    // The model that would receive the image is unknown until the user chooses one.
    func validateImageSelection(_ attachment: ChatMessage.Attachment, in current: LoadedState) -> Bool {
        guard current.awaitingModelSelection, attachment.type == .image else { return true }
        var update = current
        update.errorMessage = String(
            localized: "This model cannot use images. Remove the image or select a vision model."
        )
        state = .loaded(update)
        scheduleErrorDismiss()
        return false
    }

    func reconcilePersistedModel(in current: inout LoadedState) {
        guard let id = current.conversation?.modelId, current.selectedModel?.id != id else { return }
        if LLMModel.isDeviceID(id) {
            guard !current.isStreaming else { return }
            cancelMCPDiscovery()
            current.isLoadingMCPTools = false
            current.resolveSelection(preferred: getChatPreferencesUseCase.getSelectedModelId())
            clearMCPTools(scope: "", in: &current)
        } else if let model = current.availableModels.first(where: { $0.id == id }) {
            current.selectedModel = model
            // The choice may come from another device, so it also ends the wait for one here.
            current.awaitingModelSelection = false
        }
    }
}
