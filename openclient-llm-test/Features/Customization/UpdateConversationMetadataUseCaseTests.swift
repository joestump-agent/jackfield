//
//  UpdateConversationMetadataUseCaseTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Update Conversation Metadata Use Case Tests
//
// Tests for automatic and manual conversation metadata generation: field eligibility,
// user-owned field preservation, tag case-insensitive reuse, existing project filtering,
// missing assistant reply skips, and ledger state updates.
//
// @joestump 12/22/2026 - Created for conversation metadata use case tests.

@MainActor
final class UpdateConversationMetadataUseCaseTests: XCTestCase {
    // MARK: - Helper Doubles

    private final class MockGenerator: CustomizationGeneratorProtocol, @unchecked Sendable {
        var metadataToReturn: CustomizationMetadata?
        var shouldThrowError: Error?
        var generateMetadataCallCount = 0

        func generateMetadata(
            targetContext: String,
            existingTagNames: [String],
            existingProjectNames: [String],
            transcriptExcerpt: String
        ) async throws -> CustomizationMetadata? {
            generateMetadataCallCount += 1
            if let shouldThrowError { throw shouldThrowError }
            return metadataToReturn
        }

        func generateStarterPool(
            agentContext: String?,
            recentConversationSummaries: [String]
        ) async throws -> CustomizationStarterPool? {
            nil
        }
    }

    private final class MockFolderRepository: ConversationFolderRepositoryProtocol, @unchecked Sendable {
        var snapshot = ConversationFolderSnapshot(folders: [], memberships: [])
        var movedIDs: [UUID] = []
        var movedFolderID: UUID?

        func load() async throws -> ConversationFolderSnapshot {
            snapshot
        }

        func create(name: String) async throws -> ConversationFolder {
            let folder = ConversationFolder(id: UUID(), name: name, updatedAt: Date())
            let updatedSnapshot = snapshot.folders + [folder]
            snapshot = ConversationFolderSnapshot(folders: updatedSnapshot, memberships: snapshot.memberships)
            return folder
        }

        func rename(_ id: UUID, name: String) async throws {
            guard let index = snapshot.folders.firstIndex(where: { $0.id == id }) else {
                throw CloudSyncError.invalidConversationData
            }
            let updated = ConversationFolder(
                id: id,
                name: name,
                updatedAt: Date()
            )
            var folders = snapshot.folders
            folders[index] = updated
            snapshot = ConversationFolderSnapshot(folders: folders, memberships: snapshot.memberships)
        }

        func delete(_ id: UUID) async throws {
            snapshot = ConversationFolderSnapshot(
                folders: snapshot.folders.filter { $0.id != id },
                memberships: snapshot.memberships.filter { $0.folderId != id }
            )
        }

        func move(_ conversationIDs: [UUID], to folderID: UUID?) async throws {
            movedIDs = conversationIDs
            movedFolderID = folderID
        }
    }

    // MARK: - Properties

