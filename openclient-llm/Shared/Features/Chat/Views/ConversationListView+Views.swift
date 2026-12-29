//
//  ConversationListView+Views.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 25/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension ConversationListView {
    func regenerateCustomization(_ conversation: Conversation) {
        onRegenerateCustomization?(conversation)
    }

    func conversationRow(
        _ conversation: Conversation,
        loadedState: ConversationListViewModel.LoadedState
    ) -> some View {
        let isSelecting = viewModel.moveSelection != nil
        let isSelected = viewModel.moveSelection?.contains(conversation.id) ?? (activeConversationId == conversation.id)
        let rowSymbol: String? = isSelecting ? (isSelected ? "checkmark.circle.fill" : "circle") : nil

        return Button { viewModel.activateRow(conversation) } label: {
            HStack(alignment: .top, spacing: 10) {
                if let rowSymbol {
                    rowIcon(rowSymbol, isPinned: conversation.isPinned, isSelected: isSelected)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(conversationTitle(conversation))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(rowTargetLine(conversation))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    conversationMetadata(conversation, loaded: loadedState)
                }
                .multilineTextAlignment(.leading)
                if conversation.isAgentChat,
                   let session = viewModel.agentSession(for: conversation),
                   let mark = session.activityMark(for: rowActivity(conversation)) {
                    agentRowMark(mark)
                        .padding(.top, 3)
                }
                // A pin is a trailing mark: in the leading slot it moved a pinned row's title
                // beside the unpinned ones, which have no icon any more.
                if conversation.isPinned, !isSelecting {
                    Image(systemName: "pin.fill")
                        .accessibilityHidden(true)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .padding(.top, 3)
                }
            }
            .padding(.horizontal, 12)
#if os(macOS)
            .padding(.vertical, 6)
#else
            .padding(.vertical, 8)
#endif
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.appAccent.opacity(0.12))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(conversation.isPinned ? String(localized: "Pinned") : "")
        .accessibilityHint(isSelecting ? String(localized: "Select or deselect this chat to move it.") : "")
        .disabled(isSelecting && viewModel.isSavingFolderChange)
#if os(macOS)
        .draggable(ChatFolderDrag(ids: dragIDs(for: conversation.id)))
#endif
    }

#if os(macOS)
    private func dragIDs(for id: UUID) -> [UUID] {
        guard let selection = viewModel.moveSelection, selection.contains(id) else { return [id] }
        return Array(selection)
    }
