//
//  ChatCompletionsTurnEngineCodingContextTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatCompletionsTurnEngineCodingContextTests: XCTestCase {
    func test_agentToolContext_withCodingTools_runsOnTheCodingBudgetWithAnHourOfActiveTime() throws {
        // Given
        let workspace = DesktopWorkspace(root: FileManager.default.temporaryDirectory)
        let request = makeRequest(tools: [BashTool(workspace: workspace), ReadFileTool(workspace: workspace)])

        // When
        let context = try makeEngine().agentToolContext(for: request)

        // Then
        XCTAssertEqual(context.loopBudget, .coding)
        XCTAssertEqual(context.additionalExecutionTime, ChatCompletionsTurnEngine.codingExecutionTime)
    }

    func test_agentToolContext_withoutCodingTools_keepsTheStandardBudget() throws {
        // Given
        let request = makeRequest(tools: [GetCurrentDatetimeTool()])

        // When
        let context = try makeEngine().agentToolContext(for: request)

        // Then
        XCTAssertEqual(context.loopBudget, .standard)
        XCTAssertEqual(context.additionalExecutionTime, .zero)
    }

    func test_agentToolContext_withA2AAgents_allowsTimeForTheAgentsTurn() throws {
        // Given
        let context = A2AToolsFixtures.makeContext(MockA2ATransport())
        let request = makeRequest(tools: [A2ACallAgentTool(context: context)])

        // Then
        XCTAssertEqual(try makeEngine().agentToolContext(for: request).additionalExecutionTime, .seconds(600))
    }

    func test_agentToolContext_carriesTheModelOutputLimit() throws {
        let request = makeRequest(tools: [GetCurrentDatetimeTool()], maxOutputTokens: 700)

        XCTAssertEqual(try makeEngine().agentToolContext(for: request).maxOutputTokens, 700)
    }

    func test_makeAgentStreamUseCase_enabledSkills_summarizesMidTurnWithoutThem() throws {
        // Given
        let settings = MockSettingsManager()
        settings.enabledSkillIds = ["skill"]

        // When
        let useCase = try makeEngine(settings: settings).makeAgentStreamUseCase(for: makeRequest(tools: []))

        // Then
        let agent = try XCTUnwrap(useCase as? AgentStreamUseCase)
        let compaction = try XCTUnwrap(agent.compactionUseCase as? CompactConversationUseCase)
        let summaryRepository = try XCTUnwrap(child("repository", of: compaction))
        XCTAssertEqual(child("enabledSkillIds", of: agent.repository) as? [String], ["skill"])
        XCTAssertEqual(child("enabledSkillIds", of: summaryRepository) as? [String], [])
    }

    private func child(_ label: String, of value: Any) -> Any? {
        Mirror(reflecting: value).children.first { $0.label == label }?.value
    }

    private func makeEngine(
        settings: MockSettingsManager = MockSettingsManager()
    ) throws -> ChatCompletionsTurnEngine {
        let viewModel = ChatViewModel(state: .loaded(ChatViewModel.LoadedState()), settingsManager: settings)
        return try XCTUnwrap(viewModel.turnEngine as? ChatCompletionsTurnEngine)
    }

    private func makeRequest(tools: [any ChatToolProtocol], maxOutputTokens: Int? = nil) -> ChatTurnRequest {
        ChatTurnRequest(
            chatID: UUID(),
            assistantMessageID: UUID(),
            messages: [ChatMessage(role: .user, content: "Run the tests")],
            model: LLMModel(id: "gpt-4", capabilities: [.functionCalling], maxOutputTokens: maxOutputTokens),
            parameters: .default,
            systemPrompt: "",
            contextWindowTokens: nil,
            contextSummary: nil,
            contextSummaryCursorMessageID: nil,
            isPrivateChat: false,
            toolRegistry: ToolRegistry(tools: tools),
            workspaceContext: "",
            applyCompaction: { _, _, _ in }
        )
    }
}
