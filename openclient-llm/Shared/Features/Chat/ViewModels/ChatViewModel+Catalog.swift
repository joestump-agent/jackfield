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
    func fetchAndBuildServerCatalog() async {
        guard fetchModelsUseCase.isConfigured else {
            if case .loading = state { publishInitialState(models: [], localOnly: true) }
            loadTask = nil
            return
        }
        let catalogScope = settingsManager.getMCPAuthorizationScope()
        observedMCPAuthorizationScope = catalogScope
        var resolvedModels: [LLMModel] = []
        var modelError: String?

        do {
            resolvedModels = try await fetchModelsUseCase.execute()
        } catch {
            modelError = error.localizedDescription
        }

        guard !Task.isCancelled else { return }
        guard catalogScope == settingsManager.getMCPAuthorizationScope() else {
            loadTask = Task { await fetchAndBuildServerCatalog() }
            return
        }
        finishServerCatalog(resolvedModels, scope: catalogScope, error: modelError)
    }

    func finishServerCatalog(_ models: [LLMModel], scope: String, error: String?) {
        if case .loaded(var current) = state {
            mergeServerCatalog(models, scope: scope, error: error, into: &current)
            state = .loaded(current)
            onChatLoaded?()
        } else {
            publishInitialState(models: models, error: error)
        }
        loadTask = nil
        refreshMCPTools()
    }

    func resolveInitialSelection(in current: inout LoadedState) {
        current.resolveSelection(
            preferred: getChatPreferencesUseCase.getSelectedModelId(),
            requiresSelection: settingsManager.requiresModelSelection
        )
    }

    func publishInitialState(models: [LLMModel], localOnly: Bool = false, error: String? = nil) {
        var current = makeLoadedState(
            models: models, pending: pendingConversation, errorMessage: error, localOnly: localOnly
        )
        pendingConversation = nil
        restoreDraft(in: &current)
        restoreAttachedWorkspace(in: &current)
        state = .loaded(current)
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
        guard case .loaded(var current) = state, current.awaitingModelSelection else { return }
        current.availableModels = []
        current.modelCatalogScope = nil
        current.ttsModelId = nil
        current.transcriptionModelId = resolveAudioModelIdsUseCase.execute(from: []).transcriptionModelId
        state = .loaded(current)
        loadTask?.cancel()
        loadTask = Task { await fetchAndBuildServerCatalog() }
    }

    func mergeServerCatalog(_ models: [LLMModel], scope: String, error: String?, into current: inout LoadedState) {
        current.availableModels = models.filter(\.isChatChoice)
        current.modelCatalogScope = scope
        if current.selectedModel == nil && !current.awaitingModelSelection {
            resolveInitialSelection(in: &current)
            current.errorMessage = error
            if error != nil { scheduleErrorDismiss() }
        }
        let audio = resolveAudioModelIdsUseCase.execute(from: models)
        current.ttsModelId = audio.ttsModelId
        if !current.isRecording && !current.isTranscribing && !current.isStartingRecording {
            current.transcriptionModelId = audio.transcriptionModelId
        }
        if !current.awaitingModelSelection { refreshContextUsage(in: &current) }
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
