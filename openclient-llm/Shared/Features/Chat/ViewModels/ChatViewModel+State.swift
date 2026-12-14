//
//  ChatViewModel+State.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 10/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ChatViewModel {
    enum State: Equatable {
        case loading
        case loaded(LoadedState)
    }

    struct LoadedState: Equatable {
        var conversation: Conversation?
        var messages: [ChatMessage] = []
        var inputText: String = ""
        var inputRevision = 0
        var isStreaming: Bool = false
        var responseRevision = 0
        var streamingRevision = 0
        var selectedModel: LLMModel?
        var awaitingDeviceReplacement = false
        var deviceToolConsent: DeviceToolConsent?
        var deviceImageInputAllowed = false
        var availableModels: [LLMModel] = []
        var modelCatalogScope: String?
        var conversationStarters: [ConversationStarter] = []
        var errorMessage: String?
        var systemPrompt: String = ""
        var pendingAttachments: [ChatMessage.Attachment] = []
        var isPreparingAttachment: Bool = false
        var pendingSessionId: UUID = UUID()
        var modelParameters: ModelParameters = .default
        var contextWindowTokens: Int?
        var modelConfiguration: ChatModelConfiguration {
            ChatModelConfiguration(parameters: modelParameters, contextWindowTokens: contextWindowTokens)
        }
        var contextUsage: ContextUsage?
        var speechPlayback: ChatSpeechPlayback = .idle
        var isSpeaking: Bool { speechPlayback != .idle }
        var speakingMessageId: UUID? { speechPlayback.messageID }
        var isRecording: Bool = false
        var isStartingRecording: Bool = false
        var recordingConsent: VoiceConsent?
        var recordingDuration: TimeInterval = 0
        var isTranscribing: Bool = false
        var showTokenUsage: Bool = true
        var ttsModelId: String?
        var transcriptionModelId: String?
        var exportedData: Data?
        var branchedConversation: Conversation?
        var isWebSearchEnabled: Bool = false
        var isWebSearchToolConfigured: Bool = false
        var isBuiltInWebSearchEnabled: Bool = true
        var isSearchingWeb: Bool = false
        var activeToolCallIds: Set<String> = []
        var activeToolNamesById: [String: String] = [:]
        var liveAgentToolCalls: [AgentLiveToolCall] = []
        var pendingAgentRoundUsage: TokenUsage?
        var agentRoundUsages: [UUID: TokenUsage] = [:]
        var showAgentDebugDetails = false
        var imageToolModelNames: [String: String] = [:]
        var isMCPSupported: Bool = false
        var availableMCPTools: [MCPToolInfo] = []
        var availableMCPServers: [MCPServerInfo] = []
        var failedMCPServerIds: Set<String> = []
        var enabledMCPToolIds: Set<String> = []
        var mcpToolPermissions: [String: MCPToolPermission] = [:]
        var mcpDiscoveryScope: String?
        var mcpDiscoveryRevision: Int = 0
        var isLoadingMCPTools: Bool = false
        var mcpToolsError: String?

        var canRetryInterruptedResponse: Bool {
            selectedModel != nil && !isStreaming && !isPreparingAttachment
                && !isStartingRecording && !isRecording && !isTranscribing
        }
    }
}

extension ChatViewModel.LoadedState {
    var isDeviceChat: Bool {
        selectedModel?.isOnDevice == true || awaitingDeviceReplacement
    }

    // New Chat may already have an ID before its first accepted turn.
    var hasTurnToPersist: Bool { !isDeviceChat || !messages.isEmpty }

    var canAttachImages: Bool {
        if isDeviceChat { return deviceImageInputAllowed }
        return selectedModel?.mode != .imageGeneration || selectedModel?.supportsNativeVision == true
    }

    var effectiveSearch: Bool {
        isWebSearchEnabled && (!isDeviceChat || isWebSearchToolConfigured)
    }

    mutating func resolveSelection(preferred: String?, requiresSelection: Bool = false) {
        let saved = conversation?.modelId ?? ""
        let desired = saved.isEmpty ? preferred ?? "" : saved
        awaitingDeviceReplacement = saved.isEmpty && requiresSelection
        if awaitingDeviceReplacement {
            selectedModel = nil
            return
        }
        selectedModel = availableModels.first { $0.id == desired }
            ?? availableModels.first { $0.id == preferred }
            ?? availableModels.first
    }
}

extension ChatViewModel {
    func loadConversation(_ conversation: Conversation) {
        cancelRecording()
        cancelAttachmentPreparation()
        cancelActiveStreaming()
        flushDraft()
        initialFolderID = nil
        guard case .loaded(var loadedState) = state else {
            pendingConversation = conversation
            return
        }
        persistenceBase = conversation
        let refreshingSameChat = loadedState.chatID == conversation.id
        if loadedState.chatID != conversation.id {
            cancelSpeech(in: &loadedState)
        }
        loadedState.conversation = conversation
        loadedState.messages = conversation.messages
        cancelSpeechIfSourceChanged(in: &loadedState)
        loadedState.systemPrompt = conversation.systemPrompt
        loadedState.modelParameters = conversation.modelParameters
        loadedState.contextWindowTokens = conversation.contextWindowTokens
        let wasAwaitingSelection = loadedState.isDeviceChat
        if refreshingSameChat && !LLMModel.isDeviceID(conversation.modelId) {
            reconcilePersistedModel(in: &loadedState)
        } else if conversation.modelId.isEmpty && settingsManager.requiresModelSelection {
            loadedState.resolveSelection(preferred: nil, requiresSelection: true)
        } else if LLMModel.isDeviceID(conversation.modelId) {
            // A retired on-device ID resolves like any unknown ID: the preferred model, then catalog order.
            loadedState.resolveSelection(preferred: getChatPreferencesUseCase.getSelectedModelId())
        } else if wasAwaitingSelection {
            loadedState.resolveSelection(preferred: nil)
        } else if let model = loadedState.availableModels.first(where: { $0.id == conversation.modelId }) {
            loadedState.selectedModel = model
        }
        if wasAwaitingSelection || loadedState.isDeviceChat {
            cancelMCPDiscovery()
            loadedState.deviceToolConsent = nil
            loadedState.isLoadingMCPTools = false
            clearMCPTools(scope: "", in: &loadedState)
        }
        loadedState.errorMessage = nil
        if !refreshingSameChat {
            loadedState.pendingAttachments = []
            loadedState.inputText = ""
            restoreDraft(in: &loadedState)
        }
        loadedState.inputRevision += 1
        refreshContextUsage(in: &loadedState)
        state = .loaded(loadedState)
        if wasAwaitingSelection || loadedState.isDeviceChat { refreshToolsAfterModelChange(in: loadedState) }
    }
}
