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

    private func makeEngine() throws -> ChatCompletionsTurnEngine {
        let viewModel = ChatViewModel(state: .loaded(ChatViewModel.LoadedState()), settingsManager: MockSettingsManager())
        return try XCTUnwrap(viewModel.turnEngine as? ChatCompletionsTurnEngine)
    }

    private func makeRequest(tools: [any ChatToolProtocol]) -> ChatTurnRequest {
        ChatTurnRequest(
            chatID: UUID(),
            assistantMessageID: UUID(),
            messages: [ChatMessage(role: .user, content: "Run the tests")],
            model: LLMModel(id: "gpt-4", capabilities: [.functionCalling]),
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
