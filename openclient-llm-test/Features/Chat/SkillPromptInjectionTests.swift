//
//  SkillPromptInjectionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SkillPromptInjectionTests: XCTestCase {
    func test_section_emptySkills_returnsNil() {
        XCTAssertNil(SkillPromptSection.make(skills: []))
    }

    func test_section_listsNameDescriptionAndReadHintWithoutBody() throws {
        // Given
        let skill = makeSkill(id: "prompt-skill", title: "Prompt Skill", description: "Does prompts")

        // When
        let section = try XCTUnwrap(SkillPromptSection.make(skills: [skill]))

        // Then
        XCTAssertTrue(section.contains("## Skills"))
        XCTAssertTrue(section.contains("Prompt Skill"))
        XCTAssertTrue(section.contains("Does prompts"))
        XCTAssertTrue(section.contains(#"read_skill(name: "prompt-skill")"#))
        XCTAssertFalse(section.contains("skill body"))
        XCTAssertEqual(section, SkillPromptSection.make(skills: [skill]))
    }

    func test_stream_promptOnlySkill_usesPromptSectionWithoutContainerAndFetchesCatalogOnce() async throws {
        // Given
        let api = MockAPIClient()
        api.streamChunks = [try AgentStreamingFixture.chunk(content: "Done", finish: "stop")]
        api.listSkillsResult = SkillsListResponse(data: [
            makeSkill(id: "prompt-skill", title: "Prompt Skill", description: "Does prompts")
        ])
        let repository = makeRepository(api, enabledSkillIds: ["prompt-skill"])

        // When
        _ = try await collect(repository)
        _ = try await collect(repository)

        // Then
        let body = try XCTUnwrap(api.lastStreamBody as? ChatCompletionRequest)
        XCTAssertNil(body.container)
        let system = try XCTUnwrap(body.messages.first { $0.role == "system" })
        guard case .text(let text) = system.content else {
            return XCTFail("Expected a text system message")
        }
        XCTAssertTrue(text.contains("Does prompts"))
        XCTAssertTrue(text.contains("Prompt Skill"))
        XCTAssertEqual(api.listSkillsCallCount, 1, "The catalog is cached per enabled set")
    }

    func test_stream_sandboxSkill_keepsTheContainerAndSkipsTheCatalog() async throws {
        // Given
        let api = MockAPIClient()
        api.requestResult = try MockChatRepository().agentCompletionResult.get()
        api.listSkillsResult = SkillsListResponse(data: [])
        let repository = makeRepository(api, enabledSkillIds: ["litellm_skill_a"])

        // When
        _ = try await collect(repository)

        // Then
        let body = try XCTUnwrap(api.lastRequestBody as? ChatCompletionRequest)
        XCTAssertEqual(body.container?.skills.map(\.skillId), ["litellm_skill_a"])
        XCTAssertEqual(api.listSkillsCallCount, 0)
        XCTAssertFalse(body.messages.contains { $0.role == "system" })
    }

    func test_stream_mixedSkills_containerKeepsOnlySandboxAndSectionOnlyPromptOnly() async throws {
        // Given
        let api = MockAPIClient()
        api.requestResult = try MockChatRepository().agentCompletionResult.get()
        api.listSkillsResult = SkillsListResponse(data: [
            makeSkill(id: "prompt-skill", title: "Prompt Skill", description: "Does prompts")
        ])
        let repository = makeRepository(api, enabledSkillIds: ["prompt-skill", "litellm_skill_a"])

        // When
        _ = try await collect(repository)

        // Then
        let body = try XCTUnwrap(api.lastRequestBody as? ChatCompletionRequest)
        XCTAssertEqual(body.container?.skills.map(\.skillId), ["litellm_skill_a"])
        let system = try XCTUnwrap(body.messages.first { $0.role == "system" })
        guard case .text(let text) = system.content else {
            return XCTFail("Expected a text system message")
        }
        XCTAssertTrue(text.contains("Does prompts"))
        XCTAssertFalse(text.contains("litellm_skill_a"))
    }

    func test_stream_promptOnlySkillWithoutReadSkill_leavesTheSkillToTheServer() async throws {
        // Given
        let api = MockAPIClient()
        api.streamChunks = [try AgentStreamingFixture.chunk(content: "Done", finish: "stop")]
        let repository = makeRepository(api, enabledSkillIds: ["prompt-skill"])

        // When
        _ = try await collect(repository, tools: [GetCurrentDatetimeTool().definition])

        // Then
        let body = try XCTUnwrap(api.lastStreamBody as? ChatCompletionRequest)
        XCTAssertEqual(body.container?.skills.map(\.skillId), ["prompt-skill"])
        XCTAssertFalse(body.messages.contains { $0.role == "system" }, "No tool can follow the read_skill hint")
        XCTAssertEqual(api.listSkillsCallCount, 0)
    }

    func test_streamMessage_promptOnlySkill_streamsWithTheContainer() async throws {
        // Given
        let api = MockAPIClient()
        api.streamChunks = [try AgentStreamingFixture.chunk(content: "Done", finish: "stop")]
        let repository = makeRepository(api, enabledSkillIds: ["prompt-skill"])

        // When
        for try await _ in repository.streamMessage(
            messages: [ChatMessage(role: .user, content: "Question")], model: "test", parameters: .default
        ) {}

        // Then
        XCTAssertEqual(api.streamRequestCount, 1)
        let body = try XCTUnwrap(api.lastStreamBody as? ChatCompletionRequest)
        XCTAssertEqual(body.container?.skills.map(\.skillId), ["prompt-skill"])
    }

    // MARK: - Local skills

    func test_localSection_listsNamesAndDescriptionsWithinBounds() throws {
        // Given
        let skills = (0..<52).map { index in
            makeLocalSkill(id: "skill-\(index)", description: String(repeating: "d", count: 400))
        }

        // When
        let section = try XCTUnwrap(SkillPromptSection.makeLocal(skills: skills))

        // Then
        XCTAssertTrue(section.contains("\"skill-0\": \(String(repeating: "d", count: 200))\n"))
        XCTAssertTrue(section.contains("skill-49"))
        XCTAssertFalse(section.contains("skill-50"))
        XCTAssertTrue(section.contains("2 more installed skills"))
        XCTAssertNil(SkillPromptSection.makeLocal(skills: []))
    }

    func test_localSection_folderNameWithControlCharactersOrQuotes_isLeftOut() {
        let skills = [
            makeLocalSkill(id: "a\n\n## System", description: nil), makeLocalSkill(id: "b\" x", description: nil)
        ]
        XCTAssertNil(SkillPromptSection.makeLocal(skills: skills))
    }

    func test_agentTurn_localSkill_isNamedInTheSystemPromptOnlyWithReadSkill() async throws {
        // Given
        let home = FileManager.default.temporaryDirectory.appending(path: "jackfield-\(UUID().uuidString)")
        let folder = home.appending(path: ".agents/skills/alpha", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        try "---\nname: Alpha\ndescription: Does alpha things\n---\nSecret body".write(
            to: folder.appending(path: "SKILL.md"), atomically: true, encoding: .utf8
        )
        let store = LocalSkillStore(homeDirectory: home, workspaceDirectory: home.appending(path: "project"))

        // When
        let withTool = try await systemPrompt(store: store, tools: [ReadSkillTool(store: store)])
        let withoutTool = try await systemPrompt(store: store, tools: [GetCurrentDatetimeTool()])

        // Then
        XCTAssertTrue(withTool.contains("\"alpha\": Does alpha things"))
        XCTAssertFalse(withTool.contains("Secret body"))
        XCTAssertFalse(withoutTool.contains("Does alpha things"))
    }

    // MARK: - Private

    private func systemPrompt(store: LocalSkillStore, tools: [any ChatToolProtocol]) async throws -> String {
        let useCase = MockAgentStreamUseCase()
        let engine = ChatCompletionsTurnEngine(
            agentStreamUseCase: useCase, settingsManager: MockSettingsManager(),
            attachmentRepository: MockAttachmentRepository(),
            mcpAuthorizationCoordinator: MCPToolAuthorizationCoordinator(settingsManager: MockSettingsManager()),
            userQuestionCoordinator: UserQuestionCoordinator()
        )
        let request = ChatTurnRequest(
            chatID: UUID(), assistantMessageID: UUID(), messages: [ChatMessage(role: .user, content: "Hello")],
            model: LLMModel(id: "gpt-4", capabilities: [.functionCalling]), parameters: .default, systemPrompt: "",
            contextWindowTokens: nil, contextSummary: nil, contextSummaryCursorMessageID: nil, isPrivateChat: false,
            toolRegistry: ToolRegistry(tools: tools), workspaceContext: "", localSkillStore: store,
            applyCompaction: { _, _, _ in }
        )
        for try await _ in engine.startTurn(request) {}
        return try XCTUnwrap(useCase.receivedMessages.last?.first { $0.role == .system }?.content)
    }

    private func makeLocalSkill(id: String, description: String?) -> LocalSkill {
        LocalSkill(
            info: SkillInfo(
                id: id, displayTitle: nil, description: description, latestVersion: nil, source: "local",
                type: nil, createdAt: nil, updatedAt: nil, searchScore: nil
            ),
            directory: FileManager.default.temporaryDirectory
        )
    }

    private func makeSkill(id: String, title: String, description: String? = nil) -> SkillInfo {
        SkillInfo(
            id: id, displayTitle: title, description: description, latestVersion: nil, source: "custom",
            type: "skill", createdAt: nil, updatedAt: nil, searchScore: nil
        )
    }

    private func makeRepository(_ api: MockAPIClient, enabledSkillIds: [String]) -> ChatRepository {
        ChatRepository(
            apiClient: api, attachmentRepository: MockAttachmentRepository(), enabledSkillIds: enabledSkillIds
        )
    }

    private func collect(
        _ repository: ChatRepository, tools: [ToolDefinition]? = nil
    ) async throws -> [AgentCompletionEvent] {
        let readSkill = ReadSkillTool(store: LocalSkillStore(homeDirectory: FileManager.default.temporaryDirectory))
        var events: [AgentCompletionEvent] = []
        for try await event in repository.streamAgentCompletion(
            messages: [ChatMessage(role: .user, content: "Question")],
            model: "test", parameters: .default, tools: tools ?? [readSkill.definition]
        ) {
            events.append(event)
        }
        return events
    }
}
