//
//  ConversationListViewModel+State.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension ConversationListViewModel {
    // MARK: - Types

    enum State: Equatable {
        case loading
        case loaded(LoadedState)
    }

    /// The loaded history as one value: what a view that draws all of it reads, and what a view
    /// model starts from. The view model keeps each part on its own, see `isLoaded`.
    struct LoadedState: Equatable {
        var conversations: [Conversation] = []
        var selectedConversation: Conversation?
        var availableModels: [LLMModel] = []
        var errorMessage: String?
        var searchQuery: String = ""
        var filteredConversations: [Conversation] = []
        var activeTagFilter: String?
        var projectScope: ConversationProjectScope = .none
        var folders: [ConversationFolder] = []
        var folderIDs: [UUID: UUID] = [:]
        var hasLoadedFolders = false
        var backupData: Data?
        var importResult: ImportConversationsResult?
    }

    // MARK: - State

    /// Every part at once. A view that reads this runs again for each of them.
    var state: State {
        guard isLoaded else { return .loading }
        return .loaded(LoadedState(
            conversations: conversations, selectedConversation: selectedConversation,
            availableModels: availableModels, errorMessage: errorMessage, searchQuery: searchQuery,
            filteredConversations: filteredConversations, activeTagFilter: activeTagFilter,
            projectScope: projectScope, folders: folders, folderIDs: folderIDs,
            hasLoadedFolders: hasLoadedFolders, backupData: backupData, importResult: importResult
        ))
    }

    func updateLoadedState(_ loaded: LoadedState) {
        assign(loaded)
        isLoaded = true
    }

    func clearLoadedState() {
        isLoaded = false
        assign(LoadedState())
    }

    private func assign(_ loaded: LoadedState) {
        conversations = loaded.conversations
        selectedConversation = loaded.selectedConversation
        availableModels = loaded.availableModels
        errorMessage = loaded.errorMessage
        searchQuery = loaded.searchQuery
        searchMatches = nil
        filteredConversations = loaded.filteredConversations
        activeTagFilter = loaded.activeTagFilter
        projectScope = loaded.projectScope
        folders = loaded.folders
        folderIDs = loaded.folderIDs
        hasLoadedFolders = loaded.hasLoadedFolders
        backupData = loaded.backupData
        importResult = loaded.importResult
    }
}
