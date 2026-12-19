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
        repositoryFactory.makeAPIClient(chatID: chatID, streamTimeoutInterval: streamTimeoutInterval)
    }

    func makeChatRepository(
        chatID: UUID, generatesImages: Bool = false, includesSkills: Bool = true
    ) -> ChatRepository {
        repositoryFactory.makeChatRepository(
            chatID: chatID, generatesImages: generatesImages, includesSkills: includesSkills
        )
    }
}
