//
//  ConversationListViewModel+Reload.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension ConversationListViewModel {
    /// What a reload has to read again.
    enum ReloadScope: Equatable {
        case everything
        case chats(Set<UUID>)

        func union(_ other: Self) -> Self {
            guard case .chats(let ids) = self, case .chats(let otherIDs) = other else { return .everything }
            return .chats(ids.union(otherIDs))
        }
    }

    /// Reads the history again and returns once the list shows it.
    func reloadConversations() async {
        await requestReload(of: nil)?.value
    }

    /// Reads one chat again, or the whole history without an id. Calls that arrive while a reload
    /// is under way share a single reload after it, which reads what any of them asked for: it
    /// starts after every one of them, and no reload can end after a newer one.
    @discardableResult
    func requestReload(of conversationID: UUID?) -> Task<Void, Never>? {
        guard isLoaded else { return nil }
        let scope = conversationID.map { ReloadScope.chats([$0]) } ?? .everything
        if let queuedReload {
            queuedReloadScope = queuedReloadScope.union(scope)
            return queuedReload
        }
        let running = lastReload
        let reload = Task { [weak self] in
            await running?.value
            guard let self else { return }
            queuedReload = nil
            switch queuedReloadScope {
            case .everything: await readHistory()
            case .chats(let ids): await readChats(ids)
            }
        }
        queuedReload = reload
        queuedReloadScope = scope
        lastReload = reload
        return reload
    }

    /// Reads the folders and then the chats, and shows both at once. The chats come last so that
    /// nothing can change them between the read and the list showing it.
    private func readHistory() async {
        guard isLoaded else { return }
        let span = PerformanceSignpost.start(.historyReload)
        defer { span.end() }
        let foldersRead = await readFolders()
        do {
            let conversations = try await loadConversationsUseCase.executeLocally()
            guard isLoaded else { return }
            self.conversations = conversations
            errorMessage = nil
        } catch {
            showError(error.localizedDescription)
        }
        showFolders(foldersRead)
        // Searches again, because the chats that match may have changed. Without a search this only filters.
        runSearch()
        reloadAgentChatsState()
    }

    /// Replaces, adds or removes the rows of these chats and leaves the others alone. The folders
    /// are read too, because the first save of a chat also files it. Agents are asked only when one
    /// of the chats is an agent's: a model chat cannot change what they answer.
    private func readChats(_ ids: Set<UUID>) async {
        guard isLoaded else { return }
        let span = PerformanceSignpost.start(.historyReload)
        defer { span.end() }
        let foldersRead = await readFolders()
        var stored: [Conversation] = []
        do {
            for id in ids {
                if let chat = try await loadConversationsUseCase.executeLocally(id: id) { stored.append(chat) }
            }
        } catch {
            showError(error.localizedDescription)
            return
        }
        guard isLoaded else { return }
        let involvesAgent = stored.contains(where: \.isAgentChat)
            || conversations.contains { ids.contains($0.id) && $0.isAgentChat }
        var updated = conversations
        updated.removeAll { ids.contains($0.id) }
        for chat in stored {
            updated.insert(chat, at: updated.firstIndex { Self.isListed(chat, before: $0) } ?? updated.endIndex)
        }
        conversations = LoadConversationsUseCase.normalizeTags(in: updated)
        showFolders(foldersRead)
        runSearch()
        if involvesAgent { reloadAgentChatsState() }
    }

    /// The order the store lists chats in.
    private static func isListed(_ chat: Conversation, before other: Conversation) -> Bool {
        if chat.updatedAt != other.updatedAt { return chat.updatedAt > other.updatedAt }
        return chat.id.uuidString < other.id.uuidString
    }

    func synchronizeAndReloadConversations(retryAttempt: Int = 0) async {
        let result = await syncConversationsUseCase.execute()
        await reloadConversations()

        guard result == .pendingDownload, retryAttempt < cloudRetryDelays.count else {
            if result != .pendingDownload {
                cloudRetryTask?.cancel()
                cloudRetryTask = nil
            }
            return
        }
        cloudRetryTask?.cancel()
        cloudRetryTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.cloudRetryDelays[retryAttempt])
            guard !Task.isCancelled,
                  self.settingsManager.getIsCloudSyncEnabled() else { return }
            await self.synchronizeAndReloadConversations(retryAttempt: retryAttempt + 1)
        }
    }
}