#endif

    private func rowIcon(_ symbol: String, isPinned: Bool, isSelected: Bool) -> some View {
        Image(systemName: symbol)
            .accessibilityHidden(true)
            .font(.system(size: 14))
            .foregroundStyle(isSelected ? .white : (isPinned ? .orange : Color.appAccent))
#if os(macOS)
            .frame(width: 28, height: 28)
#else
            .frame(width: 32, height: 32)
#endif
            .glassEffect(isSelected ? .regular.tint(Color.appAccent) : .regular, in: .circle)
    }

    func conversationMetadata(_ conversation: Conversation,
                              loaded: ConversationListViewModel.LoadedState) -> some View {
        FlowLayout(spacing: 4) {
            if showsFolderName(in: loaded),
               let folder = loaded.folderName(for: conversation.id) {
                ConversationFolderCaption(name: folder)
            }
            branchBadge(for: conversation)
            if let badge = lifecycleBadge(for: conversation) {
                Text(verbatim: badge)
                    .font(.caption2)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.secondary.opacity(0.12), in: .capsule)
            }
            ForEach(conversation.tags.prefix(3), id: \.self) { tag in
                tagBadge(tag)
            }
        }
        .padding(.top, 2)
    }

    /// The row's secondary line: the model or agent the chat uses, then the date.
    func rowTargetLine(_ conversation: Conversation) -> String {
        let target = targetName(for: conversation)
        let date = formattedDate(conversation.updatedAt)
        return date.isEmpty ? target : "\(target) · \(date)"
    }

    /// The model or agent a row names: the agent's name for an agent chat, the model's name for a
    /// model chat, each by its last path segment.
    func targetName(for conversation: Conversation) -> String {
        if conversation.isAgentChat {
            if let agentID = conversation.a2aAgentID {
                return a2aAgentName?(agentID) ?? conversation.agentName ?? String(localized: "Agent")
            }
            let agentID = conversation.legacyKagentAgentID ?? conversation.agentName ?? conversation.modelId
            return agentID.split(separator: "/").last.map(String.init) ?? agentID
        }
        return conversation.modelId == LLMModel.appleDeviceID
            ? String(localized: "Apple Intelligence")
            : LLMModel.serverWireID(for: conversation.modelId).split(separator: "/").last.map(String.init)
                ?? conversation.modelId
    }

    /// A session that is not plainly ready gets a badge: its state, or the lifecycle operation in
    /// progress that explains it. A session that is running or waiting shows that in the mark.
    func lifecycleBadge(for conversation: Conversation) -> String? {
        guard conversation.isLegacyKagentChat,
              let session = viewModel.agentSession(for: conversation),
              session.activityMark(for: viewModel.agentActivity(for: conversation)) == nil else { return nil }
        return session.lifecycleBadge
    }

    /// What a row shows as running or waiting: the chat the owner of the open agent chats holds for
    /// the session when there is one, and the server's answer otherwise.
    func rowActivity(_ conversation: Conversation) -> A2AActiveContext? {
        guard let binding = viewModel.agentBindings[conversation.id] else { return nil }
        let key = binding.contextID ?? binding.sessionID
        let openActivity = key.flatMap { contextID in a2aActivity?(binding.agentID, contextID) }
        return openActivity ?? viewModel.agentActivity(for: conversation)
    }

    /// A run going on spins; under Reduce Motion it is a word instead. A run waiting for the user
    /// is a word the whole time.
    @ViewBuilder
    func agentRowMark(_ mark: A2AContextActivityMark) -> some View {
        if mark == .running && !reduceMotion {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(mark.label)
        } else {
            Text(verbatim: mark.label)
                .font(.caption2)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.secondary.opacity(0.12), in: .capsule)
        }
    }

    /// A row names its project while Recents shows every chat; once projects are on, the rows
    /// are already narrowed to them.
    private func showsFolderName(in loaded: ConversationListViewModel.LoadedState) -> Bool {
        loaded.hasLoadedFolders && loaded.projectScope.projectIDs.isEmpty
    }

    /// A tag as a badge, and a button that searches for the tag.
    func tagBadge(_ tag: ConversationTag) -> some View {
        Button {
            onTagSearch?(tag)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "tag.fill")
                    .foregroundStyle(tag.color.displayColor)
                Text(tag.name)
                    .foregroundStyle(.primary)
            }
            .font(.caption2)
            .fontWeight(.medium)
            .lineLimit(1)
            .frame(maxWidth: 180, alignment: .leading)
            .frame(minHeight: 24, alignment: .leading)
            .padding(.horizontal, 6)
            .background(tag.color.displayColor.opacity(0.12), in: .capsule)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(tag.name), \(tag.color.localizedName)"))
        .accessibilityHint("Searches chats with this tag.")
    }

    @ViewBuilder
    func branchBadge(for conversation: Conversation) -> some View {
        if conversation.parentConversationId != nil {
            Image(systemName: "arrow.branch")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityLabel(String(localized: "Forked conversation"))
        }
    }
}

struct ConversationFolderCaption: View {
    let name: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "folder")
                .accessibilityHidden(true)
            Text(verbatim: name)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(maxWidth: 180, alignment: .leading)
        .padding(.vertical, 2)
    }
}

#Preview("Conversation with long metadata") {
    let conversation = Conversation(
        title: "Review the interface across iPhone, iPad, and Mac",
        modelId: "provider/a-model-with-a-long-descriptive-identifier",
        messages: [.init(role: .assistant, content: "Compare the layouts at different window sizes.")],
        isPinned: true,
        tags: [.init(name: "Interface review", color: .orange), .init(name: "Accessibility", color: .orange)],
        parentConversationId: UUID()
    )
    let folder = ConversationFolder(id: UUID(), name: "Client projects", updatedAt: .now)
    let loaded = ConversationListViewModel.LoadedState(
        folders: [folder], folderIDs: [conversation.id: folder.id], hasLoadedFolders: true
    )
    ConversationListView(
        viewModel: ConversationListViewModel(), isShowingBackupImporter: .constant(false),
        onPrivateChatSelected: {}
    )
        .conversationRow(conversation, loadedState: loaded)
        .frame(width: 320)
        .padding()
}
