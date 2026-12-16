//
//  AgentStreamUseCaseUserQuestionTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentStreamUseCaseUserQuestionTests: XCTestCase {
    // MARK: - Tests

    func test_execute_askUser_presentsQuestionBeforeToolsAndReturnsAnswer() async throws {
        // Given
        let recorder = QuestionToolExecutionRecorder()
        let coordinator = UserQuestionCoordinator()
        let repository = AuthorizationAgentRepository(
            responses: responses(toolCalls: [askCall(), QuestionRecordingTool.call(id: "local-1")])
        )
        let context = makeContext(responder: coordinator, extraTools: [QuestionRecordingTool(recorder: recorder)])

        // When
        let consumer = Task { try await consume(repository: repository, context: context) }
        let question = try await waitForPendingQuestion(in: coordinator)

        // Then
        XCTAssertEqual(question.prompt, "Which city?")
        XCTAssertEqual(question.toolCallId, "ask-1")
        XCTAssertEqual(question.toolName, "ask_user")
        let localCallsWhilePending = await recorder.count
        XCTAssertEqual(localCallsWhilePending, 0)

        // When
        coordinator.submit(text: "  Paris ", questionId: question.id)

        // Then
        XCTAssertNil(coordinator.pendingQuestion)
        _ = try await consumer.value
        let toolMessages = repository.requests.last?.filter { $0.role == .tool } ?? []
        XCTAssertEqual(toolMessages.map(\.toolName), ["ask_user", "local_tool"])
        XCTAssertEqual(toolMessages.first?.content, String(localized: "The user answered: \"Paris\""))
        let localCallsAfterAnswer = await recorder.count
        XCTAssertEqual(localCallsAfterAnswer, 1)
    }

    func test_execute_askUserDismissed_returnsDeclinedResult() async throws {
        // Given
        let coordinator = UserQuestionCoordinator()
        let repository = AuthorizationAgentRepository(responses: responses(toolCalls: [askCall()]))
        let context = makeContext(responder: coordinator)

        // When
        let consumer = Task { try await consume(repository: repository, context: context) }
        let question = try await waitForPendingQuestion(in: coordinator)
        coordinator.dismiss(questionId: question.id)
        _ = try await consumer.value

        // Then
        let result = repository.requests.last?.last(where: { $0.role == .tool })?.content
        XCTAssertTrue(result?.contains("skipped") == true)
    }

    func test_execute_askUserWithoutResponder_returnsUnavailableResultWithoutPrompt() async throws {
        // Given
        let repository = AuthorizationAgentRepository(responses: responses(toolCalls: [askCall()]))
        let context = makeContext(responder: nil)

        // When
        try await consume(repository: repository, context: context)

        // Then
        let result = repository.requests.last?.last(where: { $0.role == .tool })?.content
        XCTAssertTrue(result?.contains("cannot be asked") == true)
    }

    func test_execute_twoAskCallsInOneRound_presentsOnlyTheFirst() async throws {
        // Given
        let coordinator = UserQuestionCoordinator()
        let repository = AuthorizationAgentRepository(
            responses: responses(toolCalls: [askCall(), askCall(id: "ask-2", prompt: "Which day?")])
        )
        let context = makeContext(responder: coordinator)

        // When
        let consumer = Task { try await consume(repository: repository, context: context) }
        let question = try await waitForPendingQuestion(in: coordinator)
        XCTAssertEqual(question.toolCallId, "ask-1")
        coordinator.submit(text: "Paris", questionId: question.id)
        _ = try await consumer.value

        // Then
        let results = repository.requests.last?.filter { $0.role == .tool } ?? []
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results[0].content.contains("Paris"))
        XCTAssertTrue(results[1].content.contains("already been asked"))
    }

    func test_execute_askUserInSecondRound_isNotPresentedAgain() async throws {
        // Given
        let coordinator = UserQuestionCoordinator()
        let repository = AuthorizationAgentRepository(responses: [
            toolRound(toolCalls: [askCall()]),
            toolRound(toolCalls: [askCall(id: "ask-2", prompt: "Which day?")]),
            finalRound()
        ])
        let context = makeContext(responder: coordinator)

        // When
        let consumer = Task { try await consume(repository: repository, context: context) }
        let question = try await waitForPendingQuestion(in: coordinator)
        coordinator.submit(text: "Paris", questionId: question.id)
        _ = try await consumer.value

        // Then
        XCTAssertNil(coordinator.pendingQuestion)
        let results = repository.requests.last?.filter { $0.role == .tool } ?? []
        XCTAssertEqual(results.map(\.toolCallId), ["ask-1", "ask-2"])
        XCTAssertTrue(results[0].content.contains("Paris"))
        XCTAssertTrue(results[1].content.contains("already been asked"))
    }

    func test_execute_askUserInvalidArguments_returnsErrorWithoutPrompt() async throws {
        // Given
        let coordinator = UserQuestionCoordinator()
        let repository = AuthorizationAgentRepository(
            responses: responses(toolCalls: [askCall(arguments: #"{"question":" "}"#)])
        )
        let context = makeContext(responder: coordinator)

        // When
        try await consume(repository: repository, context: context)

        // Then
        XCTAssertNil(coordinator.pendingQuestion)
        let result = repository.requests.last?.last(where: { $0.role == .tool })?.content
        XCTAssertTrue(result?.contains(AskUserToolError.missingQuestion.localizedDescription) == true)
    }

    func test_execute_cancelledWhileQuestionPending_abandonsQuestion() async throws {
        // Given
        let coordinator = UserQuestionCoordinator()
        let repository = AuthorizationAgentRepository(responses: responses(toolCalls: [askCall()]))
        let context = makeContext(responder: coordinator)
        let consumer = Task {
            do {
                try await consume(repository: repository, context: context)
                return nil as Error?
            } catch {
                return error
            }
        }
        _ = try await waitForPendingQuestion(in: coordinator)

        // When
        consumer.cancel()
        _ = await consumer.value
        for _ in 0..<20 {
            if coordinator.pendingQuestion == nil { break }
            await Task.yield()
        }

        // Then
        XCTAssertNil(coordinator.pendingQuestion)
        XCTAssertEqual(repository.callIndex, 1)
    }

    func test_execute_askUserWithAskPermission_presentsQuestionAfterApproval() async throws {
        // Given
        let settings = MockSettingsManager()
        settings.setBuiltInToolPermission(.ask, for: .askUser)
        let authorizer = MCPToolAuthorizationCoordinator(settingsManager: settings)
        let coordinator = UserQuestionCoordinator()
        let repository = AuthorizationAgentRepository(responses: responses(toolCalls: [askCall()]))
        let registry = ToolRegistry(
            tools: [ConfiguredBuiltInTool(tool: AskUserTool(), settingsManager: settings)],
            mcpAuthorizer: authorizer
        )
        let context = AgentToolContext(toolRegistry: registry, userQuestionResponder: coordinator)

        // When
        let consumer = Task { try await consume(repository: repository, context: context) }
        let deadline = ContinuousClock.now + .seconds(10)
        while authorizer.pendingBatch == nil, ContinuousClock.now < deadline { await Task.yield() }
        let batch = try XCTUnwrap(authorizer.pendingBatch)
        XCTAssertNil(coordinator.pendingQuestion)
        let request = try XCTUnwrap(batch.requests.first)
        authorizer.select(.allowOnce, for: request.id, batchId: batch.id)
        authorizer.submit(batchId: batch.id)
        let question = try await waitForPendingQuestion(in: coordinator)
        coordinator.submit(text: "Paris", questionId: question.id)
        _ = try await consumer.value

        // Then
        let result = repository.requests.last?.last(where: { $0.role == .tool })?.content
        XCTAssertEqual(result, String(localized: "The user answered: \"Paris\""))
    }

    func test_makeAuthorizationPlan_askUser_requiresUserAnswerButNoDecision() async throws {
        // Given
        let registry = makeRegistry()

        // When
        let plan = registry.makeAuthorizationPlan(for: [askCall()])

        // Then
        XCTAssertTrue(plan.requiresUserAnswer)
        XCTAssertFalse(plan.requiresUserDecision)
    }

    func test_definitions_disabledAskUser_isNotAdvertised() {
        // Given
        let settings = MockSettingsManager()
        settings.setIsBuiltInToolEnabled(false, for: .askUser)

        // When
        let registry = ToolRegistry(
            tools: [ConfiguredBuiltInTool(tool: AskUserTool(), settingsManager: settings)]
        )

        // Then
        XCTAssertFalse(registry.definitions.contains { $0.function.name == "ask_user" })
    }
}

private extension AgentStreamUseCaseUserQuestionTests {
    func makeRegistry(extraTools: [any ChatToolProtocol] = []) -> ToolRegistry {
        let askUser = ConfiguredBuiltInTool(tool: AskUserTool(), settingsManager: MockSettingsManager())
        return ToolRegistry(tools: [askUser] + extraTools)
    }

    func makeContext(
        responder: (any UserQuestionResponding)?, extraTools: [any ChatToolProtocol] = []
    ) -> AgentToolContext {
        AgentToolContext(toolRegistry: makeRegistry(extraTools: extraTools), userQuestionResponder: responder)
    }

    func consume(repository: AuthorizationAgentRepository, context: AgentToolContext) async throws {
        let sut = AgentStreamUseCase(repository: repository)
        for try await _ in sut.execute(
            messages: [ChatMessage(role: .user, content: "Help me plan")],
            model: "test-model",
            parameters: .default,
            toolContext: context
        ) {}
    }

    /// The agent loop runs off the main actor, so a fixed number of main-actor yields says nothing about its
    /// progress. Yield until the question appears or a wall-clock bound passes instead.
    func waitForPendingQuestion(in coordinator: UserQuestionCoordinator) async throws -> UserQuestion {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if let question = coordinator.pendingQuestion { return question }
            await Task.yield()
        }
        XCTFail("Expected a pending user question")
        throw UserQuestionTestError.questionNotPresented
    }

    func askCall(id: String = "ask-1", prompt: String = "Which city?", arguments: String? = nil) -> ToolCall {
        ToolCall(
            id: id,
            type: "function",
            function: ToolCallFunction(
                name: "ask_user",
                arguments: arguments ?? #"{"question":"\#(prompt)"}"#
            )
        )
    }

    func responses(toolCalls: [ToolCall]) -> [ChatCompletionResponse] {
        [toolRound(toolCalls: toolCalls), finalRound()]
    }

    func toolRound(toolCalls: [ToolCall]) -> ChatCompletionResponse {
        ChatCompletionResponse(
            id: "tool-round",
            choices: [ChatCompletionResponse.Choice(
                message: ChatCompletionResponse.Message(
                    role: "assistant", content: nil, reasoningContent: nil, images: nil, toolCalls: toolCalls
                ),
                finishReason: "tool_calls"
            )],
            usage: nil
        )
    }

    func finalRound() -> ChatCompletionResponse {
        ChatCompletionResponse(
            id: "final-round",
            choices: [ChatCompletionResponse.Choice(
                message: ChatCompletionResponse.Message(
                    role: "assistant", content: "Finished", reasoningContent: nil, images: nil, toolCalls: nil
                ),
                finishReason: "stop"
            )],
            usage: nil
        )
    }
}

private enum UserQuestionTestError: Error {
    case questionNotPresented
}

private actor QuestionToolExecutionRecorder {
    private(set) var count = 0

    func record() {
        count += 1
    }
}

private struct QuestionRecordingTool: ChatToolProtocol {
    static func call(id: String) -> ToolCall {
        ToolCall(id: id, type: "function", function: ToolCallFunction(name: "local_tool", arguments: "{}"))
    }

    let recorder: QuestionToolExecutionRecorder

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: "local_tool",
                description: "Local test tool",
                parameters: ToolParameters(type: "object", properties: [:], required: [])
            )
        )
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        await recorder.record()
        return ToolExecutionResult(text: "done")
    }
}
