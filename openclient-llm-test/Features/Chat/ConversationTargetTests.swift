//
//  ConversationTargetTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConversationTargetTests: XCTestCase {
    func test_agentModelID_a2aLocalID_roundTripsWithoutCatalogRemapping() throws {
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
        XCTAssertEqual(decoded.modelId, "a2a:\(agentID)")
        XCTAssertEqual(decoded.agentID, agentID)
        XCTAssertEqual(decoded.target, .agent(agentID: agentID))
        XCTAssertEqual(decoded.agentChatTarget, .agent(agentID: agentID))
        XCTAssertTrue(decoded.isAgentChat)
        XCTAssertTrue(decoded.isA2AChat)
        XCTAssertFalse(decoded.isLegacyKagentChat)
        XCTAssertNil(decoded.a2aChatTarget)
    }

    func test_target_modelWithoutServerId_keepsExistingPrimaryServerEncoding() throws {
        // Given
        let conversation = Conversation(modelId: "provider/model")

        // When
        let encoded = try JSONSerialization.jsonObject(with: SyncJSONCoding.makeEncoder().encode(conversation))
        let object = try XCTUnwrap(encoded as? [String: Any])
        let decoded = try SyncJSONCoding.makeDecoder().decode(
            Conversation.self,
            from: SyncJSONCoding.makeEncoder().encode(conversation)
        )

        // Then
        XCTAssertEqual(object["modelId"] as? String, "provider/model")
        XCTAssertNil(object["serverId"])
        XCTAssertEqual(decoded.target, .model(modelId: "provider/model", serverId: nil))
        XCTAssertNil(decoded.agentChatTarget)
        XCTAssertFalse(decoded.isAgentChat)
    }

    func test_target_explicitServerId_usesReservedStorageAndRestoresBareRequestID() throws {
        // Given
        let conversation = Conversation(modelId: "provider/model", serverId: "secondary:ogx")

        // When
        let data = try SyncJSONCoding.makeEncoder().encode(conversation)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let storedID = try XCTUnwrap(object["modelId"] as? String)
        let decoded = try SyncJSONCoding.makeDecoder().decode(Conversation.self, from: data)

        // Then: even a decoder that ignores serverId sees an unknown model, not a primary model id.
        XCTAssertTrue(storedID.hasPrefix(Conversation.serverModelIDPrefix))
        XCTAssertNotEqual(storedID, "provider/model")
        XCTAssertEqual(object["serverId"] as? String, "secondary:ogx")
        XCTAssertEqual(decoded.modelId, "provider/model")
        XCTAssertEqual(decoded.target, .model(modelId: "provider/model", serverId: "secondary:ogx"))
    }

    func test_target_serverIdSurvivesAnOlderBuildDroppingTheOptionalField() throws {
        // Given
        let original = Conversation(modelId: "provider/model", serverId: "server-2")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: SyncJSONCoding.makeEncoder().encode(original)
        ) as? [String: Any])
        var olderRewrite = object
        olderRewrite["title"] = "Renamed by an older build"
        olderRewrite.removeValue(forKey: "serverId")

        // When
        let rewritten = try SyncJSONCoding.makeDecoder().decode(
            Conversation.self,
            from: JSONSerialization.data(withJSONObject: olderRewrite)
        )

        // Then: the storage-only reserved prefix carries the identity independently of that field.
        XCTAssertEqual(rewritten.title, "Renamed by an older build")
        XCTAssertEqual(rewritten.serverId, "server-2")
        XCTAssertEqual(rewritten.modelId, "provider/model")
    }

    func test_backupImport_explicitServerId_preservesModelTarget() async throws {
        // Given
        let data = try ExportConversationsUseCase().execute([
            Conversation(modelId: "provider/model", serverId: "server-2")
        ])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let repository = ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)

        // When
        _ = try await ImportConversationsUseCase(
            saveConversationUseCase: SaveConversationUseCase(repository: repository),
            loadConversationsUseCase: LoadConversationsUseCase(repository: repository)
        ).execute(data)
        let imported = try await storage.loadLocal()

        // Then
        XCTAssertEqual(imported.first?.target, .model(modelId: "provider/model", serverId: "server-2"))
    }

}
