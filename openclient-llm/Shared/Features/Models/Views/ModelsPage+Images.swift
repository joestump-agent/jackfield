//
//  ModelsPage+Images.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import SwiftUI

extension ModelsPage {
    // MARK: - Sections

    /// The Image and Vision section of Settings > Models > Images.
    func imageSections(_ loadedState: ModelsViewModel.LoadedState) -> some View {
        ImageAndVisionSection(loadedState: loadedState, sendEvent: sendEvent)
    }
}

// MARK: - Preview

#Preview {
    ModelsCatalogPage(
        viewModel: ModelsViewModel(state: .loaded(.init(
            models: [
                LLMModel(id: "gpt-5.2", capabilities: [.vision]),
                LLMModel(id: "gpt-image-2", mode: .imageGeneration)
            ],
            selectedVisionModelId: "gpt-5.2"
        ))),
        presentation: ModelsPagePresentation()
    ) { loadedState in
        if let loadedState {
            let modelsPage = ModelsPage(
                sendEvent: { _ in }, presentation: .init(), isPlayingVoicePreview: { _ in false }
            )
            modelsPage.imageSections(loadedState)
        }
    }
}
