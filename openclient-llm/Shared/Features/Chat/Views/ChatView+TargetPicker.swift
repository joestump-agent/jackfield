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

/// The menu in the chat's title area while the chat is empty: one picker with Models and Agents
/// sections. Once the chat has a message, the title area becomes a non-interactive session title.
/// In an empty chat, model-to-model switches in place, with the `PendingModelSwitch` confirmation;
/// choosing an agent starts a new chat, and choosing a model from an agent chat also starts a new
/// chat. Models and agents are one single-choice list: the one checkmark is on the chat's target,
/// whichever kind it is.
extension ChatView {
    @ViewBuilder
    func targetPicker() -> some View {
        if !session.isEmptyChat {
            let title = session.navigationTitle.isEmpty
                ? session.chatTarget?.displayName ?? String(localized: "No Model")
                : session.navigationTitle
            LockedSessionTitleView(title: title)
        } else {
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
                        if session.chatTarget?.isSelected(model) == true {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(session.chatTarget?.isSelected(model) == true ? .isSelected : [])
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
                        Text(agent.displayName)
                        if session.chatTarget?.isSelected(agent) == true {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(session.chatTarget?.isSelected(agent) == true ? .isSelected : [])
                if case .a2a(let record) = agent, pickerAgents.needsSignIn(agent) {
                    Button {
                        pickerAgents.signInTapped(for: agent)
                    } label: {
                        HStack {
                            Text(String(localized: "Sign In to \(agent.displayName)"))
                            if pickerAgents.signingInAgentID == record.id {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(pickerAgents.signingInAgentID != nil)
                }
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

    /// In an empty chat, model to model switches in place, with the confirmation a chat awaiting its
    /// first model choice asks for. From an agent chat it starts a new model chat with that model.
    func selectModel(_ model: LLMModel) {
        guard !session.isPickerDisabled else { return }
        let selection = ChatTargetSwitch.selectModel(from: session, model)
        session = selection.session
        pendingModelSwitch = selection.pending
        ChatLastTargetStore.shared.save(.model)
        if let opened = selection.opened { onTargetSwitched?(opened) }
    }

    /// In an empty chat, choosing an agent starts a new chat; its A2A context is created by the
    /// first message. Picking an agent turns private off, as agent chats have no private state.
    func selectAgent(_ agent: ChatTargetAgent) {
        guard !session.isPickerDisabled else { return }
        session = ChatTargetSwitch.selectAgent(agent, from: session, owner: agentChatsOwner)
        if case .a2a(let a2aAgent) = agent {
            ChatLastTargetStore.shared.save(.agent(A2AAgentSummary(a2a: a2aAgent)))
        }
        if let agentChat = session.agentSession {
            onTargetSwitched?(ChatTargetSwitch.openedChat(forAgentChat: agentChat))
        }
    }

    func confirmModelSwitch(_ pending: PendingModelSwitch) {
        ChatTargetSwitch.confirmModelSwitch(pending, in: session)
    }
}

struct LockedSessionTitleView: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(.poppins(.semiBold, size: 17, relativeTo: .headline))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: 200, alignment: .leading)
            .accessibilityLabel(title)
    }
}

#Preview("Locked session title") {
    LockedSessionTitleView(
        title: "A session title that is too long to fit in the available toolbar space"
    )
    .frame(width: 200)
}

// MARK: - PendingModelSwitch

/// A model switch a chat awaiting its first model choice confirms before it lands.
struct PendingModelSwitch {
    let chatID: UUID
    let model: LLMModel
}

/// The chat a switch to another kind of chat opened: the conversation it runs on, and its agent
/// when it is an agent chat. The root opens it, so the chat on screen is the one the drawer, New
/// Chat and the chat's identity name.
struct ChatTargetSwitchOpenedChat: Equatable {
    let conversation: Conversation
    let agent: A2AAgentSummary?
}

/// What a model choice leaves the shell with: the session to render, the switch a chat awaiting
/// its first model choice still confirms, and the chat a switch from an agent chat opened.
struct ChatTargetSwitchSelection {
    var session: AnyChatSession
    var pending: PendingModelSwitch?
    var opened: ChatTargetSwitchOpenedChat?
}

// MARK: - ChatTargetSwitch

/// The picker's switching rules, decoupled from the view: what each choice does to the session
/// the shell renders, and the confirmation a chat awaiting its first model choice asks for.
/// Targets can change only while the picker is enabled. Model to model switches in place;
/// choosing an agent starts a new chat; choosing a model from an agent chat also starts a new
/// chat.
enum ChatTargetSwitch {
    /// What a model choice leaves the shell with: the session to render, the pending switch when
    /// the chat is awaiting its first model choice, and the chat a switch from an agent chat
    /// opened.
    static func selectModel(
        from session: AnyChatSession, _ model: LLMModel
    ) -> ChatTargetSwitchSelection {
        guard !session.isPickerDisabled else { return ChatTargetSwitchSelection(session: session) }
        switch session {
        case .model(let modelSession):
            if modelSession.isAwaitingModelSelection,
               case .loaded(let loadedState) = modelSession.viewModel.state {
                return ChatTargetSwitchSelection(
                    session: session, pending: PendingModelSwitch(chatID: loadedState.chatID, model: model)
                )
            }
            modelSession.viewModel.send(.modelSelected(model))
            return ChatTargetSwitchSelection(session: session)
        case .agent:
            let conversation = Conversation(modelId: model.id)
            let newSession: AnyChatSession = .model(ModelChatSession(ChatViewModel(conversation: conversation)))
            SaveSelectedModelUseCase().execute(modelId: model.id)
            return ChatTargetSwitchSelection(
                session: newSession, opened: ChatTargetSwitchOpenedChat(conversation: conversation, agent: nil)
            )
        }
    }

    /// The chat an agent chat the picker opened runs on: its own conversation, whose reserved id
    /// names the agent the way a saved agent chat's does.
    static func openedChat(forAgentChat chat: AgentChatSession) -> ChatTargetSwitchOpenedChat {
        ChatTargetSwitchOpenedChat(
            conversation: Conversation(
                id: chat.conversationID, modelId: Conversation.agentModelID(for: chat.agent.id)
            ),
            agent: chat.agent
        )
    }

    /// In an empty chat, choosing an agent starts a new chat; its A2A context is created by the
    /// first message. Picking an agent turns private off, as agent chats have no private state.
    /// The chat goes through the owner of the open agent chats when there is one, so it is kept,
    /// capped, and released like any other.
    static func selectAgent(
        _ agent: ChatTargetAgent, from currentSession: AnyChatSession,
        owner: A2AOpenChatsViewModel? = nil
    ) -> AnyChatSession {
        guard !currentSession.isPickerDisabled else { return currentSession }
        switch agent {
        case .a2a(let a2aAgent):
            let agentSummary = A2AAgentSummary(a2a: a2aAgent)
            let store = A2AAgentStore.shared
            let engine = A2ATurnEngine(
                agent: agentSummary,
                a2aRepository: store.repository(for: a2aAgent),
                isSignedIn: { store.isSignedIn(a2aAgent) }
            )
            let session = AgentChatSession(ChatViewModel(turnEngine: engine), engine: engine, agent: agentSummary)
            owner?.adopt(session)
            owner?.markVisible(session)
            return .agent(session)
        }
    }

    /// Applies a confirmed model switch to the chat that asked for it.
    static func confirmModelSwitch(_ pending: PendingModelSwitch, in session: AnyChatSession) {
        guard !session.isPickerDisabled else { return }
        guard let modelViewModel = session.modelViewModel,
              case .loaded(let current) = modelViewModel.state,
              current.chatID == pending.chatID else { return }
        modelViewModel.send(.modelSelected(pending.model))
    }
}
