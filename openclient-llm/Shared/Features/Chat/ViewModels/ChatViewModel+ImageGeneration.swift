//
//  ChatViewModel+ImageGeneration.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 09/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Image Generation Validation

extension ChatViewModel {
    func validateImageGenerationInput(text: String, attachments: [ChatMessage.Attachment], model: LLMModel) -> Bool {
        guard model.mode == .imageGeneration else { return true }
        let error: ImageGenerationInputError
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            error = .promptRequired
        } else if !attachments.isEmpty && !model.capabilities.contains(.vision) {
            error = .visionRequired
        } else if !attachments.allSatisfy({ $0.type == .image }) {
            error = .imagesOnly
        } else {
            return true
        }
        guard case .loaded(var loadedState) = state else { return false }
        loadedState.errorMessage = error.localizedDescription
        state = .loaded(loadedState)
        scheduleErrorDismiss()
        return false
    }
}
