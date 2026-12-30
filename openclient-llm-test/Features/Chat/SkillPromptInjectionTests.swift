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

    // MARK: - Private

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

    private func collect(_ repository: ChatRepository) async throws -> [AgentCompletionEvent] {
        var events: [AgentCompletionEvent] = []
        for try await event in repository.streamAgentCompletion(
            messages: [ChatMessage(role: .user, content: "Question")],
            model: "test", parameters: .default, tools: nil
        ) {
            events.append(event)
        }
        return events
    }
}
