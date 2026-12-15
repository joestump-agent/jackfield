//
//  ChatView+ModelSelector.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 03/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit

// MARK: - Model Selector

extension ChatView {
    @ViewBuilder
    func modelSelector(using viewModel: ChatViewModel) -> some View {
        if case .loaded(let loadedState) = viewModel.state,
           !loadedState.availableModels.isEmpty {
            let availableModels = loadedState.availableModels
            let selectedModel = loadedState.selectedModel
            Menu {
                modelChoices(availableModels, in: loadedState)
            } label: {
                HStack(spacing: 4) {
                    Text(
                        selectedModel?.displayName
                        ?? String(localized: "No Model")
                    )
                    .font(.poppins(.semiBold, size: 17, relativeTo: .headline))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 200)

#if os(iOS)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
#endif
                }
            }
            .disabled(loadedState.isStreaming || loadedState.isRecording || loadedState.isStartingRecording
                || loadedState.isTranscribing)
            .popoverTip(availableModels.count > 1 ? AppTips.modelSelector : nil)
        }
    }

    private func modelChoices(_ models: [LLMModel], in current: ChatViewModel.LoadedState) -> some View {
        ForEach(models) { model in
            Button {
                AppTips.modelSelector.invalidate(reason: .actionPerformed)
                if current.awaitingModelSelection {
                    pendingModelSwitch = PendingModelSwitch(chatID: current.chatID, model: model)
                } else {
                    viewModel.send(.modelSelected(model))
                }
            } label: {
                HStack {
                    Text(model.displayName)
                    if model == current.selectedModel {
                        Image(systemName: "checkmark").accessibilityHidden(true)
                    }
                }
            }
            .accessibilityAddTraits(model == current.selectedModel ? .isSelected : [])
        }
    }

    struct PendingModelSwitch {
        let chatID: UUID
        let model: LLMModel
    }

    func confirmModelSwitch(_ pending: PendingModelSwitch) {
        guard case .loaded(let current) = viewModel.state, current.chatID == pending.chatID else { return }
        viewModel.send(.modelSelected(pending.model))
    }
}
