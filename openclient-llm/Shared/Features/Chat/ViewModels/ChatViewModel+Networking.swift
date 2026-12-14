//
//  ChatViewModel+Networking.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 04/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ChatViewModel.LoadedState {
    var chatID: UUID { conversation?.id ?? pendingSessionId }
}

extension ChatViewModel {
    func makeChatAPIClient(chatID: UUID, streamTimeoutInterval: TimeInterval = 60) -> APIClient {
        APIClient(
            serverBaseURL: settingsManager.getServerBaseURL(),
            apiKey: settingsManager.getAPIKey(),
            customHeaders: settingsManager.getCustomHeaders(),
            chatIDHeaderName: settingsManager.getChatIDHeaderName(),
            chatID: chatID,
            streamTimeoutInterval: streamTimeoutInterval
        )
    }

    func makeChatRepository(
        chatID: UUID, generatesImages: Bool = false, includesSkills: Bool = true
    ) -> ChatRepository {
        let skillIds = includesSkills ? settingsManager.getEnabledSkillIds() : []
        // Skill-enabled completions buffer one response while LiteLLM runs the sandbox
        // loop server-side, so they get the same generous timeout as image generation.
        let timeoutInterval: TimeInterval = (generatesImages || !skillIds.isEmpty) ? 600 : 60
        return ChatRepository(
            apiClient: makeChatAPIClient(chatID: chatID, streamTimeoutInterval: timeoutInterval),
            attachmentRepository: attachmentRepository,
            responseModalities: generatesImages ? ["image", "text"] : nil,
            enabledSkillIds: skillIds,
            requestTimeoutInterval: timeoutInterval
        )
    }

    func makeImageGenerationUseCase(chatID: UUID) -> any GenerateImageUseCaseProtocol {
        generateImageUseCase ?? GenerateImageUseCase(
            repository: ImageGenerationRepository(apiClient: makeChatAPIClient(chatID: chatID)),
            attachmentRepository: attachmentRepository
        )
    }

    func makeChatRepository(
        for context: SendMessageContext, summary: Bool = false
    ) throws -> any ChatRepositoryProtocol {
        let model = context.selectedModel
        guard model.id == context.modelId else { throw CancellationError() }
        return makeChatRepository(
            chatID: context.chatID, generatesImages: !summary && model.supportsNativeImageGeneration,
            includesSkills: !summary
        )
    }

    func makeCompactionUseCase(for context: SendMessageContext) throws -> any CompactConversationUseCaseProtocol {
        try compactConversationUseCase ?? CompactConversationUseCase(
            repository: makeChatRepository(for: context, summary: true), attachmentRepository: attachmentRepository
        )
    }
}