    private var repository: MockConversationRepository!
    private var folderRepository: MockFolderRepository!
    private var generator: MockGenerator!
    private var settingsManager: MockSettingsManager!
    private var sut: UpdateConversationMetadataUseCase!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = MockConversationRepository()
        folderRepository = MockFolderRepository()
        generator = MockGenerator()
        settingsManager = MockSettingsManager()
        sut = UpdateConversationMetadataUseCase(
            generator: generator,
            repository: repository,
            folderRepository: folderRepository,
            settingsManager: settingsManager
        )
    }

    override func tearDown() async throws {
        sut = nil
        settingsManager = nil
        generator = nil
        folderRepository = nil
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Gating and Skips

    func test_execute_noCustomizationModelSelected_returnsNilWithoutGenerating() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = nil
        let conv = makeConversation(title: "New Conversation", hasAssistantReply: true)
        repository.conversations = [conv]

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(generator.generateMetadataCallCount, 0)
    }

    func test_execute_conversationNotFound_returnsNil() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"

        // When
        let result = try await sut.execute(conversationId: UUID(), isAutomaticRun: true)

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(generator.generateMetadataCallCount, 0)
    }

    func test_execute_noAssistantMessages_returnsNil() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let conv = makeConversation(title: "New Conversation", hasAssistantReply: false)
        repository.conversations = [conv]

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        XCTAssertNil(result)
        XCTAssertEqual(generator.generateMetadataCallCount, 0)
    }

    func test_execute_automaticRunAlreadyCompleted_returnsConversationWithoutRegenerating() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let conv = makeConversation(title: "New Conversation", hasAssistantReply: true)
        repository.conversations = [conv]

        let record = CustomizationLedgerRecord(conversationId: conv.id, automaticRunCompleted: true)
        repository.customizationLedgerRecords = [record]

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        XCTAssertEqual(result?.id, conv.id)
        XCTAssertEqual(generator.generateMetadataCallCount, 0)
    }

    // MARK: - Tests — Field Eligibility & Updates

    func test_execute_placeholderTitle_generatesAndUpdatesTitleAndTagsAndFolder() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Plan a trip to Japan")
        let assistantMsg = ChatMessage(role: .assistant, content: "Here is a trip plan...")
        let derivedTitle = String(userMsg.content.prefix(50))
        let conv = Conversation(id: UUID(), title: derivedTitle, modelId: "gpt-5.2", messages: [userMsg, assistantMsg])
        repository.conversations = [conv]

        let folder = ConversationFolder(id: UUID(), name: "Travel", updatedAt: Date())
        folderRepository.snapshot = ConversationFolderSnapshot(folders: [folder], memberships: [])

        generator.metadataToReturn = CustomizationMetadata(title: "Japan Trip", tags: ["travel"], project: "Travel")

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        XCTAssertEqual(generator.generateMetadataCallCount, 1)
        XCTAssertEqual(result?.title, "Japan Trip")
        XCTAssertEqual(result?.tags.map(\.name), ["travel"])
        XCTAssertEqual(folderRepository.movedIDs, [conv.id])
        XCTAssertEqual(folderRepository.movedFolderID, folder.id)
    }

    func test_execute_userOwnedTitle_preservesUserTitle() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Hello world")
        let assistantMsg = ChatMessage(role: .assistant, content: "Hello!")
        let conv = Conversation(
            id: UUID(),
            title: "User Set Title",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [conv]

        let record = CustomizationLedgerRecord(conversationId: conv.id, isTitleUserOwned: true)
        repository.customizationLedgerRecords = [record]

        generator.metadataToReturn = CustomizationMetadata(title: "Generated Title", tags: ["tech"], project: nil)

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: false)

        // Then
        XCTAssertEqual(result?.title, "User Set Title")
        XCTAssertEqual(result?.tags.map(\.name), ["tech"])
    }

    func test_execute_userOwnedTags_preservesUserTags() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Hello world")
        let assistantMsg = ChatMessage(role: .assistant, content: "Hello!")
        let tag = ConversationTag(name: "swift", color: TagColor.blue)
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg],
            tags: [tag]
        )
        repository.conversations = [conv]

        let record = CustomizationLedgerRecord(conversationId: conv.id, areTagsUserOwned: true)
        repository.customizationLedgerRecords = [record]

        generator.metadataToReturn = CustomizationMetadata(title: "Tech Chat", tags: ["python"], project: nil)

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: false)

        // Then
        XCTAssertEqual(result?.tags.map(\.name), ["swift"])
    }

    func test_execute_userOwnedProject_preservesUserFolder() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Hello world")
        let assistantMsg = ChatMessage(role: .assistant, content: "Hello!")
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [conv]

        let record = CustomizationLedgerRecord(conversationId: conv.id, isProjectUserOwned: true)
        repository.customizationLedgerRecords = [record]

        let folder = ConversationFolder(id: UUID(), name: "Work", updatedAt: Date())
        folderRepository.snapshot = ConversationFolderSnapshot(folders: [folder], memberships: [])

        generator.metadataToReturn = CustomizationMetadata(title: "Tech Chat", tags: [], project: "Work")

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: false)

        // Then
        XCTAssertTrue(folderRepository.movedIDs.isEmpty)
        XCTAssertEqual(result?.title, "Tech Chat")
    }

    func test_execute_manualRun_withAllFieldsUserOwned_preservesTitleTagsAndProject() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Hello world")
        let assistantMsg = ChatMessage(role: .assistant, content: "Hello!")
        let tag = ConversationTag(name: "swift", color: TagColor.blue)
        let conv = Conversation(
            id: UUID(),
            title: "User Set Title",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg],
            tags: [tag]
        )
        repository.conversations = [conv]
        repository.customizationLedgerRecords = [CustomizationLedgerRecord(
            conversationId: conv.id,
            isTitleUserOwned: true,
            areTagsUserOwned: true,
            isProjectUserOwned: true
        )]

        let proposedFolder = ConversationFolder(id: UUID(), name: "Generated Project", updatedAt: Date())
        folderRepository.snapshot = ConversationFolderSnapshot(folders: [proposedFolder], memberships: [])
        generator.metadataToReturn = CustomizationMetadata(
            title: "Generated Title",
            tags: ["python"],
            project: "Generated Project"
        )

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: false)

        // Then
        XCTAssertEqual(result?.title, "User Set Title")
        XCTAssertEqual(result?.tags.map(\.name), ["swift"])
        XCTAssertEqual(repository.conversations.first?.title, "User Set Title")
        XCTAssertEqual(repository.conversations.first?.tags.map(\.name), ["swift"])
        XCTAssertTrue(folderRepository.movedIDs.isEmpty)
        XCTAssertTrue(repository.savedConversations.isEmpty)
    }

    func test_execute_existingTagReuse_reusesCaseInsensitiveNameAndColor() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let existingTag = ConversationTag(name: "Travel", color: TagColor.orange)
        let otherConv = Conversation(
            id: UUID(),
            title: "Old Trip",
            modelId: "gpt-5.2",
            messages: [],
            tags: [existingTag]
        )

        let userMsg = ChatMessage(role: .user, content: "Trip plan")
        let assistantMsg = ChatMessage(role: .assistant, content: "Here is your plan")
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [otherConv, conv]

        generator.metadataToReturn = CustomizationMetadata(title: "Trip", tags: ["travel"], project: nil)

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        XCTAssertEqual(result?.tags.first?.name, "Travel")
        XCTAssertEqual(result?.tags.first?.color, TagColor.orange)
    }

    func test_execute_proposedProjectDoesNotExist_doesNotMoveFolder() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Help me code")
        let assistantMsg = ChatMessage(role: .assistant, content: "Sure!")
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [conv]

        generator.metadataToReturn = CustomizationMetadata(title: "Coding", tags: [], project: "NonExistentFolder")

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        XCTAssertTrue(folderRepository.movedIDs.isEmpty)
        XCTAssertEqual(result?.title, "Coding")
    }

    func test_execute_manualRun_ignoresAutomaticRunCompletedFlag() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Help me code")
        let assistantMsg = ChatMessage(role: .assistant, content: "Sure!")
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [conv]

        let record = CustomizationLedgerRecord(conversationId: conv.id, automaticRunCompleted: true)
        repository.customizationLedgerRecords = [record]

        generator.metadataToReturn = CustomizationMetadata(title: "Updated Title", tags: ["code"], project: nil)

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: false)

        // Then
        XCTAssertEqual(generator.generateMetadataCallCount, 1)
        XCTAssertEqual(result?.title, "Updated Title")
    }

    func test_execute_automaticRun_marksAutomaticRunCompletedInLedger() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Help me code")
        let assistantMsg = ChatMessage(role: .assistant, content: "Sure!")
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [conv]

        generator.metadataToReturn = CustomizationMetadata(title: "Coding Chat", tags: [], project: nil)

        // When
        _ = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        let ledgerRecord = repository.customizationLedgerRecords.first(where: { $0.conversationId == conv.id })
        XCTAssertNotNil(ledgerRecord)
        XCTAssertTrue(ledgerRecord?.automaticRunCompleted == true)
    }

    func test_execute_placedConversation_preservesExistingProject() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Help me code")
        let assistantMsg = ChatMessage(role: .assistant, content: "Sure!")
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [conv]

        let existingFolder = ConversationFolder(id: UUID(), name: "Existing Project", updatedAt: Date())
        let otherFolder = ConversationFolder(id: UUID(), name: "Proposed Project", updatedAt: Date())
        folderRepository.snapshot = ConversationFolderSnapshot(
            folders: [existingFolder, otherFolder],
            memberships: [ConversationFolderMembership(conversationId: conv.id, folderId: existingFolder.id, updatedAt: Date())]
        )

        generator.metadataToReturn = CustomizationMetadata(title: "Coding Chat", tags: [], project: "Proposed Project")

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        XCTAssertTrue(folderRepository.movedIDs.isEmpty)
        XCTAssertEqual(result?.title, "Coding Chat")
    }

    func test_execute_newTagCreation_assignsColorAndTruncatesTo24Chars() async throws {
        // Given
        settingsManager.selectedCustomizationModelId = "gpt-5.2"
        let userMsg = ChatMessage(role: .user, content: "Help me code")
        let assistantMsg = ChatMessage(role: .assistant, content: "Sure!")
        let conv = Conversation(
            id: UUID(),
            title: "New Conversation",
            modelId: "gpt-5.2",
            messages: [userMsg, assistantMsg]
        )
        repository.conversations = [conv]

        let longTagName = String(repeating: "a", count: 30)
        generator.metadataToReturn = CustomizationMetadata(title: "Coding Chat", tags: [longTagName], project: nil)

        // When
        let result = try await sut.execute(conversationId: conv.id, isAutomaticRun: true)

        // Then
        let tag = result?.tags.first
        XCTAssertNotNil(tag)
        XCTAssertEqual(tag?.name, String(repeating: "a", count: 24))
        XCTAssertNotNil(tag?.color)
    }

    // MARK: - Private Helpers

    private func makeConversation(title: String, hasAssistantReply: Bool) -> Conversation {
        let userMsg = ChatMessage(role: .user, content: "First question")
        var messages = [userMsg]
        if hasAssistantReply {
            messages.append(ChatMessage(role: .assistant, content: "First answer"))
        }
        return Conversation(id: UUID(), title: title, modelId: "gpt-5.2", messages: messages)
    }
}
