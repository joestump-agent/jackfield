//
//  ConversationTransactionScopeTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Every change must name the files it touches. These tests fail a change after it has written, and
/// compare the whole store with the one it started from, so a file left out shows up here.
@MainActor
final class ConversationTransactionScopeTests: XCTestCase {
    // MARK: - Properties

    private var documentsURL: URL!
    private var cloud: MockCloudSyncManager!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        documentsURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for folder in ["Conversations", "ConversationPendingMutations"] {
            try FileManager.default.createDirectory(
                at: documentsURL.appendingPathComponent(folder), withIntermediateDirectories: true
            )
        }
        cloud = MockCloudSyncManager()
    }

    override func tearDown() async throws {
        for folder in ["Conversations", "ConversationPendingMutations"] {
            try? setPermissions(0o755, of: folder)
        }
        try? FileManager.default.removeItem(at: documentsURL)
        documentsURL = nil
        cloud = nil
        try await super.tearDown()
    }

    // MARK: - Library Size

    func test_changeOneChatAmong300_copiesOnlyItsOwnFiles() async throws {
        // Given: 299 chats whose files cannot be read, so copying one of them fails.
        let storage = makeStorage()
        let conversation = try storeConversation(attachments: ["old.png"])
        try seedUnreadableLibrary(count: 299)
        var updated = conversation
        updated.title = "Updated"

        // When
        try await storage.persistLocalMutation(
            updated, replacing: conversation, pendingBase: conversation, attachmentData: [:]
        )

        // Then
        let stored = try await storage.loadLocalConversation(id: conversation.id)
        XCTAssertEqual(stored?.title, "Updated")
    }

    func test_deleteOneChatAmong300_copiesOnlyItsOwnFiles() async throws {
        // Given
        let conversation = try storeConversation(attachments: ["old.png"])
        try seedUnreadableLibrary(count: 299)

        // When
        try await makeStorage().delete(conversation.id, synchronize: false)

        // Then
        XCTAssertFalse(exists("Conversations/\(conversation.id.uuidString).json"))
        XCTAssertFalse(exists("Attachments/\(conversation.id.uuidString)"))
        XCTAssertTrue(pendingBackups().isEmpty)
    }

    // MARK: - Rollback

    func test_mutationFailingAtTheChatFile_restoresAttachmentsAndPendingBase() async throws {
        // Given
        let conversation = try storeConversation(attachments: ["old.png"])
        let before = try ConversationStoreTree.files(at: documentsURL)
        var updated = conversation
        updated.messages[0].attachments = [attachment("new.png", in: conversation.id)]
        let newKey = CloudAttachmentKey(conversationId: conversation.id, fileName: "new.png")
        try setPermissions(0o555, of: "Conversations")

        // When
        await assertThrows {
            try await self.makeStorage().persistLocalMutation(
                updated, replacing: conversation, pendingBase: conversation,
                attachmentData: [newKey: Data("new".utf8)]
            )
        }

        // Then
        XCTAssertEqual(try ConversationStoreTree.files(at: documentsURL), before)
        XCTAssertTrue(pendingBackups().isEmpty)
    }

    func test_deleteFailingAtTheAttachments_restoresEverything() async throws {
        // Given
        let conversation = try storeConversation(attachments: ["old.png"])
        let setup = makeStorage()
        try await setup.savePendingMutationBase(conversation)
        try await setup.savePendingDeletion(conversationId: conversation.id)
        try await setup.writeAgentBindings([ConversationAgentBinding(conversationId: conversation.id, agentID: "a")])
        try await setup.writeFolderState(ConversationFolderState(
            folders: [], memberships: [.init(conversationId: conversation.id, folderId: nil, updatedAt: Date())],
            tombstones: []
        ))
        let before = try ConversationStoreTree.files(at: documentsURL)
        let attachments = MockAttachmentRepository()
        attachments.deleteAllError = CocoaError(.fileWriteUnknown)

        // When
        await assertThrows {
            try await self.makeStorage(attachments: attachments).delete(conversation.id, synchronize: false)
        }

        // Then
        XCTAssertEqual(try ConversationStoreTree.files(at: documentsURL), before)
        XCTAssertTrue(pendingBackups().isEmpty)
    }

    func test_importFailingAtTheChatFile_removesFoldersBindingsAndAttachments() async throws {
        // Given
        let before = try ConversationStoreTree.files(at: documentsURL)
        let folder = ConversationFolder(id: UUID(), name: "Imported", updatedAt: Date())
        let imported = Conversation(modelId: "model", messages: [
            ChatMessage(role: .user, content: "Image", attachments: [ChatMessage.Attachment(
                type: .image, fileName: "image.png", mimeType: "image/png",
                fileRelativePath: "", transientData: Data("image".utf8)
            )])
        ])
        try setPermissions(0o555, of: "Conversations")

        // When
        await assertThrows {
            _ = try await self.makeStorage().importBatch(
                [imported],
                organization: ConversationFolderSnapshot(folders: [folder], memberships: []),
                agentBindings: [ConversationAgentBinding(conversationId: imported.id, agentID: "a")]
            )
        }

        // Then
        XCTAssertEqual(try ConversationStoreTree.files(at: documentsURL), before)
        XCTAssertTrue(pendingBackups().isEmpty)
    }

    func test_targetMigrationFailingAtItsLastWrite_restoresEverything() async throws {
        // Given: a folder where the marker belongs, so the last write fails.
        let conversation = try storeConversation(modelId: "kagent:default/reviewer")
        let setup = makeStorage()
        try await setup.savePendingMutationBase(conversation)
        try await setup.writeAgentBindings([ConversationAgentBinding(
            conversationId: conversation.id, agentID: "default/reviewer", sessionID: "session"
        )])
        let markerURL = documentsURL.appendingPathComponent(ConversationStorage.agentTargetMigrationFileName)
        try FileManager.default.createDirectory(at: markerURL, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: markerURL.appendingPathComponent("file"))
        let before = try ConversationStoreTree.files(at: documentsURL)

        // When
        await assertThrows { try await self.makeStorage().migrateLegacyAgentTargetsIfNeeded() }

        // Then
        XCTAssertEqual(try ConversationStoreTree.files(at: documentsURL), before)
        XCTAssertTrue(pendingBackups().isEmpty)
    }

    func test_identityMigrationFailingAtThePendingBase_restoresTheChat() async throws {
        // Given
        let record = A2AAgentRecord(
            id: "1E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5B",
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "", name: "Agent", description: "", skills: [], authentication: .none
        )
        let conversation = try storeConversation(modelId: Conversation.agentModelID(for: record.id))
        try await makeStorage().savePendingMutationBase(conversation)
        let before = try ConversationStoreTree.files(at: documentsURL)
        try setPermissions(0o555, of: "ConversationPendingMutations")

        // When
        await assertThrows { try await self.makeStorage().migrateAgentIdentityReferences(agentRecords: [record]) }

        // Then
        XCTAssertEqual(try ConversationStoreTree.files(at: documentsURL), before)
        XCTAssertTrue(pendingBackups().isEmpty)
    }

    // MARK: - Synchronization

    /// The cloud write is the last step of a synchronization, after every local file has changed.
    func test_synchronizeStoppedAtTheCloudWrite_restoresEverythingAndCopiesOnlyChangedChats() async throws {
        // Given
        let unchanged = try storeConversation(attachments: ["keep.png"])
        let changed = try storeConversation(attachments: ["old.png"])
        let deleted = try storeConversation(attachments: ["gone.png"])
        let added = Conversation(title: "Added", modelId: "model")
        let storage = makeStorage()
        try await storage.savePendingMutationBase(changed)
        try await storage.savePendingDeletion(conversationId: deleted.id)
        try await storage.writeAgentBindings([ConversationAgentBinding(conversationId: changed.id, agentID: "a")])
        cloud.cloudConversations = [try newer(changed, attachments: ["new.png"]), unchanged, added]
        cloud.cloudAttachmentData = [
            CloudAttachmentKey(conversationId: changed.id, fileName: "new.png"): Data("new".utf8),
            CloudAttachmentKey(conversationId: unchanged.id, fileName: "keep.png"): Self.attachmentBytes
        ]
        let before = try ConversationStoreTree.files(at: documentsURL)
        let documentsURL = try XCTUnwrap(documentsURL)
        let crashURL = documentsURL.appendingPathExtension("crash")
        defer { try? FileManager.default.removeItem(at: crashURL) }
        cloud.applyConversationHandler = {
            try FileManager.default.copyItem(at: documentsURL, to: crashURL)
            throw CocoaError(.fileWriteUnknown)
        }

        // When
        let result = await storage.synchronize()

        // Then: the failed run is rolled back.
        XCTAssertEqual(result, .failed)
        XCTAssertEqual(try ConversationStoreTree.files(at: documentsURL), before)

        // Then: the store as a crash would have left it had changed, and is restored on launch.
        XCTAssertNotEqual(try ConversationStoreTree.files(at: crashURL), before)
        let copied = try copiedChatFiles(at: crashURL)
        XCTAssertTrue(copied.contains("Conversations/\(changed.id.uuidString).json"))
        XCTAssertTrue(copied.contains("Conversations/\(deleted.id.uuidString).json"))
        XCTAssertFalse(copied.contains { $0.contains(unchanged.id.uuidString) })
        try await ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: crashURL)
            .ensureDirectoryExists()
        XCTAssertEqual(try ConversationStoreTree.files(at: crashURL), before)
    }
}

