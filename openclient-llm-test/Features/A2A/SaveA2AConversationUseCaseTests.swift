//
//  SaveA2AConversationUseCaseTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SaveA2AConversationUseCaseTests: XCTestCase {
    func test_execute_contextArrivesAfterFirstTurn_writesContextBinding() async throws {
        // Given
        let fixture = try makeFixture()
        let agentID = UUID().uuidString
        let conversation = Conversation(
            modelId: Conversation.agentModelID(for: agentID),
            messages: [ChatMessage(role: .user, content: "Plan a route")]
        )
        let useCase = SaveA2AConversationUseCase(repository: fixture.repository)

        // When: the user message is saved before any answer has named a context.
        let initial = try await useCase.execute(conversation)
        let beforeAnswer = try await fixture.repository.loadAgentBindings()
        let transport = MockA2ATransport()
        transport.respond(to: "GetTask", with: .json(body: A2AFixtures.result(
            A2AFixtures.taskResult("completed", artifactText: "The shortest route is ready.")
        )))
        let task = try await recordedTask(transport: transport)
        var answered = initial
        answered.messages.append(ChatMessage(role: .assistant, content: "The shortest route is ready."))
        answered.updatedAt = initial.updatedAt.addingTimeInterval(1)
        let saved = try await useCase.execute(answered, expectedBase: initial, task: task)

        // Then
        XCTAssertTrue(beforeAnswer.isEmpty)
        XCTAssertEqual(saved.id, conversation.id)
        let bindings = try await fixture.repository.loadAgentBindings()
        let binding = try XCTUnwrap(bindings.first)
        XCTAssertEqual(bindings.count, 1)
        XCTAssertEqual(binding.conversationId, saved.id)
        XCTAssertEqual(binding.agentID, agentID)
        XCTAssertEqual(binding.contextID, A2AFixtures.contextID)
        XCTAssertEqual(binding.lastTaskID, A2AFixtures.taskID)
        XCTAssertNil(binding.sessionID)
        XCTAssertNil(binding.signInID)
        XCTAssertGreaterThanOrEqual(binding.updatedAt, saved.updatedAt)
        XCTAssertEqual(transport.requests(for: "GetTask").count, 1)
    }

    func test_execute_nonAgentConversation_refusesToWriteAModelChat() async throws {
        // Given
        let fixture = try makeFixture()
        let useCase = SaveA2AConversationUseCase(repository: fixture.repository)

        // When / Then
        do {
            _ = try await useCase.execute(Conversation(modelId: "provider/model"))
            XCTFail("Expected invalidAgentTarget")
        } catch let error as SaveA2AConversationError {
            XCTAssertEqual(error, .invalidAgentTarget)
        }
        let stored = try await fixture.repository.loadLocal()
        XCTAssertTrue(stored.isEmpty)
        let bindings = try await fixture.repository.loadAgentBindings()
        XCTAssertTrue(bindings.isEmpty)
    }

    func test_execute_taskNamesAnotherContext_keepsExistingBinding() async throws {
        // Given
        let fixture = try makeFixture()
        let agentID = UUID().uuidString
        let conversation = Conversation(modelId: Conversation.agentModelID(for: agentID))
        let useCase = SaveA2AConversationUseCase(repository: fixture.repository)
        let initialTask = A2ATask(
            id: "task-1", contextID: "context-1",
            status: A2ATaskStatus(state: .completed, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
        let saved = try await useCase.execute(conversation, task: initialTask)

        // When / Then
        do {
            _ = try await useCase.execute(saved, expectedBase: saved, task: A2ATask(
                id: "task-2", contextID: "context-2",
                status: A2ATaskStatus(state: .completed, message: nil, timestamp: nil),
                artifacts: [], history: [], metadata: [:]
            ))
            XCTFail("Expected taskBelongsToAnotherContext")
        } catch let error as SaveA2AConversationError {
            XCTAssertEqual(error, .taskBelongsToAnotherContext)
        }
        let bindings = try await fixture.repository.loadAgentBindings()
        XCTAssertEqual(bindings.first?.contextID, "context-1")
        XCTAssertEqual(bindings.first?.lastTaskID, "task-1")
    }

    // MARK: - Fixtures

    private struct Fixture {
        let repository: ConversationRepository
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        return Fixture(
            repository: ConversationRepository(settingsManager: MockSettingsManager(), storage: storage)
        )
    }

    private func recordedTask(transport: MockA2ATransport) async throws -> A2ATask {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: A2AFixtures.tenant,
            supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let repository = A2AClientRepository(endpoint: endpoint, apiClient: client)
        return try await repository.getTask(id: A2AFixtures.taskID, historyLength: nil)
    }
}
