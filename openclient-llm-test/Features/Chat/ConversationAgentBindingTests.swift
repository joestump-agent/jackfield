//
//  ConversationAgentBindingTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConversationAgentBindingTests: XCTestCase {
    func test_reservedAgentModelID_survivesConversationCodableRoundTrip() throws {
        // Given
        let agentID = UUID().uuidString
        let conversation = Conversation(
            modelId: Conversation.agentModelID(for: agentID),
            messages: [ChatMessage(role: .user, content: "hello")]
        )

        // When
        let data = try SyncJSONCoding.makeEncoder().encode(conversation)
        let decoded = try SyncJSONCoding.makeDecoder().decode(Conversation.self, from: data)

        // Then
        XCTAssertTrue(decoded.isAgentChat)
        XCTAssertEqual(decoded.modelId, "a2a:\(agentID)")
        XCTAssertEqual(decoded.agentID, agentID)
        let modelChat = Conversation(modelId: "gpt-5")
        XCTAssertFalse(modelChat.isAgentChat)
        XCTAssertNil(modelChat.agentID)
    }

    func test_saveAgentBinding_roundTripsThroughICloudSync() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let agentID = UUID().uuidString
        let chat = try await harness.deviceA.conversations.save(
            Conversation(modelId: Conversation.agentModelID(for: agentID))
        )
        try await harness.deviceA.conversations.saveAgentBinding(
            ConversationAgentBinding(conversationId: chat.id, agentID: agentID)
        )
        let firstSync = await harness.deviceA.conversations.synchronize()
        XCTAssertEqual(firstSync, .synchronized)

        // When
        _ = await harness.deviceB.conversations.synchronize()
        let onB = try await harness.deviceB.conversations.loadAgentBindings()
        let bindingOnB = try XCTUnwrap(onB.first)
        XCTAssertEqual(bindingOnB.conversationId, chat.id)
        XCTAssertEqual(bindingOnB.agentID, agentID)
        XCTAssertNil(bindingOnB.sessionID)
        XCTAssertNil(bindingOnB.contextID)
        XCTAssertNil(bindingOnB.lastTaskID)
        try await harness.deviceB.conversations.saveAgentBinding(
            ConversationAgentBinding(
                conversationId: chat.id, agentID: agentID,
                contextID: "context-1", lastTaskID: "task-1"
            )
        )
        _ = await harness.deviceB.conversations.synchronize()
        _ = await harness.deviceA.conversations.synchronize()

        // Then
        let secondSync = await harness.deviceB.conversations.synchronize()
        XCTAssertEqual(secondSync, .synchronized)
        let onA = try await harness.deviceA.conversations.loadAgentBindings()
        let binding = try XCTUnwrap(onA.first)
        XCTAssertNil(binding.sessionID)
        XCTAssertEqual(binding.contextID, "context-1")
        XCTAssertEqual(binding.lastTaskID, "task-1")
        let settledOnB = try await harness.deviceB.conversations.loadAgentBindings()
        XCTAssertEqual(onA, settledOnB)
        let cloud = try harness.deviceA.cloud.loadConversationSyncSnapshot()
        XCTAssertEqual(cloud.agentBindings.count, 1)
        let cloudFile = harness.cloudDocumentsURL
            .appendingPathComponent("ConversationAgentBindings/\(chat.id.uuidString).json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloudFile.path))
    }

    func test_deleteAgentConversation_keepsTheBindingAsTheContextsTombstone() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let chat = try await harness.deviceA.conversations.save(Conversation(modelId: "kagent:default/reviewer"))
        try await harness.deviceA.conversations.saveAgentBinding(
            ConversationAgentBinding(conversationId: chat.id, agentID: "default/reviewer", sessionID: "session-1")
        )
        _ = await harness.deviceA.conversations.synchronize()
        _ = await harness.deviceB.conversations.synchronize()
        let bindingCount = try await harness.deviceB.conversations.loadAgentBindings().count
        XCTAssertEqual(bindingCount, 1)

        // When
        try await harness.deviceA.conversations.delete(chat.id)
        _ = await harness.deviceB.conversations.synchronize()

        // Then
        let snapshot = try await harness.deviceB.conversations.loadBackupSnapshot()
        XCTAssertTrue(snapshot.conversations.isEmpty)
        // The deleted conversation's binding stays behind as the tombstone of its agent context,
        // on every device: the recents reconcile skips a context a binding names, so the deleted
        // chat does not come back while the agent still lists its context.
        let binding = try XCTUnwrap(snapshot.agentBindings.first)
        XCTAssertEqual(snapshot.agentBindings.count, 1)
        XCTAssertEqual(binding.conversationId, chat.id)
        XCTAssertEqual(binding.agentID, "default/reviewer")
        XCTAssertEqual(binding.sessionID, "session-1")
    }

    func test_olderBuildRewriteOfSyncedAgentConversation_keepsBinding() async throws {
        // Given
        let harness = try TwoDeviceCloudHarness()
        let agentID = UUID().uuidString
        let chat = try await harness.deviceA.conversations.save(
            Conversation(modelId: Conversation.agentModelID(for: agentID))
        )
        try await harness.deviceA.conversations.saveAgentBinding(
            ConversationAgentBinding(
                conversationId: chat.id, agentID: agentID,
                contextID: "context-1", lastTaskID: "task-1"
            )
        )
        _ = await harness.deviceA.conversations.synchronize()
        _ = await harness.deviceB.conversations.synchronize()

        // When: an older build only knows the conversation record, so it rewrites just that.
        _ = try await harness.deviceB.conversations.rename(chat.id, title: "Renamed on the old build")
        _ = await harness.deviceA.conversations.synchronize()

        // Then
        _ = await harness.deviceB.conversations.synchronize()
        let onA = try await harness.deviceA.conversations.loadBackupSnapshot()
        let onB = try await harness.deviceB.conversations.loadBackupSnapshot()
        XCTAssertEqual(onA.conversations.first?.title, "Renamed on the old build")
        XCTAssertEqual(onA.agentBindings.count, 1)
        XCTAssertEqual(onA.agentBindings, onB.agentBindings)
        XCTAssertNil(onA.agentBindings.first?.sessionID)
        XCTAssertEqual(onA.agentBindings.first?.contextID, "context-1")
        XCTAssertEqual(onA.agentBindings.first?.lastTaskID, "task-1")
        XCTAssertEqual(onA.agentBindings.first?.agentID, agentID)
    }

    func test_backupV2_carriesAgentBindingsAndRemapsOnImport() async throws {
        // Given
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        let chat = try await repository.save(Conversation(modelId: "kagent:default/reviewer"))
        try await repository.saveAgentBinding(
            ConversationAgentBinding(
                conversationId: chat.id, agentID: "default/reviewer",
                sessionID: "session-1", lastTaskID: "task-1"
            )
        )
        let backup = try await ExportBackupUseCase(
            loadConversationsUseCase: LoadConversationsUseCase(repository: repository)
        ).execute()

        // When
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(ConversationExportDocument.self, from: backup)
        let importedDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: importedDirectory) }
        let importedStorage = ConversationStorage(
            cloudSyncManager: MockCloudSyncManager(), baseDirectory: importedDirectory
        )
        let result = try await ImportConversationsUseCase(
            saveConversationUseCase: SaveConversationUseCase(repository: ConversationRepository(
                settingsManager: MockSettingsManager(), storage: importedStorage
            )),
            loadConversationsUseCase: LoadConversationsUseCase(repository: ConversationRepository(
                settingsManager: MockSettingsManager(), storage: importedStorage
            ))
        ).execute(backup)

        // Then
        XCTAssertEqual(document.version, 2)
        XCTAssertEqual(result.importedConversationCount, 1)
        let snapshot = try await importedStorage.loadBackupSnapshot()
        let restored = try XCTUnwrap(snapshot.conversations.first)
        XCTAssertNotEqual(restored.id, chat.id)
        let binding = try XCTUnwrap(snapshot.agentBindings.first)
        XCTAssertEqual(binding.conversationId, restored.id)
        XCTAssertEqual(binding.agentID, "default/reviewer")
        XCTAssertEqual(binding.sessionID, "session-1")
        XCTAssertEqual(binding.lastTaskID, "task-1")
    }

    func test_backupV1_stillImports() async throws {
        // Given
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let chat = Conversation(modelId: "kagent:default/reviewer")
        let document = ConversationExportDocument(conversations: [.init(
            conversation: chat, attachments: []
        )])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try encoder.encode(document)) as? [String: Any])
        object["version"] = 1
        object.removeValue(forKey: "agentBindings")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        // When
        let importedDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: importedDirectory) }
        let importedStorage = ConversationStorage(
            cloudSyncManager: MockCloudSyncManager(), baseDirectory: importedDirectory
        )
        let result = try await ImportConversationsUseCase(
            saveConversationUseCase: SaveConversationUseCase(repository: ConversationRepository(
                settingsManager: MockSettingsManager(), storage: importedStorage
            )),
            loadConversationsUseCase: LoadConversationsUseCase(repository: ConversationRepository(
                settingsManager: MockSettingsManager(), storage: importedStorage
            ))
        ).execute(legacy)

        // Then
        XCTAssertEqual(result.importedConversationCount, 1)
        let snapshot = try await importedStorage.loadBackupSnapshot()
        XCTAssertEqual(snapshot.conversations.count, 1)
        XCTAssertEqual(snapshot.conversations.first?.modelId, "kagent:default/reviewer")
        XCTAssertTrue(snapshot.agentBindings.isEmpty)
    }

    func test_saveAgentBinding_withoutASignIn_keepsTheOneTheBindingHad() async throws {
        // Given
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        let chat = try await repository.save(Conversation(modelId: "kagent:default/reviewer"))
        try await repository.saveAgentBinding(
            ConversationAgentBinding(
                conversationId: chat.id, agentID: "default/reviewer", sessionID: "session-1",
                signInID: "https://kagent.example|user-1"
            )
        )

        // When: a chat writes the binding again, naming no sign-in.
        try await repository.saveAgentBinding(
            ConversationAgentBinding(
                conversationId: chat.id, agentID: "default/reviewer", sessionID: "session-1", lastTaskID: "task-1"
            )
        )

        // Then
        let bindings = try await repository.loadAgentBindings()
        let binding = try XCTUnwrap(bindings.first)
        XCTAssertEqual(binding.lastTaskID, "task-1")
        XCTAssertEqual(binding.signInID, "https://kagent.example|user-1")
    }

    func test_backup_leavesTheSignInOut() async throws {
        // Given
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        let chat = try await repository.save(Conversation(modelId: "kagent:default/reviewer"))
        try await repository.saveAgentBinding(
            ConversationAgentBinding(
                conversationId: chat.id, agentID: "default/reviewer", sessionID: "session-1",
                signInID: "https://kagent.example|user-1"
            )
        )

        // When
        let backup = try await ExportBackupUseCase(
            loadConversationsUseCase: LoadConversationsUseCase(repository: repository)
        ).execute()

        // Then: the document is version 2 and carries the session, and no account to match it to.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(ConversationExportDocument.self, from: backup)
        XCTAssertEqual(document.version, 2)
        XCTAssertEqual(document.agentBindings?.first?.sessionID, "session-1")
        XCTAssertNil(document.agentBindings?.first?.contextID)
        XCTAssertNil(document.agentBindings?.first?.signInID)
    }

    func test_singleConversationExport_carriesTheConversationsBinding() throws {
        // Given
        let chat = Conversation(modelId: "kagent:default/reviewer")
        let binding = ConversationAgentBinding(
            conversationId: chat.id, agentID: "default/reviewer", sessionID: "session-1"
        )

        // When
        let data = try ExportConversationUseCase().execute(chat, agentBindings: [binding])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(ConversationExportDocument.self, from: data)

        // Then: an agent chat keeps its session through an export of its own.
        XCTAssertEqual(document.version, 2)
        XCTAssertEqual(document.agentBindings?.map(\.sessionID), ["session-1"])
        XCTAssertEqual(document.agentBindings?.map(\.contextID), [nil])
        XCTAssertEqual(document.agentBindings?.map(\.lastTaskID), [nil])
        XCTAssertNil(document.folders)
        XCTAssertNil(document.memberships)
    }

    func test_binding_withoutContextID_decodesFromThePreviousShape() throws {
        // Given
        let json = """
            {
              "conversationId": "00000000-0000-0000-0000-000000000001",
              "agentID": "default/reviewer",
              "sessionID": "session-1",
              "lastTaskID": "task-1",
              "signInID": "https://kagent.example|user-1",
              "updatedAt": "2026-12-20T00:00:00Z"
            }
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // When
        let binding = try decoder.decode(ConversationAgentBinding.self, from: Data(json.utf8))

        // Then
        XCTAssertEqual(binding.agentID, "default/reviewer")
        XCTAssertEqual(binding.sessionID, "session-1")
        XCTAssertNil(binding.contextID)
        XCTAssertEqual(binding.lastTaskID, "task-1")
    }

    func test_binding_withContextID_roundTrips() throws {
        // Given
        let binding = ConversationAgentBinding(
            conversationId: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001")),
            agentID: "default/reviewer",
            sessionID: "session-1",
            contextID: "context-1",
            lastTaskID: "task-1",
            signInID: "https://kagent.example|user-1",
            updatedAt: Date(timeIntervalSince1970: 1_766_188_800)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // When
        let data = try encoder.encode(binding)
        let decoded = try decoder.decode(ConversationAgentBinding.self, from: data)

        // Then
        XCTAssertEqual(decoded, binding)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"contextID\":\"context-1\""))
    }

    func test_localTransactionRollback_restoresTheBindings() async throws {
        // Given
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let chat = Conversation(modelId: "kagent:default/reviewer")
        try await storage.saveAgentBinding(
            ConversationAgentBinding(conversationId: chat.id, agentID: "default/reviewer"), synchronize: false
        )
        let fileURL = directory.appendingPathComponent(ConversationAgentBinding.fileName)
        let before = try String(contentsOf: fileURL, encoding: .utf8)
        let transaction = try ConversationLocalTransaction(fileManager: .default, documentsURL: directory)

        // When: a write lands inside the transaction, and the transaction is rolled back. The write
        // goes to the store the way a transaction's own steps do: a save through the storage would
        // first recover pending transactions, which rolls this one back before the test does.
        try await storage.writeAgentBindings([
            ConversationAgentBinding(conversationId: chat.id, agentID: "default/reviewer", sessionID: "session-1")
        ])
        try transaction.rollback()

        // Then
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), before)
    }
}