// MARK: - Private

private extension ConversationTransactionScopeTests {
    static let attachmentBytes = Data("image".utf8)

    func makeStorage(attachments: AttachmentRepositoryProtocol? = nil) -> ConversationStorage {
        ConversationStorage(
            cloudSyncManager: cloud, attachmentRepository: attachments, baseDirectory: documentsURL
        )
    }

    func attachment(_ fileName: String, in conversationId: UUID) -> ChatMessage.Attachment {
        ChatMessage.Attachment(
            type: .image, fileName: fileName, mimeType: "image/png",
            fileRelativePath: "Attachments/\(conversationId.uuidString)/\(fileName)"
        )
    }

    func storeConversation(modelId: String = "model", attachments: [String] = []) throws -> Conversation {
        let id = UUID()
        let conversation = Conversation(id: id, title: "Original", modelId: modelId, messages: [
            ChatMessage(role: .user, content: "Hello", attachments: attachments.map { attachment($0, in: id) })
        ])
        for fileName in attachments {
            try write(Self.attachmentBytes, to: "Attachments/\(id.uuidString)/\(fileName)")
        }
        let data = try SyncJSONCoding.makeEncoder().encode(conversation)
        try write(data, to: "Conversations/\(id.uuidString).json")
        return try SyncJSONCoding.makeDecoder().decode(Conversation.self, from: data)
    }

