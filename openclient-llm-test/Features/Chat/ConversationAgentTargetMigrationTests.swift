//
//  ConversationAgentTargetMigrationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConversationAgentTargetMigrationTests: XCTestCase {
    func test_loadLocal_storeWrittenInKagentShape_opensAsA2AAndIsIdempotent() async throws {
        // Given: the exact persisted shapes constructed by the pre-A2A kagent mirror.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        let oldDate = Date(timeIntervalSince1970: 1_766_188_800)
        let legacy = Conversation(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000184")),
            title: "Legacy agent chat",
            modelId: "kagent:default/reviewer",
            messages: [ChatMessage(role: .user, content: "hello", timestamp: oldDate)],
            createdAt: oldDate,
            updatedAt: oldDate
        )
        try await storage.save(legacy)
        try await storage.replacePendingMutationBase(legacy)
        try await storage.saveAgentBinding(ConversationAgentBinding(
            conversationId: legacy.id,
            agentID: "default/reviewer",
            sessionID: "legacy-session",
            lastTaskID: "legacy-task",
            signInID: "https://kagent.example|principal",
            updatedAt: oldDate
        ), synchronize: false)

        // When
        let migrated = try await repository.loadLocal()
        let bindings = try await repository.loadAgentBindings()

        // Then
        let chat = try XCTUnwrap(migrated.first)
        XCTAssertEqual(migrated.count, 1)
        XCTAssertEqual(chat.id, legacy.id)
        XCTAssertEqual(chat.title, legacy.title)
        XCTAssertEqual(chat.messages, legacy.messages)
        XCTAssertEqual(chat.modelId, "a2a:default/reviewer")
        XCTAssertEqual(chat.target, .agent(agentID: "default/reviewer"))
        XCTAssertGreaterThan(chat.updatedAt, legacy.updatedAt)
        let pending = try await storage.loadPendingMutationBase(conversationId: legacy.id)
        XCTAssertEqual(pending?.modelId, "a2a:default/reviewer")
        let binding = try XCTUnwrap(bindings.first)
        XCTAssertEqual(binding.agentID, "default/reviewer")
        XCTAssertEqual(binding.contextID, "legacy-session")
        XCTAssertEqual(binding.lastTaskID, "legacy-task")
        XCTAssertNil(binding.sessionID)
        XCTAssertNil(binding.signInID)
        XCTAssertGreaterThan(binding.updatedAt, oldDate)
        let marker = directory.appendingPathComponent(ConversationStorage.agentTargetMigrationFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))

        // When: another repository opens the migrated store again.
        let reopenedStorage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let reopened = ConversationRepository(settingsManager: MockSettingsManager(), storage: reopenedStorage)
        let secondRead = try await reopened.loadLocal()
        let secondBindings = try await reopened.loadAgentBindings()

        // Then: the one-shot migration does not rewrite the records again.
        XCTAssertEqual(secondRead, migrated)
        XCTAssertEqual(secondBindings, bindings)
    }

    func test_loadLocal_afterMigration_doesNotMigrateNewLegacyMirrorWrites() async throws {
        // Given: a store whose one-time migration already completed.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        _ = try await repository.loadLocal()
        let currentMirror = Conversation(modelId: Conversation.kagentAgentModelID(for: "default/new"))

        // When
        try await repository.save(currentMirror)
        let loaded = try await repository.loadLocal()

        // Then: while kagent remains in this build its new mirror writes stay on its own adapter.
        XCTAssertEqual(loaded.first?.modelId, "kagent:default/new")
    }
}
