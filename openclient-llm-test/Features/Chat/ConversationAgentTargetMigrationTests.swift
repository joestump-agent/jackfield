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

    func test_loadLocal_afterTheMarkerWasWritten_migratesKagentRecordsThatArriveLater() async throws {
        // Given: a store whose first read found no kagent chats, so the marker was written.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        _ = try await repository.loadLocal()
        let marker = directory.appendingPathComponent(ConversationStorage.agentTargetMigrationFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))

        // When: a kagent conversation and its legacy binding arrive after the marker was written,
        // the way a record from an older build arrives from iCloud.
        let currentMirror = Conversation(modelId: Conversation.kagentAgentModelID(for: "default/new"))
        try await repository.save(currentMirror)
        try await repository.saveAgentBinding(ConversationAgentBinding(
            conversationId: currentMirror.id,
            agentID: "default/new",
            sessionID: "legacy-session",
            lastTaskID: "legacy-task",
            signInID: "https://kagent.example|principal",
            updatedAt: currentMirror.updatedAt
        ))
        let loaded = try await repository.loadLocal()
        let bindings = try await repository.loadAgentBindings()

        // Then: the records are migrated on the read that first holds them, so a chat that syncs
        // in later is not missed because the store was empty once.
        let chat = try XCTUnwrap(loaded.first)
        XCTAssertEqual(chat.modelId, "a2a:default/new")
        let binding = try XCTUnwrap(bindings.first)
        XCTAssertEqual(binding.agentID, "default/new")
        XCTAssertEqual(binding.contextID, "legacy-session")
        XCTAssertEqual(binding.lastTaskID, "legacy-task")
        XCTAssertNil(binding.sessionID)
        XCTAssertNil(binding.signInID)
    }

    func test_loadLocal_migratedRecordsKeepTheirOwnRevisionPlusATieBreak() async throws {
        // Given: a kagent conversation written with an old revision.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        let oldDate = Date(timeIntervalSince1970: 1_766_188_800)
        let legacy = Conversation(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000185")),
            title: "Legacy agent chat",
            modelId: "kagent:default/reviewer",
            createdAt: oldDate,
            updatedAt: oldDate
        )
        try await storage.save(legacy)

        // When
        let loaded = try await repository.loadLocal()

        // Then: the migrated record keeps the revision it was written with plus the smallest
        // tie-break, instead of a stamp of the current time. An edit another device made after the
        // original still carries a newer revision and wins the merge.
        let chat = try XCTUnwrap(loaded.first)
        XCTAssertEqual(chat.modelId, "a2a:default/reviewer")
        XCTAssertGreaterThan(chat.updatedAt, legacy.updatedAt)
        XCTAssertLessThan(chat.updatedAt, Date().addingTimeInterval(-60))
    }

    func test_loadLocal_legacyAgentIDsRewriteTheChatsOntoTheDerivedID() async throws {
        // Given: a chat written with the id this device's store gave the agent before ids were
        // derived from the card, and the record for the same card.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let settings = MockSettingsManager()
        let legacyID = "1E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5B"
        let record = A2AAgentRecord(
            id: legacyID,
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: .none
        )
        settings.setA2AAgents([record])
        let repository = ConversationRepository(settingsManager: settings, storage: storage)
        let oldDate = Date(timeIntervalSince1970: 1_766_188_800)
        let chat = Conversation(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000284")),
            title: "Agent chat",
            modelId: Conversation.agentModelID(for: legacyID),
            createdAt: oldDate,
            updatedAt: oldDate
        )
        try await storage.save(chat)
        try await storage.saveAgentBinding(ConversationAgentBinding(
            conversationId: chat.id, agentID: legacyID, contextID: "ctx-1", updatedAt: oldDate
        ), synchronize: false)

        // When
        let loaded = try await repository.loadLocal()
        let bindings = try await repository.loadAgentBindings()

        // Then: the chat and its binding name the id the card derives, and the binding carries the
        // card URL so another device can find the same agent.
        let derived = record.derivedID
        let migrated = try XCTUnwrap(loaded.first)
        XCTAssertEqual(migrated.modelId, Conversation.agentModelID(for: derived))
        XCTAssertGreaterThan(migrated.updatedAt, oldDate)
        XCTAssertLessThan(migrated.updatedAt, Date().addingTimeInterval(-60))
        let binding = try XCTUnwrap(bindings.first)
        XCTAssertEqual(binding.agentID, derived)
        XCTAssertEqual(binding.contextID, "ctx-1")
        XCTAssertEqual(binding.cardURL, record.cardURL)
    }

    func test_loadLocal_aBindingCarryingTheCardURL_findsTheAgentAnotherDeviceAdded() async throws {
        // Given: a chat synced from a device whose store gave the agent a different id, this
        // device's record for the same card, and a binding that names the card.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let settings = MockSettingsManager()
        let record = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: .none
        )
        settings.setA2AAgents([record])
        let repository = ConversationRepository(settingsManager: settings, storage: storage)
        let otherDeviceID = "2E4E2C1A-7B3D-4E5F-8A9B-0C1D2E3F4A5C"
        let chat = Conversation(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000285")),
            title: "Agent chat",
            modelId: Conversation.agentModelID(for: otherDeviceID)
        )
        try await storage.save(chat)
        try await storage.saveAgentBinding(ConversationAgentBinding(
            conversationId: chat.id, agentID: otherDeviceID, contextID: "ctx-1", cardURL: record.cardURL
        ), synchronize: false)

        // When
        let loaded = try await repository.loadLocal()
        let bindings = try await repository.loadAgentBindings()

        // Then: the chat and its binding move onto this device's record for the same card.
        let migrated = try XCTUnwrap(loaded.first)
        XCTAssertEqual(migrated.modelId, Conversation.agentModelID(for: record.id))
        let binding = try XCTUnwrap(bindings.first)
        XCTAssertEqual(binding.agentID, record.id)
        XCTAssertEqual(binding.cardURL, record.cardURL)
    }
}
