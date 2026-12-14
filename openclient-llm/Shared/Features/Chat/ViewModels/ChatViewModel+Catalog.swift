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
// merges catalog refreshes, and carries the per-chat server-tools consent that scopes MCP
// tool discovery. RejectedEdit records a rejected send so the composer can be restored.
//
// @joestump-agent 12/14/2026 - Created when on-device models were removed. Carries the
// catalog functions that used to live inline in ChatViewModel.swift.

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
        state = .loaded(current)
        if error != nil { scheduleErrorDismiss() }
    }

    func refreshToolsAfterModelChange(in current: LoadedState) {
        if !current.isDeviceChat {
            refreshMCPTools()
        } else if loadTask == nil, current.modelCatalogScope != nil || fetchModelsUseCase.isConfigured,
                  current.modelCatalogScope != settingsManager.getMCPAuthorizationScope() {
            reloadServerCatalogForDeviceChat()
        }
    }

    func reloadServerCatalogForDeviceChat() {
        setServerTools(nil)
        stopSpeaking()
        cancelRecording()
        guard case .loaded(var current) = state, current.isDeviceChat else { return }
        current.availableModels.removeAll { !$0.isOnDevice }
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
        if current.selectedModel == nil && !current.isDeviceChat {
            resolveInitialSelection(in: &current)
            current.errorMessage = error
            if error != nil { scheduleErrorDismiss() }
        }
        let audio = resolveAudioModelIdsUseCase.execute(from: models)
        current.ttsModelId = audio.ttsModelId
        if current.isDeviceChat || (!current.isRecording && !current.isTranscribing && !current.isStartingRecording) {
            current.transcriptionModelId = audio.transcriptionModelId
        }
        if !current.isDeviceChat || current.deviceToolConsent != nil { refreshContextUsage(in: &current) }
    }

    // Reserve the engine synchronously, before mutating drafts or replacing a previous response.
    func reserveModel(_ model: LLMModel, in current: LoadedState, sendingDraft: Bool = false) -> Bool {
        !LLMModel.isDeviceID(model.id)
    }

    func canUseDeviceImages(in current: LoadedState) -> Bool {
        guard current.isDeviceChat, allowsServerTools(in: current) else { return false }
        return current.availableModels.contains { model in
            (model.isVisionSpecialist && settingsManager.getIsBuiltInToolEnabled(.analyzeImages)
                && model.id == settingsManager.getSelectedVisionModelId())
                || (model.mode == .imageGeneration && model.supportsNativeVision
                    && settingsManager.getIsBuiltInToolEnabled(.editImage)
                    && model.id == settingsManager.getSelectedImageGenerationModelId())
        }
    }

    func validateDeviceImages(_ attachments: [ChatMessage.Attachment], in current: LoadedState) -> Bool {
        guard current.isDeviceChat, attachments.contains(where: { $0.type == .image }),
              !canUseDeviceImages(in: current) else { return true }
        var update = current
        update.errorMessage = String(
            localized: "This model cannot use images. Remove the image or select a vision model."
        )
        state = .loaded(update)
        scheduleErrorDismiss()
        return false
    }

    struct RejectedEdit: Equatable {
        let messageID: UUID
        let text: String
    }

    func reconcilePersistedModel(in current: inout LoadedState) {
        guard let id = current.conversation?.modelId, current.selectedModel?.id != id else { return }
        if LLMModel.isDeviceID(id) {
            guard !current.isStreaming else { return }
            cancelMCPDiscovery()
            current.deviceToolConsent = nil
            current.isLoadingMCPTools = false
            current.resolveSelection(preferred: nil)
            clearMCPTools(scope: "", in: &current)
        } else if let model = current.availableModels.first(where: { $0.id == id }) {
            current.selectedModel = model
        }
    }

    struct DeviceToolConsent: Equatable {
        let chatID: UUID
        let modelID: String
        let scope: String
        let server: String
    }

    func serverToolOffer(for current: LoadedState) -> DeviceToolConsent? {
        guard let model = current.selectedModel, model.isOnDevice,
              model.capabilities.contains(.functionCalling),
              let scope = current.modelCatalogScope, !scope.isEmpty,
              scope == settingsManager.getMCPAuthorizationScope(),
              let url = URLComponents(string: settingsManager.getServerBaseURL().trimmingCharacters(
                  in: .whitespacesAndNewlines
              )),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        let server = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
        return DeviceToolConsent(chatID: current.chatID, modelID: model.id, scope: scope, server: server)
    }

    func allowsServerTools(in current: LoadedState) -> Bool {
        if !current.isDeviceChat { return true }
        guard let consent = current.deviceToolConsent else { return false }
        return consent == serverToolOffer(for: current)
    }

    func setServerTools(_ consent: DeviceToolConsent?) {
        guard case .loaded(let snapshot) = state, snapshot.isDeviceChat,
              snapshot.deviceToolConsent != consent else { return }
        if let consent {
            guard !snapshot.isStreaming, consent == serverToolOffer(for: snapshot) else { return }
        } else {
            cancelActiveStreaming()
            cancelMCPDiscovery()
        }
        guard case .loaded(var current) = state else { return }
        current.deviceToolConsent = consent
        current.isWebSearchToolConfigured = !settingsManager.getWebSearchToolName().isEmpty
        current.isLoadingMCPTools = false
        // Tool availability closures recheck the live chat while estimating the updated context.
        state = .loaded(current)
        clearMCPTools(scope: "", in: &current)
        state = .loaded(current)
        LogManager.info("On-device chat server tools enabled=\(consent != nil)")
        if consent != nil { refreshMCPTools() }
    }
}