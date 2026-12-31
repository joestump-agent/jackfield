//
//  ConversationListViewModelTests+Folders.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 23/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension ConversationListViewModelTests {
    // MARK: - Project scope

    func test_send_projectScopeWithSeveralProjectsOn_showsTheirUnionWithPinnedFirst() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let home = ConversationFolder(id: UUID(), name: "Home", updatedAt: .now)
        let other = ConversationFolder(id: UUID(), name: "Other", updatedAt: .now)
        let workChat = Conversation(modelId: "", tags: [.init(name: "work", color: .blue)], updatedAt: .distantPast)
        let homeChat = Conversation(modelId: "", tags: [.init(name: "home", color: .green)], updatedAt: .now)
        let pinned = Conversation(modelId: "", isPinned: true, updatedAt: .distantPast)
        let otherChat = Conversation(modelId: "")
        let looseChat = Conversation(modelId: "")
        await prepareProjectList(
            folders: [work, home, other],
            chats: [homeChat, otherChat, looseChat, workChat, pinned],
            filed: [workChat.id: work.id, pinned.id: work.id, homeChat.id: home.id, otherChat.id: other.id]
        )

        // When
        sut.send(.tagFilterChanged("home"))
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id, home.id]))))

        // Then
        let state = try loadedFolderState()
        XCTAssertEqual(state.scopeTitle, "Home, Work")
        XCTAssertEqual(sut.scopedConversations.map(\.id).sortedByUUIDString,
                       [homeChat.id, pinned.id, workChat.id].sortedByUUIDString)
        XCTAssertEqual(sut.scopedTags.map(\.name), ["home", "work"])
        XCTAssertEqual(state.filteredConversations.map(\.id), [homeChat.id])
        XCTAssertEqual(state.groupedConversations.flatMap(\.conversations).map(\.id), [homeChat.id])

        sut.send(.tagFilterChanged(nil))
        let unfiltered = try loadedFolderState()
        XCTAssertEqual(unfiltered.groupedConversations.flatMap(\.conversations).map(\.id),
                       [pinned.id, homeChat.id, workChat.id])
    }

    func test_send_projectScopeWithNoneOn_showsEveryChat() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let workChat = Conversation(modelId: "")
        let looseChat = Conversation(modelId: "")
        await prepareProjectList(folders: [work], chats: [workChat, looseChat], filed: [workChat.id: work.id])
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id]))))

        // When
        sut.send(.filter(.scopeChanged(.none)))

        // Then
        let state = try loadedFolderState()
        XCTAssertEqual(state.scopeTitle, "All Chats")
        XCTAssertEqual(state.filteredConversations.map(\.id).sortedByUUIDString,
                       [workChat.id, looseChat.id].sortedByUUIDString)
        XCTAssertEqual(state.folderName(for: workChat.id), "Work")
        XCTAssertNil(state.folderName(for: looseChat.id))
    }

    func test_setProjectScope_sameScope_keepsSelectionAndFiltering() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let workChat = Conversation(modelId: "")
        await prepareProjectList(folders: [work], chats: [workChat], filed: [workChat.id: work.id])
        let scope = ConversationProjectScope(projectIDs: [work.id])
        sut.send(.filter(.scopeChanged(scope)))
        sut.moveSelection = [workChat.id]

        // When
        sut.setProjectScope(scope)

        // Then
        XCTAssertEqual(sut.moveSelection, [workChat.id])
    }

    func test_toggleProject_projectOff_addsItAndNarrowsList() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let home = ConversationFolder(id: UUID(), name: "Home", updatedAt: .now)
        let workChat = Conversation(modelId: "")
        let homeChat = Conversation(modelId: "")
        await prepareProjectList(
            folders: [work, home], chats: [workChat, homeChat], filed: [workChat.id: work.id, homeChat.id: home.id]
        )
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id]))))

        // When
        sut.toggleProject(home.id)

        // Then
        XCTAssertEqual(sut.requestedScope, ConversationProjectScope(projectIDs: [work.id, home.id]))
        XCTAssertEqual(try loadedFolderState().filteredConversations.map(\.id).sortedByUUIDString,
                       [workChat.id, homeChat.id].sortedByUUIDString)
    }

    func test_toggleProject_projectOn_removesIt() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let home = ConversationFolder(id: UUID(), name: "Home", updatedAt: .now)
        let workChat = Conversation(modelId: "")
        let homeChat = Conversation(modelId: "")
        await prepareProjectList(
            folders: [work, home], chats: [workChat, homeChat], filed: [workChat.id: work.id, homeChat.id: home.id]
        )
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id, home.id]))))

        // When
        sut.toggleProject(home.id)

        // Then
        XCTAssertEqual(sut.requestedScope, ConversationProjectScope(projectIDs: [work.id]))
        XCTAssertEqual(try loadedFolderState().filteredConversations.map(\.id), [workChat.id])
        XCTAssertEqual(try loadedFolderState().projectScope, ConversationProjectScope(projectIDs: [work.id]))
    }

    func test_soleProjectID_noProjectOn_isNil() {
        // Given
        sut.setProjectScope(.none)

        // Then
        XCTAssertNil(sut.soleProjectID)
    }

    func test_soleProjectID_exactlyOneProjectOn_isThatProject() {
        // Given
        let projectID = UUID()
        sut.setProjectScope(ConversationProjectScope(projectIDs: [projectID]))

        // Then
        XCTAssertEqual(sut.soleProjectID, projectID)
    }

    func test_soleProjectID_severalProjectsOn_isNil() {
        // Given
        sut.setProjectScope(ConversationProjectScope(projectIDs: [UUID(), UUID()]))

        // Then
        XCTAssertNil(sut.soleProjectID)
    }

    func test_reloadFolders_projectMissingFromStore_isPrunedAndOthersStayOn() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let home = ConversationFolder(id: UUID(), name: "Home", updatedAt: .now)
        let workChat = Conversation(modelId: "", tags: [.init(name: "work", color: .blue)])
        let homeChat = Conversation(modelId: "")
        await prepareProjectList(
            folders: [work, home], chats: [workChat, homeChat], filed: [workChat.id: work.id, homeChat.id: home.id]
        )
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id, home.id]))))
        sut.send(.tagFilterChanged("work"))
        sut.moveSelection = [homeChat.id]
        mockFolders.snapshot = .init(folders: [home], memberships: [membership(homeChat.id, home.id)])

        // When
        await sut.reloadFolders()

        // Then
        XCTAssertEqual(sut.requestedScope, ConversationProjectScope(projectIDs: [home.id]))
        let state = try loadedFolderState()
        XCTAssertEqual(state.projectScope, ConversationProjectScope(projectIDs: [home.id]))
        XCTAssertEqual(state.scopeTitle, "Home")
        XCTAssertEqual(state.filteredConversations.map(\.id), [homeChat.id])
        XCTAssertNil(state.activeTagFilter)
        XCTAssertNil(sut.moveSelection)
        XCTAssertNil(sut.folderIssue)
    }

    func test_reloadFolders_projectMissingButReadFails_keepsRequestedProjects() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let home = ConversationFolder(id: UUID(), name: "Home", updatedAt: .now)
        await prepareProjectList(folders: [work, home], chats: [], filed: [:])
        let scope = ConversationProjectScope(projectIDs: [work.id, home.id])
        sut.send(.filter(.scopeChanged(scope)))
        mockFolders.failLoad = true

        // When
        await sut.reloadFolders()

        // Then
        XCTAssertEqual(sut.requestedScope, scope)
        XCTAssertEqual(try loadedFolderState().projectScope, scope)
        XCTAssertEqual(sut.folderIssue, .loading)
    }

    func test_scopedConversations_projectsOnBeforeFoldersLoad_isEmpty() async throws {
        // Given
        let chats = [Conversation(modelId: "")]
        sut = makeViewModel(state: .loaded(.init(conversations: chats)))

        // When
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [UUID()]))))

        // Then
        XCTAssertTrue(try loadedFolderState().filteredConversations.isEmpty)
        XCTAssertEqual(try loadedFolderState().conversations, chats)
    }

    // MARK: - Creating a project

    func test_changeFolders_createWithoutMoving_switchesScopeToNewProject() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let chat = Conversation(modelId: "")
        await prepareProjectList(folders: [work], chats: [chat], filed: [chat.id: work.id])

        // When
        await sut.changeFolders(.create("Reading"))?.value

        // Then
        let state = try loadedFolderState()
        let reading = try XCTUnwrap(state.folders.first { $0.name == "Reading" })
        XCTAssertEqual(sut.requestedScope, ConversationProjectScope(projectIDs: [reading.id]))
        XCTAssertEqual(state.projectScope, ConversationProjectScope(projectIDs: [reading.id]))
        XCTAssertEqual(sut.soleProjectID, reading.id)
        XCTAssertTrue(state.filteredConversations.isEmpty)
    }

    func test_changeFolders_createWithoutMovingAfterScopeChanged_keepsLaterScope() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let home = ConversationFolder(id: UUID(), name: "Home", updatedAt: .now)
        await prepareProjectList(folders: [work, home], chats: [], filed: [:])
        let change = sut.changeFolders(.create("Reading"))
        let later = ConversationProjectScope(projectIDs: [work.id, home.id])

        // When
        sut.setProjectScope(later)
        await change?.value

        // Then
        XCTAssertEqual(sut.requestedScope, later)
        XCTAssertEqual(try loadedFolderState().folders.map(\.name), ["Home", "Reading", "Work"])
    }

    // MARK: - Search and tags

    func test_send_searchChanged_withinProjectScope_matchesTitleAndMessageTextOfScopedChatsOnly() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let byTitle = Conversation(title: "Quarterly report", modelId: "")
        let byMessage = Conversation(
            title: "Notes", modelId: "", messages: [.init(role: .user, content: "Attach the REPORT")]
        )
        let unmatched = Conversation(title: "Report", modelId: "")
        await prepareProjectList(
            folders: [work], chats: [unmatched, byMessage, byTitle], filed: [byTitle.id: work.id, byMessage.id: work.id]
        )
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id]))))

        // When
        sut.send(.searchChanged(" report "))
        await sut.searchTask?.value

        // Then
        let state = try loadedFolderState()
        XCTAssertEqual(state.searchQuery, " report ")
        XCTAssertEqual(state.filteredConversations.map(\.id).sortedByUUIDString,
                       [byTitle.id, byMessage.id].sortedByUUIDString)
    }

    func test_send_tagFilterChanged_withinProjectScope_narrowsScopedChats() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let urgent = Conversation(modelId: "", tags: [.init(name: "urgent", color: .red)])
        let calm = Conversation(modelId: "", tags: [.init(name: "work", color: .blue)])
        let outside = Conversation(modelId: "", tags: [.init(name: "urgent", color: .red)])
        await prepareProjectList(
            folders: [work], chats: [calm, outside, urgent], filed: [calm.id: work.id, urgent.id: work.id]
        )
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id]))))

        // When
        sut.send(.tagFilterChanged("urgent"))

        // Then
        let state = try loadedFolderState()
        XCTAssertEqual(state.activeTagFilter, "urgent")
        XCTAssertEqual(state.filteredConversations.map(\.id), [urgent.id])
    }

    func test_send_tagFilterChanged_tagNotAmongScopedChats_clearsItself() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let personal = Conversation(modelId: "", tags: [.init(name: "personal", color: .green)])
        let workChat = Conversation(modelId: "")
        await prepareProjectList(
            folders: [work], chats: [personal, workChat], filed: [workChat.id: work.id]
        )
        sut.send(.tagFilterChanged("personal"))
        XCTAssertEqual(try loadedFolderState().filteredConversations.map(\.id), [personal.id])

        // When
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id]))))

        // Then
        let state = try loadedFolderState()
        XCTAssertNil(state.activeTagFilter)
        XCTAssertEqual(sut.scopedTags, [])
        XCTAssertEqual(sut.allTags.map(\.name), ["personal"])
        XCTAssertEqual(state.filteredConversations.map(\.id), [workChat.id])
    }

    // MARK: - Moving chats

    func test_changeFolders_bulkMoveRetainsSelectionOnFailureAndMovesChatsOnSuccess() async throws {
        let folder = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let chats = [Conversation(modelId: ""), Conversation(modelId: "")]
        let ids = chats.map(\.id)
        await prepareProjectList(folders: [folder], chats: chats, filed: [:])
        sut.moveSelection = Set(ids)
        mockFolders.failMove = true

        await sut.changeFolders(.move(ids, folder.id))?.value
        XCTAssertEqual(sut.folderIssue, .saving)
        XCTAssertNil(try loadedFolderState().errorMessage)
        XCTAssertEqual(sut.moveSelection, Set(ids))

        mockFolders.failMove = false
        await sut.changeFolders(.move(ids, folder.id))?.value
        let state = try loadedFolderState()
        XCTAssertEqual(state.filteredConversations.map(\.id).sortedByUUIDString, ids.sortedByUUIDString)
        XCTAssertNil(sut.moveSelection)
        XCTAssertNil(sut.folderIssue)
        XCTAssertEqual(state.conversations, chats)
        XCTAssertTrue(ids.allSatisfy { state.folderName(for: $0) == "Work" })
    }

    func test_changeFolders_moveOutOfScopedProject_leavesTheList() async throws {
        // Given
        let work = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let archive = ConversationFolder(id: UUID(), name: "Archive", updatedAt: .now)
        let chat = Conversation(modelId: "")
        await prepareProjectList(folders: [work, archive], chats: [chat], filed: [chat.id: work.id])
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [work.id]))))

        // When
        await sut.changeFolders(.move([chat.id], archive.id))?.value

        // Then
        let state = try loadedFolderState()
        XCTAssertEqual(state.folderName(for: chat.id), "Archive")
        XCTAssertEqual(state.projectScope, ConversationProjectScope(projectIDs: [work.id]))
        XCTAssertTrue(state.filteredConversations.isEmpty)
    }

    func test_changeFolders_newMoveDestinationSurvivesMoveFailureAndCanBeRetried() async throws {
        let source = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let chat = Conversation(modelId: "")
        await prepareProjectList(folders: [source], chats: [chat], filed: [chat.id: source.id])
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [source.id]))))
        sut.moveSelection = [chat.id]
        mockFolders.failMove = true

        await sut.changeFolders(.create("Archive", moving: [chat.id]))?.value
        let failed = try loadedFolderState()
        let destination = try XCTUnwrap(failed.folders.first { $0.name == "Archive" })
        XCTAssertEqual(sut.folderIssue, .moveAfterCreation)
        XCTAssertEqual(sut.moveSelection, [chat.id])
        XCTAssertEqual(failed.folderName(for: chat.id), "Work")

        mockFolders.failMove = false
        await sut.changeFolders(.move([chat.id], destination.id))?.value
        let moved = try loadedFolderState()
        XCTAssertEqual(moved.folderName(for: chat.id), "Archive")
        XCTAssertEqual(moved.projectScope, ConversationProjectScope(projectIDs: [source.id]))
        XCTAssertTrue(moved.filteredConversations.isEmpty)
    }

    func test_send_newConversationUsesDedicatedCallbackAndOpeningEmptyChatDoesNot() async {
        let folder = ConversationFolder(id: UUID(), name: "Work", updatedAt: .now)
        let saved = Conversation(modelId: "")
        await prepareProjectList(folders: [folder], chats: [saved], filed: [saved.id: folder.id])
        sut.send(.filter(.scopeChanged(ConversationProjectScope(projectIDs: [folder.id]))))
        var created: [Conversation] = []
        var opened: [Conversation?] = []
        sut.onNewConversation = { created.append($0) }
        sut.onConversationSelected = { opened.append($0) }

        sut.send(.newConversationTapped)
        sut.send(.conversationTapped(saved))

        XCTAssertEqual(created.count, 1)
        XCTAssertNotEqual(created.first?.id, saved.id)
        XCTAssertEqual(opened, [saved])
    }

    // MARK: - New conversation model

    func test_newConversation_beforeTheHistoryIsLoaded_usesSavedModel() {
        // Given
        mockSettingsManager.selectedModelId = "llama3"
        XCTAssertFalse(sut.isLoaded)

        // Then
        XCTAssertEqual(sut.newConversation().modelId, "llama3")
    }

    func test_newConversation_savedModelAmongAvailable_usesSavedModel() {
        // Given
        mockSettingsManager.selectedModelId = "llama3"
        sut.updateLoadedState(.init(availableModels: [LLMModel(id: "gpt-4"), LLMModel(id: "llama3")]))

        // When
        let conversation = sut.newConversation()

        // Then
        XCTAssertEqual(conversation.modelId, "llama3")
    }

    func test_newConversation_noSavedModel_usesFirstAvailableModel() {
        // Given
        sut.updateLoadedState(.init(availableModels: [LLMModel(id: "gpt-4"), LLMModel(id: "llama3")]))

        // When
        let conversation = sut.newConversation()

        // Then
        XCTAssertEqual(conversation.modelId, "gpt-4")
    }

    // MARK: - Helpers

    private func membership(_ conversationID: UUID, _ folderID: UUID) -> ConversationFolderMembership {
        .init(conversationId: conversationID, folderId: folderID, updatedAt: .now)
    }

    private func prepareProjectList(folders: [ConversationFolder], chats: [Conversation],
                                    filed: [UUID: UUID]) async {
        mockFolders.snapshot = .init(
            folders: folders,
            memberships: filed.map { membership($0.key, $0.value) }
        )
        sut = makeViewModel(state: .loaded(.init(conversations: chats)))
        await sut.reloadFolders()
    }

    private func loadedFolderState() throws -> ConversationListViewModel.LoadedState {
        guard case .loaded(let loaded) = sut.state else { throw CocoaError(.coderValueNotFound) }
        return loaded
    }
}

