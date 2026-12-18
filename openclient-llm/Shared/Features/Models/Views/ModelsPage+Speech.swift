//
//  ModelsPage+Speech.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import SwiftUI

extension ModelsPage {
    // MARK: - Sections

    /// The Text to Speech, Realtime and Speech to Text sections of Settings > Models > Speech.
    @ViewBuilder
    func speechSections(_ loadedState: ModelsViewModel.LoadedState) -> some View {
        audioSection(
            String(localized: "Text to Speech"), systemImage: "waveform",
            models: loadedState.models.filter { $0.mode == .audioSpeech },
            footer: "Choose the model and voice used to read text aloud."
        ) { model in
            ttsModelRow(model, loadedState: loadedState)
        }
        audioSection(
            String(localized: "Realtime"), systemImage: "waveform",
            models: loadedState.models.filter { $0.mode == .realtime },
            footer: "Choose a default model for live audio."
        ) { model in
            HStack(spacing: 0) {
                audioModelRow(model, selectedId: loadedState.selectedRealtimeModelId, symbol: "waveform") {
                    sendEvent(.realtimeModelTapped(model))
                }
#if os(iOS)
                .buttonStyle(.plain)
#endif
                modelInfoButton(model, serverBaseURL: loadedState.serverBaseURL)
            }
        }
        audioSection(
            String(localized: "Speech to Text"), systemImage: "waveform.badge.mic",
            models: loadedState.models.filter { $0.mode == .audioTranscription },
            footer: "Choose Apple speech recognition or a server model to turn your recordings into text."
        ) { model in
            audioModelRow(model, selectedId: loadedState.selectedSTTModelId, symbol: "waveform.badge.mic") {
                sendEvent(.sttModelTapped(model))
            }
        }
    }
}

// MARK: - Private

private extension ModelsPage {
    @ViewBuilder
    func audioSection<Row: View>(
        _ title: String,
        systemImage: String,
        models: [LLMModel],
        footer: LocalizedStringResource,
        @ViewBuilder row: @escaping (LLMModel) -> Row
    ) -> some View {
        if !models.isEmpty {
            Section {
                ForEach(models, content: row)
            } header: {
                modelSectionHeader(title, systemImage: systemImage, count: models.count)
            } footer: {
                Text(footer)
            }
        }
    }
}

// MARK: - Preview

#Preview("Realtime") {
    ModelsCatalogPage(
        viewModel: ModelsViewModel(state: .loaded(.init(
            models: [
                LLMModel(id: "voice-a", mode: .realtime, providerName: "OpenAI"),
                LLMModel(id: "voice-b", mode: .realtime, providerName: "Azure")
            ],
            selectedRealtimeModelId: "voice-b"
        ))),
        presentation: ModelsPagePresentation()
    ) { loadedState in
        if let loadedState {
            let modelsPage = ModelsPage(
                sendEvent: { _ in }, presentation: .init(), isPlayingVoicePreview: { _ in false }
            )
            modelsPage.speechSections(loadedState)
        }
    }
}
