//
//  ChatViewModel+State.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 10/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// A transient activity row for agent-loop notices. It deliberately lives outside `messages`, so neither persistence
/// nor conversation backup can store a runway warning as a user or assistant message.
struct AgentTranscriptNotice: Equatable, Identifiable {
    let id: UUID
    let text: String
    let symbolName: String
    let afterMessageID: UUID?

    init(text: String, symbolName: String = "info.circle", afterMessageID: UUID? = nil) {
        self.id = UUID()
        self.text = text
        self.symbolName = symbolName
        self.afterMessageID = afterMessageID
    }
}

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
        /// The user cleared the default model, so this chat has no model and no server tools until they choose one.
        var awaitingModelSelection = false
        var availableModels: [LLMModel] = []
        var modelCatalogScope: String?
        /// The server has not answered yet: the models are the last known ones, or none.
        var isModelCatalogPending = false
        /// Why the server's models could not be loaded when they were last asked for.
        var modelCatalogError: String?
        var conversationStarters: [ConversationStarter] = []
        var errorMessage: String?
        var systemPrompt: String = ""
        var pendingAttachments: [ChatMessage.Attachment] = []
        var isPreparingAttachment: Bool = false
        /// The folder attached to this chat for coding tools. Only this Mac knows the path: it stays
        /// out of the conversation, so it is never synced or backed up.
        var attachedWorkspacePath: String?
        /// The attached folder's project instructions, loaded when the folder is attached or restored.
        var workspaceInstructions: DesktopWorkspaceInstructions?
        /// The attached folder's environment. Its git state is read when a turn starts.
        var workspaceEnvironment: DesktopWorkspaceEnvironment?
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
        var agentNotices: [AgentTranscriptNotice] = []
        var didReportBudgetExhaustion = false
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
    var attachedWorkspace: DesktopWorkspace? {
        DesktopWorkspace.fromSavedPath(attachedWorkspacePath)
    }

    /// The folder can still be attached, replaced or removed: the chat holds no message, so no turn
    /// has run against the folder and the transcript does not depend on it.
    var canChangeAttachedWorkspace: Bool {
        messages.isEmpty && !isStreaming
    }

    var canAttachImages: Bool {
        guard !awaitingModelSelection else { return false }
        return selectedModel?.mode != .imageGeneration || selectedModel?.supportsNativeVision == true
    }

    /// Why the chat can be read but not written to: none of the server's models is ready for it.
    var modelUnavailableReason: String? {
        guard selectedModel == nil, !awaitingModelSelection else { return nil }
        if isModelCatalogPending {
            return String(localized: "Loading models. You can send a message once they are loaded.")
        }
        return modelCatalogError.map {
            String(localized: "You can't send a message because the models couldn't be loaded. \($0)")
        }
    }

    mutating func resolveSelection(preferred: String?, requiresSelection: Bool = false) {
        let saved = conversation?.modelId ?? ""
        let desired = saved.isEmpty ? preferred ?? "" : saved
        awaitingModelSelection = saved.isEmpty && requiresSelection
        if awaitingModelSelection {
            selectedModel = nil
            return
        }
        selectedModel = availableModels.first { $0.id == desired }
        // The last known models may be out of date: only the server's answer can say that this one is gone.
        guard selectedModel == nil, !isModelCatalogPending || desired.isEmpty else { return }
        selectedModel = availableModels.first { $0.id == preferred } ?? availableModels.first
    }

    /// Selects the model a chat was saved with, or keeps the current one when the server does not list it.
    mutating func selectSavedModel(id: String) {
        if let model = availableModels.first(where: { $0.id == id }) {
            selectedModel = model
        } else if isModelCatalogPending {
            selectedModel = nil
        }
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
            speechAudioCache.removeAll()
        }
        loadedState.conversation = conversation
        loadedState.messages = conversation.messages
        loadedState.agentNotices = []
        loadedState.didReportBudgetExhaustion = false
        cancelSpeechIfSourceChanged(in: &loadedState)
        loadedState.systemPrompt = conversation.systemPrompt
        loadedState.modelParameters = conversation.modelParameters
        loadedState.contextWindowTokens = conversation.contextWindowTokens
        let wasAwaitingSelection = loadedState.awaitingModelSelection
        if refreshingSameChat && !LLMModel.isDeviceID(conversation.modelId) {
            reconcilePersistedModel(in: &loadedState)
        } else if conversation.modelId.isEmpty && settingsManager.requiresModelSelection {
            loadedState.resolveSelection(preferred: nil, requiresSelection: true)
        } else if LLMModel.isDeviceID(conversation.modelId) {
            // A retired on-device ID resolves like any unknown ID: the preferred model, then catalog order.
            loadedState.resolveSelection(preferred: getChatPreferencesUseCase.getSelectedModelId())
        } else if wasAwaitingSelection {
            loadedState.resolveSelection(preferred: nil)
        } else {
            loadedState.selectSavedModel(id: conversation.modelId)
        }
        if wasAwaitingSelection || loadedState.awaitingModelSelection {
            cancelMCPDiscovery()
            loadedState.isLoadingMCPTools = false
            clearMCPTools(scope: "", in: &loadedState)
        }
        loadedState.errorMessage = nil
        if !refreshingSameChat {
            loadedState.pendingAttachments = []
            loadedState.inputText = ""
            restoreDraft(in: &loadedState)
            restoreAttachedWorkspace(in: &loadedState)
        }
        loadedState.inputRevision += 1
        refreshContextUsage(in: &loadedState)
        state = .loaded(loadedState)
        if !refreshingSameChat { loadDraft() }
        if wasAwaitingSelection || loadedState.awaitingModelSelection { refreshToolsAfterModelChange(in: loadedState) }
        onChatLoaded?()
    }
}