private extension Array where Element == UUID {
    var sortedByUUIDString: [UUID] { sorted { $0.uuidString < $1.uuidString } }
}

@MainActor
final class ListFolderStoreDouble: ConversationFolderRepositoryProtocol {
    var snapshot = ConversationFolderSnapshot(folders: [], memberships: [])
    var failLoad = false
    var failMove = false

    func load() async throws -> ConversationFolderSnapshot {
        if failLoad { throw CocoaError(.fileReadUnknown) }
        return snapshot
    }

    func move(_ conversationIDs: [UUID], to folderID: UUID?) async throws {
        if failMove { throw CocoaError(.fileWriteUnknown) }
        let remaining = snapshot.memberships.filter { !conversationIDs.contains($0.conversationId) }
        snapshot = .init(folders: snapshot.folders, memberships: remaining + conversationIDs.map {
            .init(conversationId: $0, folderId: folderID, updatedAt: .now)
        })
    }

    func create(name: String) async throws -> ConversationFolder {
        let folder = ConversationFolder(id: UUID(), name: name, updatedAt: .now)
        snapshot = .init(folders: snapshot.folders + [folder], memberships: snapshot.memberships)
        return folder
    }
    func rename(_ id: UUID, name: String) async throws { throw CocoaError(.featureUnsupported) }
    func delete(_ id: UUID) async throws { throw CocoaError(.featureUnsupported) }
}
