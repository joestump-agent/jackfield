//
//  ModelsPage+Customization.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//
import SwiftUI

// Models Page — Customization
//
// The Customization section of Settings > Models > Customization: the chat-capable models that
// can run customization calls, plus None, which turns customization off. Rows, selection marks
// and the section header follow the neighboring Models page sections.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

extension ModelsPage {
    // MARK: - Sections

    /// The Customization section of Settings > Models > Customization: the chat-capable models
    /// and None, which turns customization off.
    @ViewBuilder
    func customizationSections(_ loadedState: ModelsViewModel.LoadedState) -> some View {
        let chatModels = loadedState.models.filter(\.isCustomizationChoice)
        Section {
            ForEach(chatModels) { model in
                HStack(spacing: 0) {
                    audioModelRow(
                        model,
                        selectedId: loadedState.selectedCustomizationModelId,
                        symbol: "wand.and.stars"
                    ) {
                        sendEvent(.customizationModelSelected(model.id))
                    }
#if os(iOS)
                    .buttonStyle(.plain)
#endif
                    modelInfoButton(model, serverBaseURL: loadedState.serverBaseURL)
                }
            }
            customizationNoneRow(isSelected: loadedState.selectedCustomizationModelId == nil) {
                sendEvent(.customizationModelSelected(nil))
            }
        } header: {
            modelSectionHeader(
                String(localized: "Customization Model"),
                systemImage: "wand.and.stars",
                count: chatModels.count
            )
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "The customization model writes metadata and proposes session starters."))
                Text(String(localized: "None turns customization off and keeps the static starters."))
            }
        }
    }
}

// MARK: - Private

private extension ModelsPage {
    func customizationNoneRow(isSelected: Bool, onSelect: @escaping () -> Void) -> some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                Image(systemName: "wand.and.stars")
                    .resizable()
                    .scaledToFit()
                    .padding(6)
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "None"))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(String(localized: "Customization stays off"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.appAccent)
                        .font(.body.weight(.semibold))
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
#if os(macOS)
        .buttonStyle(.borderless)
#endif
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Preview

#Preview {
    ModelsCatalogPage(
        viewModel: ModelsViewModel(state: .loaded(.init(
            models: [
                LLMModel(id: "gpt-5.2", providerName: "OpenAI"),
                LLMModel(id: "llama3.2", provider: .local, providerName: "Ollama"),
                LLMModel(id: "voice-a", mode: .realtime)
            ],
            selectedCustomizationModelId: "llama3.2"
        ))),
        presentation: ModelsPagePresentation()
    ) { loadedState in
        if let loadedState {
            let modelsPage = ModelsPage(
                sendEvent: { _ in }, presentation: .init(), isPlayingVoicePreview: { _ in false }
            )
            modelsPage.customizationSections(loadedState)
        }
    }
}
