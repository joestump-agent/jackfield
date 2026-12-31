//
//  A2AChatListUseCaseTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AChatListUseCaseTests: XCTestCase {
    func test_execute_groupsContextsFromAllPages() async throws {
        // Given
        let repository = StubA2ARepository(tasks: [
            Self.task(
                id: "task-1",
                contextID: "context-1",
                statusTimestamp: Self.date(50),
                history: [Self.message(id: "m-1", role: .agent, text: "Newest", timestamp: Self.date(50))]
            ),
            Self.task(
                id: "task-2",
                contextID: "context-2",
                statusTimestamp: Self.date(40),
                history: [Self.message(id: "m-2", role: .agent, text: "Other", timestamp: Self.date(40))]
            ),
            Self.task(
                id: "task-3",
                contextID: "context-1",
                statusTimestamp: Self.date(10),
                history: [Self.message(id: "m-3", role: .user, text: "Earlier", timestamp: Self.date(10))]
            ),
            Self.task(
                id: "task-4",
                contextID: "",
                statusTimestamp: Self.date(60),
                history: [Self.message(id: "m-4", role: .agent, text: "No context", timestamp: Self.date(60))]
            )
        ])
        let useCase = A2AChatListUseCase(repository: repository)

        // When
        let chats = try await useCase.execute()

        // Then
        let queries = await repository.queries
        XCTAssertEqual(queries.count, 1)
        XCTAssertEqual(queries.first?.contextID, "")
        XCTAssertEqual(queries.first?.includeArtifacts, false)
        XCTAssertEqual(chats.map(\.contextID), ["context-1", "context-2"])
        XCTAssertEqual(chats.first?.tasks.map(\.id), ["task-1", "task-3"])
    }

    func test_execute_prefersHistoryTimestampsOverStatusTimestamp() async throws {
        // Given
        let repository = StubA2ARepository(tasks: [
            Self.task(
                id: "task-1",
                contextID: "context-1",
                statusTimestamp: Self.date(100),
                history: [Self.message(id: "m-1", role: .agent, text: "Older", timestamp: Self.date(20))]
            ),
            Self.task(
                id: "task-2",
                contextID: "context-1",
                statusTimestamp: Self.date(10),
                history: [Self.message(id: "m-2", role: .agent, text: "Newer", timestamp: Self.date(30))]
            )
        ])
        let useCase = A2AChatListUseCase(repository: repository)

        // When
        let chats = try await useCase.execute()

        // Then
        XCTAssertEqual(chats.count, 1)
        XCTAssertEqual(chats.first?.tasks.map(\.id), ["task-2", "task-1"])
    }

    func test_suggestedTitle_namesTheChatAfterItsFirstUserMessage() {
        // Given: two turns of one context, grouped the way the list groups them (newest first).
        let chats = A2AChatListUseCase.group([
            Self.task(
                id: "task-2",
                contextID: "context-1",
                statusTimestamp: Self.date(30),
                history: [Self.message(id: "m-2", role: .user, text: "And a follow-up", timestamp: Self.date(30))]
            ),
            Self.task(
                id: "task-1",
                contextID: "context-1",
                statusTimestamp: Self.date(10),
                history: [Self.message(id: "m-1", role: .user, text: "First question", timestamp: Self.date(10))]
            )
        ])

        // When
        let title = chats.first?.suggestedTitle

        // Then: the title is the message that opened the chat, not the latest one.
        XCTAssertEqual(chats.first?.tasks.map(\.id), ["task-2", "task-1"])
        XCTAssertEqual(title, "First question")
    }

    func test_suggestedTitle_fallsBackToFirstArtifactWhenUserMessageMissing() {
        // Given
        let chat = A2AContextChat(
            contextID: "context-1",
            tasks: [Self.task(
                id: "task-1",
                contextID: "context-1",
                statusTimestamp: Self.date(10),
                history: [Self.message(id: "m-1", role: .agent, text: "Agent reply", timestamp: Self.date(10))],
                artifacts: [Self.artifact(id: "artifact-1", text: "Artifact title")]
            )],
            newestTimestamp: Self.date(10)
        )

        // When
        let title = chat.suggestedTitle

        // Then
        XCTAssertEqual(title, "Artifact title")
    }

    private static func task(
        id: String,
        contextID: String,
        statusTimestamp: Date?,
        history: [A2AMessage],
        artifacts: [A2AArtifact] = []
    ) -> A2ATask {
        A2ATask(
            id: id,
            contextID: contextID,
            status: A2ATaskStatus(state: .completed, message: nil, timestamp: statusTimestamp),
            artifacts: artifacts,
            history: history,
            metadata: [:]
        )
    }

    private static func message(id: String, role: A2ARole, text: String, timestamp: Date) -> A2AMessage {
        A2AMessage(
            messageID: id,
            contextID: "context",
            taskID: "",
            role: role,
            parts: [.text(A2ATextPart(text: text, mediaType: "text/plain", metadata: [:]))],
            metadata: ["timestamp": .string(A2ATimestamp.wireString(from: timestamp))],
            extensions: [],
            referenceTaskIDs: []
        )
    }

    private static func artifact(id: String, text: String) -> A2AArtifact {
        A2AArtifact(
            artifactID: id,
            name: "",
            description: "",
            parts: [.text(A2ATextPart(text: text, mediaType: "text/plain", metadata: [:]))],
            metadata: [:],
            extensions: []
        )
    }

    private static func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }
}

private actor QueryRecorder {
    private(set) var queries: [A2ATaskQuery] = []

    func record(_ query: A2ATaskQuery) {
        queries.append(query)
    }

    func snapshot() -> [A2ATaskQuery] {
        queries
    }
}

private final class StubA2ARepository: A2ARepository {
    let tasks: [A2ATask]
    private let recorder = QueryRecorder()

    init(tasks: [A2ATask]) {
        self.tasks = tasks
    }

    var queries: [A2ATaskQuery] {
        get async {
            await recorder.snapshot()
        }
    }

    func sendMessage(_ request: A2ASendRequest) async throws -> A2ASendResult {
        throw UnimplementedError()
    }

    func streamMessage(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        throw UnimplementedError()
    }

    func startTurn(_ request: A2ASendRequest) async throws -> A2ATurnStream {
        throw UnimplementedError()
    }

    func subscribeToTask(id: String) async throws -> A2ATurnStream {
        throw UnimplementedError()
    }

    func getTask(id: String, historyLength: Int?) async throws -> A2ATask {
        throw UnimplementedError()
    }

    func listTasks(_ query: A2ATaskQuery) async throws -> [A2ATask] {
        await recorder.record(query)
        return tasks
    }

    func cancelTask(id: String) async throws -> A2ATask {
        throw UnimplementedError()
    }
}

private struct UnimplementedError: Error {}
