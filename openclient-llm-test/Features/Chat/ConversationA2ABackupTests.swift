//
//  ConversationA2ABackupTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConversationA2ABackupTests: XCTestCase {
    func test_backupV3_a2aContextBinding_roundTripsAndRemapsConversationID() async throws {
        // Given
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        let agentID = UUID().uuidString
        let chat = try await repository.save(Conversation(
            modelId: Conversation.agentModelID(for: agentID),
            messages: [
                ChatMessage(role: .user, content: "hello"),
                ChatMessage(role: .assistant, content: "hi", agentSourceID: "task-1/artifact-1"),
            ]
        ))
        try await repository.saveAgentBinding(ConversationAgentBinding(
            conversationId: chat.id,
            agentID: agentID,
            contextID: "context-1",
            lastTaskID: "task-1"
        ))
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
        let importedRepository = ConversationRepository(
            settingsManager: MockSettingsManager(), storage: importedStorage
        )
        let result = try await ImportConversationsUseCase(
            saveConversationUseCase: SaveConversationUseCase(repository: importedRepository),
            loadConversationsUseCase: LoadConversationsUseCase(repository: importedRepository)
        ).execute(backup)

        // Then
        XCTAssertEqual(document.version, 3)
        XCTAssertEqual(document.agentBindings?.first?.contextID, "context-1")
        XCTAssertEqual(result.importedConversationCount, 1)
        let snapshot = try await importedStorage.loadBackupSnapshot()
        let restored = try XCTUnwrap(snapshot.conversations.first)
        XCTAssertNotEqual(restored.id, chat.id)
        XCTAssertEqual(restored.modelId, Conversation.agentModelID(for: agentID))
        XCTAssertEqual(restored.messages.map(\.agentSourceID), [nil, "task-1/artifact-1"])
        let binding = try XCTUnwrap(snapshot.agentBindings.first)
        XCTAssertEqual(binding.conversationId, restored.id)
        XCTAssertEqual(binding.agentID, agentID)
        XCTAssertEqual(binding.contextID, "context-1")
        XCTAssertEqual(binding.lastTaskID, "task-1")
        XCTAssertNil(binding.sessionID)
        XCTAssertNil(binding.signInID)
    }

    func test_export_withoutBindings_keepsVersionOneCompatibility() throws {
        // Given
        let chat = Conversation(modelId: Conversation.agentModelID(for: UUID().uuidString))

        // When
        let data = try ExportConversationsUseCase().execute([chat])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(ConversationExportDocument.self, from: data)

        // Then: an A2A chat awaiting its first context is safe for older readers as an unknown model.
        XCTAssertEqual(document.version, 1)
        XCTAssertNil(document.agentBindings)
        XCTAssertEqual(document.conversations.first?.conversation.modelId, chat.modelId)
    }
}
