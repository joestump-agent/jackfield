//
//  ChatRepositoryFactory.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Builds the chat API clients and repositories the chat flows run through, so the view model and
/// the turn engine share one construction path with the same timeout and skill rules.
struct ChatRepositoryFactory: Sendable {
    // MARK: - Properties

    private let settingsManager: SettingsManagerProtocol
    private let attachmentRepository: AttachmentRepositoryProtocol

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol,
        attachmentRepository: AttachmentRepositoryProtocol
    ) {
        self.settingsManager = settingsManager
        self.attachmentRepository = attachmentRepository
    }

    // MARK: - Construction

    func makeAPIClient(chatID: UUID, streamTimeoutInterval: TimeInterval = 60) -> APIClient {
        APIClient(
            serverBaseURL: settingsManager.getServerBaseURL(),
            apiKey: settingsManager.getAPIKey(),
            customHeaders: settingsManager.getCustomHeaders(),
            chatIDHeaderName: settingsManager.getChatIDHeaderName(),
            chatID: chatID,
            streamTimeoutInterval: streamTimeoutInterval
        )
    }

    /// The repository remembers the attachments it encoded, so make one for each turn and drop it with the turn.
    func makeChatRepository(
        chatID: UUID, generatesImages: Bool = false, includesSkills: Bool = true
    ) -> ChatRepository {
        let skillIds = includesSkills ? settingsManager.getEnabledSkillIds() : []
        // Skill-enabled completions buffer one response while LiteLLM runs the sandbox
        // loop server-side, so they get the same generous timeout as image generation.
        let timeoutInterval: TimeInterval = (generatesImages || !skillIds.isEmpty) ? 600 : 60
        return ChatRepository(
            apiClient: makeAPIClient(chatID: chatID, streamTimeoutInterval: timeoutInterval),
            attachmentRepository: attachmentRepository,
            attachmentParts: AttachmentPartCache(),
            responseModalities: generatesImages ? ["image", "text"] : nil,
            enabledSkillIds: skillIds,
            requestTimeoutInterval: timeoutInterval
        )
    }
}
