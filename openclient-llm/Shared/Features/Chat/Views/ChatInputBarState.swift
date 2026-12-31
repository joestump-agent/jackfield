//
//  ChatInputBarState.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct ChatInputBarState: Equatable {
    let selectedModel: LLMModel?
    let contextUsage: ContextUsage?
    let isStreaming: Bool
    let isRecording: Bool
    let isStartingRecording: Bool
    let recordingDuration: TimeInterval
    let isTranscribing: Bool
    let isSearchingWeb: Bool
    let activeToolCallIds: Set<String>
    let activeToolNamesById: [String: String]
    let mcpToolDisplayNames: [String: String]
    let imageToolModelNames: [String: String]
    let isWebSearchEnabled: Bool
    let isWebSearchToolConfigured: Bool
    let isBuiltInWebSearchEnabled: Bool
    let isPreparingAttachment: Bool
    let hasPendingAttachments: Bool
    let hasTranscriptionModel: Bool
    let availableMCPToolIds: Set<String>
    let enabledMCPToolIds: Set<String>

    let canAttachImages: Bool
    let showsServerTools: Bool
    /// The folder attached to the chat for coding tools, with its full path.
    let attachedWorkspacePath: String?
    /// Whether the folder can still be attached, replaced or removed: the chat has no message yet.
    let canChangeAttachedWorkspace: Bool
    /// Whether the attached folder can no longer be found on this Mac.
    let isAttachedWorkspaceMissing: Bool
    /// Whether the attached folder's project instructions are sent to the model.
    let hasWorkspaceInstructions: Bool
    let canAttachFolder: Bool

    var canUseChatActions: Bool {
        selectedModel?.mode != .imageGeneration
    }

    init(loadedState: ChatViewModel.LoadedState) {
        selectedModel = loadedState.selectedModel
        canAttachImages = loadedState.canAttachImages
        showsServerTools = !loadedState.awaitingModelSelection
        attachedWorkspacePath = loadedState.attachedWorkspacePath
        canChangeAttachedWorkspace = loadedState.canChangeAttachedWorkspace
        isAttachedWorkspaceMissing = loadedState.attachedWorkspacePath != nil && loadedState.attachedWorkspace == nil
        hasWorkspaceInstructions = loadedState.workspaceInstructions?.text != nil
        canAttachFolder = DesktopCodingTools.isSupported && loadedState.canChangeAttachedWorkspace
        contextUsage = loadedState.contextUsage
        isStreaming = loadedState.isStreaming
        isRecording = loadedState.isRecording
        isStartingRecording = loadedState.isStartingRecording
        recordingDuration = loadedState.recordingDuration
        isTranscribing = loadedState.isTranscribing
        isSearchingWeb = loadedState.isSearchingWeb
        activeToolCallIds = loadedState.activeToolCallIds
        activeToolNamesById = loadedState.activeToolNamesById
        imageToolModelNames = loadedState.imageToolModelNames.mapValues {
            MCPDisplayText.sanitize(
                LLMModel.serverWireID(for: $0), fallback: String(localized: "Image model"), maximumLength: 160
            )
        }
        isWebSearchEnabled = loadedState.isWebSearchEnabled && loadedState.isBuiltInWebSearchEnabled
            && !loadedState.awaitingModelSelection
        isWebSearchToolConfigured = loadedState.isWebSearchToolConfigured
        isBuiltInWebSearchEnabled = loadedState.isBuiltInWebSearchEnabled
        isPreparingAttachment = loadedState.isPreparingAttachment
        hasPendingAttachments = !loadedState.pendingAttachments.isEmpty
        hasTranscriptionModel = loadedState.transcriptionModelId != nil
        enabledMCPToolIds = loadedState.enabledMCPToolIds
        availableMCPToolIds = Set(loadedState.availableMCPTools.compactMap { tool in
            guard tool.isInputSchemaSupported,
                  !loadedState.failedMCPServerIds.contains(tool.serverId) else { return nil }
            return tool.id
        })
        mcpToolDisplayNames = loadedState.availableMCPTools.reduce(into: [:]) { names, tool in
            names[tool.prefixedName] = tool.chatDisplayName
        }
    }
}
