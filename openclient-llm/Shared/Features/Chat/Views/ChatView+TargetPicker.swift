//
//  ChatView+TargetPicker.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 03/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit

// MARK: - Target Picker

/// The menu in the chat's title area: one picker with a Models section and an Agents section.
/// Model to model switches in place, with the `PendingModelSwitch` confirmation; choosing an
/// agent always starts a new chat, and choosing a model from an agent chat also starts a new
/// chat. In an empty chat, either choice just sets the target.
extension ChatView {
    @ViewBuilder
    func targetPicker() -> some View {
        Menu {
            Section(String(localized: "Models")) {
                modelChoices
            }
            if pickerAgents.isSectionVisible {
                Section(String(localized: "Agents")) {
                    agentChoices
                }
            }
        } label: {
            pickerLabel
        }
        .disabled(session.isPickerDisabled)
        .popoverTip(session.availableModels.count > 1 ? AppTips.modelSelector : nil)
    }

    var pickerLabel: some View {
        HStack(spacing: 4) {
            Text(
                session.chatTarget?.displayName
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

    @ViewBuilder
    var modelChoices: some View {
        if session.availableModels.isEmpty {
            Text(String(localized: "No Models"))
                .foregroundStyle(.secondary)
        } else {
            ForEach(session.availableModels) { model in
                Button {
                    AppTips.modelSelector.invalidate(reason: .actionPerformed)
                    selectModel(model)
                } label: {
                    HStack {
                        Text(model.displayName)
                        if model == session.selectedModel {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(model == session.selectedModel ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    var agentChoices: some View {
        switch pickerAgents.state {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(String(localized: "Loading Agents"))
                    .foregroundStyle(.secondary)
            }
        case .loaded(let agents) where agents.isEmpty:
            Text(String(localized: "No Agents"))
                .foregroundStyle(.secondary)
        case .loaded(let agents):
            ForEach(agents) { agent in
                Button {
                    selectAgent(agent)
                } label: {
                    HStack {
                        Text(agent.name)
                        if session.chatTarget == .agent(agent) {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(session.chatTarget == .agent(agent) ? .isSelected : [])
            }
        case .signedOut:
            Button {
                pickerAgents.signInTapped()
            } label: {
                Label(String(localized: "Sign In to kagent"), systemImage: "person.crop.circle")
            }
        case .failed(let message):
            Text(verbatim: message)
                .foregroundStyle(.secondary)
            Button(String(localized: "Try Again")) {
                pickerAgents.load(force: true)
            }
        case .unconfigured:
            EmptyView()
        }
    }

    // MARK: - Switching

    /// Model to model switches in place, with the confirmation a chat awaiting its first model
    /// choice asks for. From an agent chat it starts a new model chat with that model.
    func selectModel(_ model: LLMModel) {
        switch session {
        case .model(let modelSession):
            if modelSession.isAwaitingModelSelection,
               case .loaded(let loadedState) = modelSession.viewModel.state {
                pendingModelSwitch = PendingModelSwitch(chatID: loadedState.chatID, model: model)
            } else {
                modelSession.viewModel.send(.modelSelected(model))
            }
        case .agent:
            startNewModelChat(with: model)
        }
        ChatLastTargetStore.shared.save(.model)
    }

    /// Choosing an agent always starts a new chat; its kagent session is created by the first
    /// message. Picking an agent turns private off, as agent chats have no private state.
    func selectAgent(_ agent: KagentAgentSummary) {
        session = .agent(KagentChatSession(KagentChatViewModel(agent: agent)))
        ChatLastTargetStore.shared.save(.agent(agent))
    }

    /// A new model chat opened with `model`, as choosing a model from an agent chat does.
    private func startNewModelChat(with model: LLMModel) {
        let conversation = Conversation(modelId: model.id)
        session = .model(ModelChatSession(ChatViewModel(conversation: conversation)))
        SaveSelectedModelUseCase().execute(modelId: model.id)
    }

    struct PendingModelSwitch {
        let chatID: UUID
        let model: LLMModel
    }

    func confirmModelSwitch(_ pending: PendingModelSwitch) {
        guard let modelViewModel = session.modelViewModel,
              case .loaded(let current) = modelViewModel.state,
              current.chatID == pending.chatID else { return }
        modelViewModel.send(.modelSelected(pending.model))
    }
}
