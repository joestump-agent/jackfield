//
//  ConversationSaveScopeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Changing one chat must not depend on the rest of the library. The other chats here hold JSON that
/// cannot be decoded and attachments that cannot be read, so a change that touches one of them fails.
@MainActor
final class ConversationSaveScopeTests: XCTestCase {
    // MARK: - Properties

    private var documentsURL: URL!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        documentsURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: documentsURL.appendingPathComponent("Conversations", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: documentsURL)
        documentsURL = nil
        try await super.tearDown()
    }

    // MARK: - Scope

    func test_save_existingChatAmong300_readsOnlyItsOwnFiles() async throws {
        // Given
        let base = try storeConversationWithAttachment()
        try seedUnreadableLibrary(count: 299)
        let inlineBytes = Data("inline".utf8)
        var updated = base
        updated.title = "Updated"
        updated.messages.append(ChatMessage(role: .user, content: "More", attachments: [
            ChatMessage.Attachment(
                type: .image, fileName: "new.png", mimeType: "image/png",
                fileRelativePath: "", transientData: inlineBytes
            )
        ]))

        // When
        let saved = try await makeStorage().saveSynchronizing(updated, expectedBase: base, synchronize: false)

        // Then
        XCTAssertEqual(saved?.title, "Updated")
        XCTAssertEqual(try storedConversation(base.id).title, "Updated")
        let added = try XCTUnwrap(saved?.messages.last?.attachments.first)
        XCTAssertEqual(try Data(contentsOf: documentsURL.appendingPathComponent(added.fileRelativePath)), inlineBytes)
    }

    func test_save_newChatAmong300_readsOnlyItsOwnFiles() async throws {
        // Given
        try seedUnreadableLibrary(count: 299)
        let conversation = Conversation(title: "New", modelId: "model")

        // When
        let saved = try await makeStorage().saveSynchronizing(conversation, expectedBase: nil, synchronize: false)

        // Then
        XCTAssertEqual(saved?.id, conversation.id)
        XCTAssertEqual(try storedConversation(conversation.id).title, "New")
    }

    func test_setPinnedAndRename_among300_readOnlyTheChangedChat() async throws {
        // Given
        let base = try storeConversationWithAttachment()
        try seedUnreadableLibrary(count: 299)
        let storage = makeStorage()

        // When
        _ = try await storage.setPinned(true, conversationId: base.id, synchronize: false)
        _ = try await storage.rename(base.id, title: "Renamed", synchronize: false)

        // Then
        let stored = try storedConversation(base.id)
        XCTAssertTrue(stored.isPinned)
        XCTAssertEqual(stored.title, "Renamed")
    }

    func test_updateTags_reusesTheColorAnotherChatGaveTheTag() async throws {
        // Given
        let storage = makeStorage()
        var other = Conversation(title: "Other", modelId: "model")
        other.tags = [ConversationTag(name: "Work", color: .red)]
        let conversation = Conversation(title: "Mine", modelId: "model")
        try await storage.save(other)
        try await storage.save(conversation)

        // When
        let updated = try await storage.updateTags(
            conversation.id, tags: [ConversationTag(name: "Work", color: .blue)], synchronize: false
        )

        // Then
        XCTAssertEqual(updated?.tags, [ConversationTag(name: "Work", color: .red)])
    }

    func test_repositorySave_anotherChatDamaged_reportsTheStoredChatAsSaved() async throws {
        // Given
        try seedUnreadableLibrary(count: 1)
        let settingsManager = MockSettingsManager()
        settingsManager.isCloudSyncEnabled = false
        let repository = ConversationRepository(settingsManager: settingsManager, storage: makeStorage())
        let conversation = Conversation(title: "New", modelId: "model")

        // When
        let saved = try await repository.save(conversation)

        // Then
        XCTAssertEqual(saved.id, conversation.id)
        XCTAssertEqual(try storedConversation(conversation.id).title, "New")
        do {
            _ = try await repository.loadLocal()
            XCTFail("Loading the history must still report the damaged chat")
        } catch {
            XCTAssertTrue(error is DecodingError)
        }
    }

    // MARK: - Errors

    func test_save_missingAttachmentFile_throwsMissingAttachment() async throws {
        let conversationId = UUID()
        let conversation = makeConversation(
            id: conversationId, attachment: makeAttachment(folder: conversationId)
        )

        await assertSave(conversation, throws: .missingAttachment)
    }

    func test_save_attachmentPathOutsideTheStore_throwsInvalidAttachmentPath() async throws {
        let conversationId = UUID()
        let attachment = ChatMessage.Attachment(
            type: .image, fileName: "image.png", mimeType: "image/png",
            fileRelativePath: "Attachments/\(conversationId.uuidString)/../../secret.png"
        )

        await assertSave(makeConversation(id: conversationId, attachment: attachment), throws: .invalidAttachmentPath)
    }

    func test_save_attachmentOwnedByAnotherStoredChat_throwsInvalidAttachmentPath() async throws {
        let owner = try storeConversationWithAttachment()
        let attachment = try XCTUnwrap(owner.messages.first?.attachments.first)

        await assertSave(makeConversation(id: UUID(), attachment: attachment), throws: .invalidAttachmentPath)
    }

    func test_save_inlineBytesConflictWithStoredFile_throwsAndKeepsTheFile() async throws {
        let owner = try storeConversationWithAttachment()
        let stored = try XCTUnwrap(owner.messages.first?.attachments.first)
        let conflicting = ChatMessage.Attachment(
            id: stored.id, type: stored.type, fileName: stored.fileName, mimeType: stored.mimeType,
            fileRelativePath: stored.fileRelativePath, transientData: Data("different".utf8)
        )

        await assertSave(makeConversation(id: owner.id, attachment: conflicting), throws: .invalidConversationData)
        XCTAssertEqual(
            try Data(contentsOf: documentsURL.appendingPathComponent(stored.fileRelativePath)),
            Self.attachmentBytes
        )
    }

    func test_save_fileNameThatIsNotAnId_throwsInvalidConversationData() async throws {
        try Data("{}".utf8).write(to: documentsURL.appendingPathComponent("Conversations/Copy 2.json"))

        await assertSave(Conversation(modelId: "model"), throws: .invalidConversationData)
    }

    func test_save_attachmentInLegacyPendingFolder_movesItUnderTheChat() async throws {
        // Given
        let conversationId = UUID()
        let attachment = makeAttachment(folder: UUID())
        try writeAttachment(attachment)

        // When
        let saved = try await makeStorage().saveSynchronizing(
            makeConversation(id: conversationId, attachment: attachment), expectedBase: nil, synchronize: false
        )

        // Then
        let path = try XCTUnwrap(saved?.messages.first?.attachments.first).fileRelativePath
        XCTAssertTrue(path.hasPrefix("Attachments/\(conversationId.uuidString)/"))
        XCTAssertEqual(try Data(contentsOf: documentsURL.appendingPathComponent(path)), Self.attachmentBytes)
    }
}

