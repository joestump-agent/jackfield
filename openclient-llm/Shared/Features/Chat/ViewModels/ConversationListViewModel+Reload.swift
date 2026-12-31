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
    /// Reads the history again and returns once the list shows it.
    func reloadConversations() async {
        await requestReload()?.value
    }

    /// Reads the history again. Calls that arrive while a reload is under way share a single reload
    /// after it: that one starts after every one of them, so it reads whatever they were called
    /// for, and no reload can end after a newer one.
    @discardableResult
    func requestReload() -> Task<Void, Never>? {
        guard isLoaded else { return nil }
        if let queuedReload { return queuedReload }
        let running = lastReload
        let reload = Task { [weak self] in
            await running?.value
            guard let self else { return }
            queuedReload = nil
            await readHistory()
        }
        queuedReload = reload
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
