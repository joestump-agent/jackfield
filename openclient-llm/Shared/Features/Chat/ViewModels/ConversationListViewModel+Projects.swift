//
//  ConversationListViewModel+Folders.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 23/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The projects Recents is filtered to. With none on, Recents shows every chat; with several on,
/// it shows the chats of any of them. Pinned is never filtered.
nonisolated struct ConversationProjectScope: Hashable {
    var projectIDs: Set<UUID>

    /// No project on: every chat.
    static let none = ConversationProjectScope(projectIDs: [])
}

extension ConversationListViewModel.LoadedState {
    func folderName(for conversationID: UUID) -> String? {
        guard let id = folderIDs[conversationID] else { return nil }
        return folders.first { $0.id == id }?.name
    }

    /// The names of the projects on, or All Chats with none on.
    var scopeTitle: String {
        guard !projectScope.projectIDs.isEmpty else { return String(localized: "All Chats") }
        let byID = Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return projectScope.projectIDs
            .map { byID[$0] ?? String(localized: "Project") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .joined(separator: ", ")
    }
}

extension ConversationListViewModel {
    enum FolderChange {
        case create(String, moving: [UUID] = [])
        case rename(UUID, String)
        case delete(UUID)
        case move([UUID], UUID?)
    }

    enum FolderIssue: Error {
        case loading
        case saving
        case moveAfterCreation

        var message: String {
            switch self {
            case .loading: String(localized: "Couldn’t load projects.")
            case .saving: String(localized: "Couldn’t save the project change. Check the project and try again.")
            case .moveAfterCreation:
                String(localized: "The project was created, but the chats couldn’t be moved. Try moving them again.")
            }
        }
    }

    var scopedConversations: [Conversation] {
        if projectScope.projectIDs.isEmpty { return conversations }
        guard hasLoadedFolders else { return [] }
        return conversations.filter {
            $0.isPinned || projectScope.projectIDs.contains(folderIDs[$0.id] ?? UUID())
        }
    }

    func setProjectScope(_ scope: ConversationProjectScope) {
        let scope = ConversationProjectScope(projectIDs: scope.projectIDs)
        requestedScope = scope
        guard isLoaded, projectScope != scope else { return }
        projectScope = scope
        moveSelection = nil
        applySearchFilter()
    }

    /// Turns one project on or off, leaving the others as they are.
    func toggleProject(_ projectID: UUID) {
        var ids = requestedScope.projectIDs
        if ids.contains(projectID) {
            ids.remove(projectID)
        } else {
            ids.insert(projectID)
        }
        setProjectScope(ConversationProjectScope(projectIDs: ids))
    }

    /// A new chat with the saved model, or the first model when none is saved and one is needed.
    /// The chat is filed into `soleProjectID`. It takes nothing from the history, so the composer is
    /// there before the saved chats are read.
    func newConversation() -> Conversation {
        let savedModelId = settingsManager.getSelectedModelId()
        let fallback = settingsManager.requiresModelSelection ? nil : availableModels.first?.id
        let modelId = savedModelId.flatMap { LLMModel.isDeviceID($0) ? $0 : nil }
            ?? availableModels.first(where: { $0.id == savedModelId })?.id
            ?? fallback
            ?? savedModelId
            ?? ""

        return Conversation(modelId: modelId)
    }

    /// The project a new chat is filed into: the one project on, when exactly one is on. With
    /// none or several on, a new chat stays unfiled.
    var soleProjectID: UUID? {
        requestedScope.projectIDs.count == 1 ? requestedScope.projectIDs.first : nil
    }

    func retryLoadingFolders() {
        Task { await reloadFolders() }
    }

    func activateRow(_ conversation: Conversation) {
        guard let selection = moveSelection else {
            send(.conversationTapped(conversation))
            return
        }
        if selection.contains(conversation.id) {
            moveSelection?.remove(conversation.id)
        } else {
            moveSelection?.insert(conversation.id)
        }
    }

