//
//  ConversationListViewModel+RowChanges.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// A change the list shows before the store has it.
struct UnsavedRowChange {
    enum Kind {
        case pinned(Bool)
        case tagged([ConversationTag])
        case renamed(String, date: Date)
        case deleted
    }

    let id = UUID()
    let chatID: UUID
    var kind: Kind

    /// The chat with the change made, or `nil` when the change deletes it.
    func applied(to chat: Conversation) -> Conversation? {
        var chat = chat
        switch kind {
        case .pinned(let isPinned): chat.isPinned = isPinned
        case .tagged(let tags): chat.tags = tags
        case .renamed(let title, let date):
            chat.title = title
            chat.updatedAt = max(chat.updatedAt, date)
        case .deleted: return nil
        }
        return chat
    }
}

// MARK: - Actions

extension ConversationListViewModel {
    func deleteConversation(_ id: UUID) {
        agentReconcileTask?.cancel()
        changeRow(id, .deleted) { [self] in
            // An agent chat's delete is local only: A2A has no call that deletes a context, so the
            // agent's copy of the conversation stays. The binding is cleared with the chat so the
            // row stops carrying its mark. A context the server no longer returns keeps the chat's
            // local place for the same reason: nothing on the server says a context was deleted.
            try await deleteConversationUseCase.execute(id)
            workspaceStore.setWorkspacePath(nil, for: id)
            guard isLoaded else { return nil }
            if selectedConversation?.id == id {
                selectedConversation = nil
                onConversationSelected?(nil)
            }
            agentBindings[id] = nil
            return nil
        }
    }

    func togglePin(_ id: UUID) {
        guard isLoaded, let conversation = conversations.first(where: { $0.id == id }) else { return }
        let newValue = !conversation.isPinned
        changeRow(id, .pinned(newValue)) { [pinConversationUseCase] in
            try await pinConversationUseCase.execute(id, isPinned: newValue)
            return nil
        }
    }

    func updateTags(_ id: UUID, tags: [ConversationTag]) {
        changeRow(id, .tagged(tags)) { [updateConversationTagsUseCase] in
            .tagged(try await updateConversationTagsUseCase.execute(id, tags: tags))
        }
    }

    func renameConversation(_ id: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isLoaded, conversations.contains(where: { $0.id == id }) else { return }
        changeRow(id, .renamed(trimmed, date: Date())) { [renameConversationUseCase] in
            try await renameConversationUseCase.execute(id, newTitle: trimmed)
            return nil
        }
    }
}

// MARK: - Unsaved changes

extension ConversationListViewModel {
    /// Shows a change at once and saves it afterwards. A change that cannot be saved is taken back
    /// and the list says why. Changes to one chat are saved in the order they were made.
    /// - parameter save: Saves the change, and returns it as it was saved when that differs.
    private func changeRow(
        _ chatID: UUID, _ kind: UnsavedRowChange.Kind,
        save: @escaping @MainActor () async throws -> UnsavedRowChange.Kind?
    ) {
        let change = UnsavedRowChange(chatID: chatID, kind: kind)
        let isFirst = !unsavedChanges.contains { $0.chatID == chatID }
        if isFirst { storedChats[chatID] = conversations.first { $0.id == chatID } }
        unsavedChanges.append(change)
        showStoredChat(chatID)
        let previous = lastRowSave[chatID]
        lastRowSave[chatID] = Task {
            await previous?.value
            do {
                let savedKind = try await save()
                if let savedKind, let index = unsavedChanges.firstIndex(where: { $0.id == change.id }) {
                    unsavedChanges[index].kind = savedKind
                }
                NotificationCenter.default.postConversationDidUpdate(chatID, from: self)
                // A read under way may have found the chat before this change was saved, so the
                // change stays on top of it until the chat was read once more.
                if isReadingHistory { await requestReload(of: chatID)?.value }
                finish(change, wasSaved: true)
            } catch {
                finish(change, wasSaved: false)
                showError(error.localizedDescription)
            }
        }
    }

    private func finish(_ change: UnsavedRowChange, wasSaved: Bool) {
        guard let index = unsavedChanges.firstIndex(where: { $0.id == change.id }) else { return }
        let finished = unsavedChanges.remove(at: index)
        if wasSaved, let chat = storedChats[change.chatID] {
            storedChats[change.chatID] = finished.applied(to: chat)
        }
        showStoredChat(change.chatID)
        guard !unsavedChanges.contains(where: { $0.chatID == change.chatID }) else { return }
        storedChats[change.chatID] = nil
        lastRowSave[change.chatID] = nil
    }

    /// What the list shows for chats that were just read: the chats with the changes on top that
    /// are still being saved.
    /// - parameter ids: The chats that were looked for, or `nil` when all of them were. One that is
    ///   not in `stored` is gone from the store.
    func withUnsavedChanges(_ stored: [Conversation], readIDs ids: Set<UUID>? = nil) -> [Conversation] {
        guard !unsavedChanges.isEmpty else { return stored }
        let changedIDs = Set(unsavedChanges.map(\.chatID))
        for id in changedIDs where ids?.contains(id) ?? true { storedChats[id] = nil }
        return stored.compactMap { chat in
            guard changedIDs.contains(chat.id) else { return chat }
            storedChats[chat.id] = chat
            return withUnsavedChanges(chat)
        }
    }

    private func withUnsavedChanges(_ chat: Conversation) -> Conversation? {
        var changed: Conversation? = chat
        for change in unsavedChanges where change.chatID == chat.id {
            changed = changed.flatMap { change.applied(to: $0) }
        }
        return changed
    }

    private func showStoredChat(_ id: UUID) {
        guard isLoaded else { return }
        replaceRow(id, with: storedChats[id].flatMap { withUnsavedChanges($0) })
        runSearch()
    }

    /// Replaces, adds or removes the rows of these chats and leaves the others alone.
    /// - parameter stored: Those of the chats that the store still has.
    func replaceRows(_ ids: Set<UUID>, with stored: [Conversation]) {
        var updated = conversations
        updated.removeAll { ids.contains($0.id) }
        for chat in withUnsavedChanges(stored, readIDs: ids) {
            updated.insert(chat, at: updated.firstIndex { Self.isListed(chat, before: $0) } ?? updated.endIndex)
        }
        conversations = LoadConversationsUseCase.normalizeTags(in: updated)
    }

    /// A chat keeps its place in the list, except one that comes back after a delete.
    private func replaceRow(_ id: UUID, with chat: Conversation?) {
        guard let chat else {
            conversations.removeAll { $0.id == id }
            return
        }
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            conversations[index] = chat
        } else {
            conversations.insert(
                chat, at: conversations.firstIndex { Self.isListed(chat, before: $0) } ?? conversations.endIndex
            )
        }
    }

    /// The order the store lists chats in.
    private static func isListed(_ chat: Conversation, before other: Conversation) -> Bool {
        if chat.updatedAt != other.updatedAt { return chat.updatedAt > other.updatedAt }
        return chat.id.uuidString < other.id.uuidString
    }
}
