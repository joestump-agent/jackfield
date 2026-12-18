//
//  ModelsPage+Chat.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import SwiftUI

extension ModelsPage {
    // MARK: - Sections

    /// The Local and Cloud sections of Settings > Models > Chat: the chat models and the default.
    @ViewBuilder
    func chatSections(_ loadedState: ModelsViewModel.LoadedState) -> some View {
        let generalModels = loadedState.models.filter {
            $0.mode != .audioSpeech && $0.mode != .audioTranscription && $0.mode != .realtime
        }
        chatSection(
            String(localized: "Local"), systemImage: "desktopcomputer",
            models: generalModels.filter { $0.provider == .local }, loadedState: loadedState
        )
        chatSection(
            String(localized: "Cloud"), systemImage: "cloud",
            models: generalModels.filter { $0.provider == .cloud }, loadedState: loadedState
        )
    }
}

// MARK: - Private

private extension ModelsPage {
    @ViewBuilder
    func chatSection(
        _ title: String,
        systemImage: String,
        models: [LLMModel],
        loadedState: ModelsViewModel.LoadedState
    ) -> some View {
        if !models.isEmpty {
            Section {
                ForEach(models) { model in
                    modelRow(model, loadedState: loadedState)
                }
            } header: {
                modelSectionHeader(title, systemImage: systemImage, count: models.count)
            }
        }
    }
}

// MARK: - Preview

#Preview {
    ModelsCatalogPage(
        viewModel: ModelsViewModel(state: .loaded(.init(
            models: [
                LLMModel(id: "llama3.2", capabilities: [.vision, .thinking, .functionCalling], providerName: "Ollama"),
                LLMModel(id: "gpt-5.2", provider: .cloud, providerName: "OpenAI"),
                LLMModel(id: "voice-a", mode: .realtime)
            ],
            selectedModelId: "llama3.2"
        ))),
        presentation: ModelsPagePresentation()
    ) { loadedState in
        if let loadedState {
            let modelsPage = ModelsPage(
                sendEvent: { _ in }, presentation: .init(), isPlayingVoicePreview: { _ in false }
            )
            modelsPage.chatSections(loadedState)
        }
    }
}