    func newer(_ conversation: Conversation, attachments: [String]) throws -> Conversation {
        var newer = conversation
        newer.title = "Newer"
        newer.messages[0].attachments = attachments.map { attachment($0, in: conversation.id) }
        newer.updatedAt = conversation.updatedAt.addingTimeInterval(60)
        return newer
    }

    func write(_ data: Data, to path: String) throws {
        let url = documentsURL.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func seedUnreadableLibrary(count: Int) throws {
        for _ in 0..<count {
            let id = UUID()
            for path in ["Conversations/\(id.uuidString).json", "Attachments/\(id.uuidString)/image.png"] {
                try write(Data("unreadable".utf8), to: path)
                try setPermissions(0, of: path)
                XCTAssertThrowsError(try Data(contentsOf: documentsURL.appendingPathComponent(path)))
            }
        }
    }

    func setPermissions(_ permissions: Int, of path: String) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions], ofItemAtPath: documentsURL.appendingPathComponent(path).path
        )
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: documentsURL.appendingPathComponent(path).path)
    }

    func pendingBackups() -> [String] {
        let path = documentsURL.appendingPathComponent("ConversationRecovery/Transactions").path
        return (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    func copiedChatFiles(at rootURL: URL) throws -> [String] {
        let transactionsURL = rootURL.appendingPathComponent("ConversationRecovery/Transactions")
        let backups = try FileManager.default.contentsOfDirectory(
            at: transactionsURL, includingPropertiesForKeys: nil
        )
        let backup = try XCTUnwrap(backups.first)
        return try FileManager.default.subpathsOfDirectory(atPath: backup.appendingPathComponent("Files").path)
    }

    func assertThrows(
        _ body: () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            try await body()
            XCTFail("Expected the change to fail", file: file, line: line)
        } catch {
            // The store is compared by the caller.
        }
    }
}