    func reloadFolders() async {
        if showFolders(await readFolders()) { applySearchFilter() }
    }

    /// One read of the folders. A newer read makes an older one's result void.
    struct FoldersRead {
        let id: UUID
        let result: Result<ConversationFolderSnapshot, any Error>
    }

    func readFolders() async -> FoldersRead {
        let id = UUID()
        folderLoadID = id
        do {
            return FoldersRead(id: id, result: .success(try await folderRepository.load()))
        } catch {
            return FoldersRead(id: id, result: .failure(error))
        }
    }

    /// Takes in what a read found and leaves filtering the list to the caller.
    /// - returns: Whether the folders were replaced.
    @discardableResult
    func showFolders(_ read: FoldersRead) -> Bool {
        guard folderLoadID == read.id else { return false }
        switch read.result {
        case .success(let snapshot):
            guard isLoaded else { return false }
            show(snapshot)
            if folderIssue == .loading { folderIssue = nil }
            return true
        case .failure(let error):
            if !(error is CancellationError) { folderIssue = .loading }
            return false
        }
    }

    private func show(_ snapshot: ConversationFolderSnapshot) {
        folders = snapshot.folders.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
        let validIDs = Set(folders.map(\.id))
        folderIDs = snapshot.memberships.reduce(into: [:]) { assignments, membership in
            if let folderID = membership.folderId, validIDs.contains(folderID) {
                assignments[membership.conversationId] = folderID
            }
        }
        hasLoadedFolders = true
        let kept = requestedScope.projectIDs.intersection(validIDs)
        if kept != requestedScope.projectIDs {
            requestedScope = ConversationProjectScope(projectIDs: kept)
            projectScope = requestedScope
            activeTagFilter = nil
            moveSelection = nil
        }
    }

    @discardableResult
    func changeFolders(_ change: FolderChange) -> Task<Void, Never>? {
        guard !isSavingFolderChange else { return nil }
        isSavingFolderChange = true
        let originalScope = requestedScope
        return Task {
            defer { isSavingFolderChange = false }
            do {
                switch change {
                case .create(let name, let ids):
                    try await createFolder(name: name, moving: ids, originalScope: originalScope)
                case .rename(let id, let name):
                    try await folderRepository.rename(id, name: name)
                case .delete(let id):
                    try await folderRepository.delete(id)
                case .move(let ids, let destination):
                    try await folderRepository.move(ids, to: destination)
                    moveSelection = nil
                }
                folderIssue = nil
                await reloadFolders()
            } catch is CancellationError {
                return
            } catch let issue as FolderIssue {
                await reloadFolders()
                folderIssue = issue
            } catch {
                folderIssue = .saving
            }
        }
    }

    private func createFolder(name: String, moving ids: [UUID], originalScope: ConversationProjectScope) async throws {
        let folder = try await folderRepository.create(name: name)
        guard !ids.isEmpty else {
            if originalScope == requestedScope {
                setProjectScope(ConversationProjectScope(projectIDs: [folder.id]))
            }
            return
        }
        do {
            try await folderRepository.move(ids, to: folder.id)
            moveSelection = nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw FolderIssue.moveAfterCreation
        }
    }
}

#if os(macOS)
extension ConversationListViewModel {
    /// Files the dragged chats in `destination`, or unfiles them with `nil`. Whether the drop is
    /// taken is returned, so a drop that changes nothing is refused.
    func moveChats(_ items: [ChatFolderDrag], to destination: UUID?) -> Bool {
        guard isLoaded, hasLoadedFolders, !isSavingFolderChange else { return false }
        if let destination, !folders.contains(where: { $0.id == destination }) { return false }
        let ids = Set(items.flatMap(\.ids))
        guard !ids.isEmpty, ids.isSubset(of: conversations.map(\.id)),
              ids.contains(where: { folderIDs[$0] != destination }) else { return false }
        return changeFolders(.move(Array(ids), destination)) != nil
    }
}
#endif