// MARK: - Private

private extension ConversationSaveScopeTests {
    static let attachmentBytes = Data("attachment".utf8)

    func makeStorage() -> ConversationStorage {
        ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: documentsURL)
    }

    func conversationURL(_ id: UUID) -> URL {
        documentsURL.appendingPathComponent("Conversations/\(id.uuidString).json")
    }

    func storedConversation(_ id: UUID) throws -> Conversation {
        try SyncJSONCoding.makeDecoder().decode(Conversation.self, from: Data(contentsOf: conversationURL(id)))
    }

    func makeAttachment(folder: UUID) -> ChatMessage.Attachment {
        let id = UUID()
        return ChatMessage.Attachment(
            id: id, type: .image, fileName: "image.png", mimeType: "image/png",
            fileRelativePath: "Attachments/\(folder.uuidString)/\(id.uuidString).png"
        )
    }

    func makeConversation(id: UUID, attachment: ChatMessage.Attachment) -> Conversation {
        Conversation(
            id: id, modelId: "model",
            messages: [ChatMessage(role: .user, content: "Image", attachments: [attachment])]
        )
    }

    func writeAttachment(_ attachment: ChatMessage.Attachment) throws {
        let url = documentsURL.appendingPathComponent(attachment.fileRelativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.attachmentBytes.write(to: url)
    }

    func storeConversationWithAttachment() throws -> Conversation {
        let id = UUID()
        let attachment = makeAttachment(folder: id)
        try writeAttachment(attachment)
        let data = try SyncJSONCoding.makeEncoder().encode(makeConversation(id: id, attachment: attachment))
        try data.write(to: conversationURL(id))
        return try storedConversation(id)
    }

    func seedUnreadableLibrary(count: Int) throws {
        for _ in 0..<count {
            let id = UUID()
            try Data("damaged".utf8).write(to: conversationURL(id))
            let attachment = makeAttachment(folder: id)
            try writeAttachment(attachment)
            let url = documentsURL.appendingPathComponent(attachment.fileRelativePath)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
            XCTAssertThrowsError(try Data(contentsOf: url))
        }
    }

    func assertSave(
        _ conversation: Conversation,
        throws expected: CloudSyncError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await makeStorage().saveSynchronizing(conversation, expectedBase: nil, synchronize: false)
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? CloudSyncError, expected, file: file, line: line)
        }
    }
}
