//
//  ChatViewModel+Event.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ChatViewModel {
    enum Event {
        case viewAppeared
        case viewDisappeared
        case conversationLoaded(Conversation)
        case inputChanged(String)
        case sendTapped
        case stopStreamingTapped
        case suggestionTapped(String)
        case modelSelected(LLMModel)
        case systemPromptChanged(String)
        case attachmentAdded(data: Data, fileName: String, type: ChatMessage.AttachmentType)
        case attachmentRemoved(UUID)
        case imagesSelected([ImageInput])
        case itemsDropped([AttachmentInput])
        case itemsPasted([AttachmentInput])
        case imageReattached(messageId: UUID, attachmentId: UUID)
        /// Attaches, replaces or removes the chat's coding folder; nil removes it.
        case codingFolderAttached(URL?)
        case modelParametersChanged(ModelParameters)
        case contextWindowChanged(Int?)
        case modelConfigurationChanged(ChatModelConfiguration)
        case speakMessageTapped(ChatMessage)
        case stopSpeakingTapped(UUID)
        case pauseSpeakingTapped(UUID)
        case resumeSpeakingTapped(UUID)
        case startRecordingTapped
        case stopRecordingTapped
        case cancelRecordingTapped
        case exportConversation
        case exportDataConsumed
        case regenerateLastResponse
        case retryInterruptedResponse(UUID)
        case editMessage(id: UUID, newContent: String)
        case forkFromMessage(UUID)
        case branchedConversationConsumed
        case webSearchToggled
        case mcpButtonTapped, mcpToolsRefreshed
        case mcpToolToggled(toolId: String, enabled: Bool)
        case mcpToolsToggled(toolIds: [String], enabled: Bool)
        case mcpToolPermissionChanged(toolId: String, permission: MCPToolPermission)
        case mcpToolsPermissionChanged(toolIds: [String], permission: MCPToolPermission)
        case mcpAuthorizationDecision(batchId: UUID, requestId: UUID, decision: MCPToolAuthorizationDecision)
        case mcpAuthorizationSubmitted(batchId: UUID)
        case mcpAuthorizationDismissed(batchId: UUID)
        case userQuestionSubmitted(questionId: UUID, text: String)
        case userQuestionDismissed(questionId: UUID)
        case toggleFavourite(UUID)
        case regenerateCustomizationTapped
    }
}
