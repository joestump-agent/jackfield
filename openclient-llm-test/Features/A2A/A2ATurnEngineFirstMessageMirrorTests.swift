//
//  A2ATurnEngineFirstMessageMirrorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A chat opened from the picker on a saved A2A agent, with no session: its transcript reaches
/// the local conversation store, which is what the sidebar lists, as soon as the server takes its
/// first message, and customization then gives it a title and tags.
@MainActor
final class A2ATurnEngineFirstMessageMirrorTests: XCTestCase {
    private var conversations: MockConversationRepository!

    override func setUp() async throws {
        try await super.setUp()
        conversations = MockConversationRepository()
    }

    override func tearDown() async throws {
        conversations = nil
        try await super.tearDown()
    }

    func test_firstMessage_isInRecents_whileTheReplyStreams() async throws {
        // Given: a new chat on a saved agent, whose reply keeps streaming.
        let repository = ScriptedA2ARepository()
        repository.willStream(
            events: [.taskStarted(id: "task-1", contextID: "context-1"), .textReplaced(id: "a", text: "Hi")],
            keepingStreamOpen: true
        )
        let sut = makeSUT(repository)

        // When
        sut.send(.draftChanged("Is the fleet healthy?"))
        sut.send(.sendTapped)
        await waitUntil { !self.conversations.agentBindings.isEmpty }

        // Then: recents lists the chat from its first message, bound to the context the server
        // named for it, before any reply has landed.
        XCTAssertEqual(conversations.conversations.map(\.title), ["Is the fleet healthy?"])
        XCTAssertEqual(conversations.conversations.first?.messages.map(\.content), ["Is the fleet healthy?"])
        XCTAssertEqual(conversations.agentBindings.first?.contextID, "context-1")
        XCTAssertEqual(sut.session?.id, "context-1")
    }

    func test_chatOnAContext_keepsItWhenATaskNamesAnother() async throws {
        // Given: a chat already on a context.
        let repository = ScriptedA2ARepository()
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "context-2"), .textReplaced(id: "a", text: "Hi"), .finished(.completed)
        ])
        let sut = makeSUT(repository, sessionID: "context-1")

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && !self.conversations.agentBindings.isEmpty }

        // Then
        XCTAssertEqual(conversations.agentBindings.first?.contextID, "context-1")
    }

    func test_finishedTurn_leavesTheChatInRecentsWithItsBinding() async throws {
        // Given
        let repository = ScriptedA2ARepository()
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "context-1"), .textReplaced(id: "a", text: "Hi"), .finished(.completed)
        ])
        let sut = makeSUT(repository)

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.phase == .idle && !self.conversations.agentBindings.isEmpty }

        // Then
        let conversation = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(conversation.messages.map(\.content), ["Hello", "Hi"])
        XCTAssertEqual(conversation.modelId, Conversation.agentModelID(for: sut.agentID))
        XCTAssertEqual(conversations.agentBindings.first?.conversationId, conversation.id)
        XCTAssertEqual(conversations.agentBindings.first?.agentID, sut.agentID)
        XCTAssertEqual(conversations.agentBindings.first?.contextID, "context-1")
    }

    func test_finishedTurn_isGivenItsTitleAndTagsByCustomization() async throws {
        // Given: customization is on, and a turn that ends.
        let repository = ScriptedA2ARepository()
        repository.willStream(events: [
            .taskStarted(id: "task-1", contextID: "context-1"), .textReplaced(id: "a", text: "Hi"), .finished(.completed)
        ])
        let generator = FixedMetadataGenerator()
        let settings = MockSettingsManager()
        settings.selectedCustomizationModelId = "custom-model"
        let agent = makeAgent()
        let sut = A2ATurnEngine(
            agent: KagentAgentSummary(a2a: agent),
            a2aRepository: repository,
            conversationRepository: conversations,
            updateConversationMetadataUseCase: UpdateConversationMetadataUseCase(
                generator: generator, repository: conversations, folderRepository: NoFolderRepository(),
                settingsManager: settings
            ),
            isSignedIn: { true }
        )

        // When
        sut.send(.draftChanged("Is the fleet healthy?"))
        sut.send(.sendTapped)
        await waitUntil { self.conversations.conversations.first?.tags.isEmpty == false }

        // Then
        let conversation = try XCTUnwrap(conversations.conversations.first)
        XCTAssertEqual(conversation.title, "Fleet health check")
        XCTAssertEqual(conversation.tags.map(\.name), ["stumpcloud"])
        XCTAssertEqual(conversation.messages.map(\.content), ["Is the fleet healthy?", "Hi"])
        XCTAssertEqual(generator.transcripts, ["User: Is the fleet healthy?\nAssistant: Hi"])
    }

    // MARK: - Helpers

    private func makeSUT(_ repository: ScriptedA2ARepository, sessionID: String? = nil) -> A2ATurnEngine {
        let agent = makeAgent()
        return A2ATurnEngine(
            agent: KagentAgentSummary(a2a: agent),
            session: sessionID.map {
                KagentSessionSummary(
                    id: $0, agentID: agent.id, name: "", state: .ready, updatedAt: nil, failureMessage: nil
                )
            },
            a2aRepository: repository,
            conversationRepository: conversations,
            isSignedIn: { true }
        )
    }

    private func makeAgent() -> A2AAgentRecord {
        A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "stumpy",
            description: "",
            skills: [],
            authentication: .none
        )
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(condition(), "The chat never reached the expected state")
    }
}

private final class FixedMetadataGenerator: CustomizationGeneratorProtocol, @unchecked Sendable {
    private(set) var transcripts: [String] = []

    func generateMetadata(
        targetContext: String, existingTagNames: [String], existingProjectNames: [String], transcriptExcerpt: String
    ) async throws -> CustomizationMetadata? {
        transcripts.append(transcriptExcerpt)
        return CustomizationMetadata(title: "Fleet health check", tags: ["stumpcloud"], project: nil)
    }

    func generateStarterPool(
        agentContext: String?, recentConversationSummaries: [String]
    ) async throws -> CustomizationStarterPool? { nil }
}

private final class NoFolderRepository: ConversationFolderRepositoryProtocol, @unchecked Sendable {
    func load() async throws -> ConversationFolderSnapshot { ConversationFolderSnapshot(folders: [], memberships: []) }
    func create(name: String) async throws -> ConversationFolder { throw CancellationError() }
    func rename(_ id: UUID, name: String) async throws {}
    func delete(_ id: UUID) async throws {}
    func move(_ conversationIDs: [UUID], to folderID: UUID?) async throws {}
}
