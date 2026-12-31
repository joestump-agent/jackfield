//
//  ConversationListRowChangeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Pin, rename, tag and delete, with each save held until the test ends it.
@MainActor
final class ConversationListRowChangeTests: XCTestCase {
    // MARK: - Properties

    private let start = Date(timeIntervalSince1970: 1_766_188_800)
    private let work = ConversationTag(name: "Work", color: .blue)
    private var first: Conversation!
    private var second: Conversation!
    private var saves: HeldRowSaves!
    private var load: MockLoadConversationsUseCase!
    private var sut: ConversationListViewModel!

    override func setUp() async throws {
        try await super.setUp()
        first = Conversation(title: "First", modelId: "gpt-5", updatedAt: start.addingTimeInterval(10))
        second = Conversation(title: "Second", modelId: "gpt-5", updatedAt: start)
        saves = HeldRowSaves()
        load = MockLoadConversationsUseCase()
        load.result = .success([first, second])
        sut = makeViewModel()
    }

    override func tearDown() async throws {
        saves.finishAll()
        sut = nil
        load = nil
        saves = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Shown at once

    func test_everyAction_showsBeforeItsSaveReturns() {
        // When: no save ever returns, and nothing here waits for one.
        sut.send(.pinToggled(first.id))
        sut.send(.titleEdited(first.id, "Renamed"))
        sut.send(.tagsUpdated(first.id, [work]))
        sut.send(.deleteConversation(second.id))

        // Then
        XCTAssertEqual(sut.conversations.map(\.id), [first.id])
        XCTAssertEqual(sut.filteredConversations, sut.conversations)
        XCTAssertEqual(sut.conversations.first?.isPinned, true)
        XCTAssertEqual(sut.conversations.first?.title, "Renamed")
        XCTAssertEqual(sut.conversations.first?.tags, [work])
    }

    // MARK: - Tests — Failed saves

    func test_failedSave_restoresTheRowAndSaysWhy() async {
        let actions: [ConversationListViewModel.Event] = [
            .pinToggled(first.id), .titleEdited(first.id, "Renamed"),
            .tagsUpdated(first.id, [work]), .deleteConversation(first.id)
        ]
        for action in actions {
            // Given
            sut.send(.errorMessageConsumed)
            sut.send(action)
            XCTAssertNotEqual(sut.conversations, [first, second])

            // When
            await saves.finishNext(with: APIError.invalidResponse)
            await waitUntil { self.sut.errorMessage != nil }

            // Then
            XCTAssertEqual(sut.conversations, [first, second])
            XCTAssertEqual(sut.filteredConversations, [first, second])
            XCTAssertEqual(sut.errorMessage, APIError.invalidResponse.localizedDescription)
        }
    }

    func test_failedSave_keepsALaterChangeToTheSameChat() async {
        // Given
        sut.send(.pinToggled(first.id))
        sut.send(.titleEdited(first.id, "Renamed"))

        // When
        await saves.finishNext(with: APIError.invalidResponse)
        await waitUntil { self.sut.errorMessage != nil }

        // Then
        XCTAssertEqual(sut.conversations.first?.isPinned, false)
        XCTAssertEqual(sut.conversations.first?.title, "Renamed")
    }

    // MARK: - Tests — Reloads

    func test_reloadBeforeTheSaveEnds_keepsTheChanges() async {
        // Given: the store still has both chats as they were, and one got a reply.
        sut.send(.pinToggled(first.id))
        sut.send(.deleteConversation(second.id))
        first.messages = [ChatMessage(role: .assistant, content: "Reply")]
        load.result = .success([first, second])

        // When
        await sut.reloadConversations()
        await sut.requestReload(of: first.id)?.value

        // Then
        XCTAssertEqual(sut.conversations.map(\.id), [first.id])
        XCTAssertEqual(sut.conversations.first?.isPinned, true)
        XCTAssertEqual(sut.conversations.first?.messages, first.messages)
    }

    func test_failedSaveAfterAReload_restoresWhatTheReloadFound() async {
        // Given
        sut.send(.titleEdited(first.id, "Renamed"))
        first.title = "Renamed elsewhere"
        load.result = .success([first, second])
        await sut.reloadConversations()

        // When
        await saves.finishNext(with: APIError.invalidResponse)
        await waitUntil { self.sut.errorMessage != nil }

        // Then
        XCTAssertEqual(sut.conversations.first?.title, "Renamed elsewhere")
    }

    func test_chatDeletedElsewhereDuringASave_staysGone() async {
        // Given
        sut.send(.pinToggled(first.id))
        load.result = .success([second])
        await sut.reloadConversations()

        // When
        await saves.finishNext()
        await waitUntil { self.sut.unsavedChanges.isEmpty }

        // Then
        XCTAssertEqual(sut.conversations.map(\.id), [second.id])
    }
}

// MARK: - Private

private extension ConversationListRowChangeTests {
    func makeViewModel() -> ConversationListViewModel {
        ConversationListViewModel(
            state: .loaded(.init(conversations: [first, second], filteredConversations: [first, second])),
            loadConversationsUseCase: load,
            deleteConversationUseCase: saves,
            pinConversationUseCase: saves,
            updateConversationTagsUseCase: saves,
            renameConversationUseCase: saves,
            fetchModelsUseCase: MockFetchModelsUseCase(),
            syncConversationsUseCase: MockSyncConversationsUseCase(),
            exportBackupUseCase: MockExportBackupUseCase(),
            importConversationsUseCase: MockImportConversationsUseCase(),
            settingsManager: MockSettingsManager(),
            folderRepository: ListFolderStoreDouble(),
            cloudRetryDelays: []
        )
    }

    func waitUntil(
        _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }
}

@MainActor
private final class HeldRowSaves: PinConversationUseCaseProtocol, RenameConversationUseCaseProtocol,
    UpdateConversationTagsUseCaseProtocol, DeleteConversationUseCaseProtocol {
    private var held: [CheckedContinuation<Void, any Error>] = []

    func execute(_ conversationId: UUID, isPinned: Bool) async throws { try await hold() }
    func execute(_ conversationId: UUID, newTitle: String) async throws { try await hold() }
    func execute(_ conversationId: UUID) async throws { try await hold() }
    func execute(_ conversationId: UUID, tags: [ConversationTag]) async throws -> [ConversationTag] {
        try await hold()
        return tags
    }

    private func hold() async throws {
        try await withCheckedThrowingContinuation { held.append($0) }
    }

    func finishNext(with error: (any Error)? = nil) async {
        for _ in 0..<1_000 where held.isEmpty { try? await Task.sleep(for: .milliseconds(2)) }
        guard !held.isEmpty else { return XCTFail("No save was started") }
        let save = held.removeFirst()
        if let error { save.resume(throwing: error) } else { save.resume() }
    }

    func finishAll() {
        for save in held { save.resume(throwing: CancellationError()) }
        held = []
    }
}
