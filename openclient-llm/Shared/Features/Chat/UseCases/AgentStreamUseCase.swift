//
//  AgentStreamUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 05/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - AgentEvent

enum AgentEvent: Sendable {
    case token(String)
    case reasoning(String)
    case responseDiscarded
    case toolCallStarted(ToolCall)
    case toolCallCompleted(toolCallId: String, result: String, searchResults: [LiteLLMSearchResult]?)
    case transcriptAppended([ChatMessage])
    case usage(TokenUsage)
    case promptUsage(Int?)
    case image(Data)
    case generatedImage(GeneratedImage)
    case skillGeneratedFiles([SkillGeneratedFile])
    /// A non-fatal runway notice, also queued as a system message for the next model round.
    case budgetWarning(String)
    /// The final explanation when a hard budget ends the turn.
    case budgetExhausted(String)
    case completed
}

// MARK: - AgentStreamUseCaseProtocol

protocol AgentStreamUseCaseProtocol: Sendable {
    func execute(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        contextWindowTokens: Int?,
        toolContext: AgentToolContext
    ) -> AsyncThrowingStream<AgentEvent, Error>
}

extension AgentStreamUseCaseProtocol {
    func execute(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        contextWindowTokens: Int? = nil,
        toolRegistry: ToolRegistry
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        execute(
            messages: messages,
            model: model,
            parameters: parameters,
            contextWindowTokens: contextWindowTokens,
            toolContext: AgentToolContext(toolRegistry: toolRegistry)
        )
    }
}

// MARK: - AgentStreamUseCase

struct AgentStreamUseCase: AgentStreamUseCaseProtocol {
    // MARK: - Properties

    let repository: ChatRepositoryProtocol
    private let timeout: Duration
    private let chunkDelay: Duration

    // MARK: - Init

    init(
        repository: ChatRepositoryProtocol = ChatRepository(),
        timeout: Duration = .seconds(300),
        chunkDelay: Duration = .milliseconds(20)
    ) {
        self.repository = repository
        self.timeout = timeout
        self.chunkDelay = chunkDelay
    }

    // MARK: - Execute

    func execute(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        contextWindowTokens: Int? = nil,
        toolContext: AgentToolContext
    ) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let activeTime = timeout + toolContext.additionalExecutionTime
            let runway = AgentLoopRunway(
                budget: toolContext.loopBudget, activeTime: activeTime, continuation: continuation
            )
            let timeoutController = AgentTimeoutController(timeout: activeTime, onRunwayWarning: { remaining in
                Task { await runway.activeTimeWarning(remaining: remaining) }
            })
            let executionController = AgentExecutionController()
            let context = AgentLoopContext(
                model: model,
                parameters: parameters,
                contextWindowTokens: contextWindowTokens,
                toolRegistry: toolContext.toolRegistry,
                loopBudget: toolContext.loopBudget,
                isConfigurationCurrent: toolContext.isConfigurationCurrent,
                userQuestionResponder: toolContext.userQuestionResponder,
                timeoutController: timeoutController,
                runway: runway,
                continuation: continuation
            )
            let task = Task {
                await timeoutController.start {
                    Task {
                        await runway.activeTimeExhausted()
                        continuation.finish(throwing: AgentStreamError.timedOut)
                        await executionController.cancel()
                    }
                }
                defer { Task { await timeoutController.cancel() } }
                do {
                    try await runAgentLoop(messages: messages, context: context)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            Task { await executionController.register(task) }
            continuation.onTermination = { _ in
                task.cancel()
                Task {
                    await executionController.cancel()
                    await timeoutController.cancel()
                }
            }
        }
    }
}

// MARK: - AgentLoopContext

nonisolated struct AgentLoopContext: Sendable {
    let model: String
    let parameters: ModelParameters
    let contextWindowTokens: Int?
    let toolRegistry: ToolRegistry
    let loopBudget: AgentLoopBudget
    let isConfigurationCurrent: @MainActor @Sendable () -> Bool
    let userQuestionResponder: (any UserQuestionResponding)?
    let userQuestionAllowance = UserQuestionAllowance()
    let timeoutController: AgentTimeoutController
    let runway: AgentLoopRunway
    let continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
}

private nonisolated struct AgentRoundContext: Sendable {
    let requestMessages: [ChatMessage]
    let promptTokens: Int?
    let advertised: [ToolDefinition]
    let nextIsFinal: Bool
    let roundNumber: Int
    let loop: AgentLoopContext
}

// MARK: - Private

private extension AgentStreamUseCase {
    func runAgentLoop(messages: [ChatMessage], context: AgentLoopContext) async throws {
        var conversationMessages = messages
        var toolCallCount = 0
        var aggregateUsage = TokenUsage()
        var forceFinalResponse = false
        var budgetExhaustionResource: AgentLoopBudgetResource?
        var loadedMCP: [String] = []

        for iteration in 1...context.loopBudget.maxIterations {
            try Task.checkCancellation()
            await context.runway.updateProgress(roundsUsed: iteration - 1, toolCallsUsed: toolCallCount)
            LogManager.debug("agentLoop iteration=\(iteration) messages=\(conversationMessages.count)")
            let tools = forceFinalResponse ? [] : context.toolRegistry.definitions(loadingMCP: loadedMCP)
            let rebudgeted = try rebudgetedMessages(
                conversationMessages, contextWindowTokens: context.contextWindowTokens, tools: tools
            )
            let pendingWarnings = await context.runway.drainPendingWarnings()
            let requestMessages = rebudgeted + pendingWarnings.map {
                ChatMessage(role: .system, content: $0)
            }
            let guided = MCPToolSearchTool.guidedMessages(requestMessages, tools: tools)
            let round = try await request(context: context, messages: guided, tools: tools)
            let response = round.response
            emitUsage(round, aggregate: &aggregateUsage, continuation: context.continuation)
            yieldSkillGeneratedFiles(response.litellmGeneratedFiles, continuation: context.continuation)
            guard let choice = response.choices.first else { throw AgentStreamError.invalidResponse }
            let toolCalls = choice.message.toolCalls ?? []
            let hasGeneratedFiles = !(response.litellmGeneratedFiles ?? []).isEmpty
            if round.streamed, !toolCalls.isEmpty || !hasPresentableFinalContent(choice) {
                context.continuation.yield(.responseDiscarded)
            }
            if toolCalls.isEmpty, hasPresentableFinalContent(choice) || hasGeneratedFiles {
                await context.timeoutController.pause()
            }

            if !toolCalls.isEmpty {
                guard !forceFinalResponse else {
                    await reportBudgetExhaustion(budgetExhaustionResource, toolCallCount: toolCallCount, context: context)
                    throw AgentStreamError.iterationLimitReached
                }
                let outcome = try await completeToolRound(
                    choice: choice,
                    conversationMessages: &conversationMessages,
                    toolCallCount: &toolCallCount,
                    loadedMCP: &loadedMCP,
                    context: AgentRoundContext(
                        requestMessages: requestMessages, promptTokens: response.usage?.promptTokens,
                        advertised: tools, nextIsFinal: iteration + 1 >= context.loopBudget.maxIterations,
                        roundNumber: iteration, loop: context
                    )
                )
                forceFinalResponse = outcome.willForceFinal
                if let resource = outcome.exhaustionResource { budgetExhaustionResource = resource }
                await emitRunwayWarnings(iteration: iteration, toolCallCount: toolCallCount, context: context)
            } else {
                let needsRetry = try await handleFinalChoice(
                    choice, continuation: context.continuation, delay: chunkDelay,
                    hasStreamedText: round.streamed, hasGeneratedFiles: hasGeneratedFiles
                )
                if needsRetry {
                    if forceFinalResponse {
                        await reportBudgetExhaustion(budgetExhaustionResource, toolCallCount: toolCallCount, context: context)
                        throw AgentStreamError.invalidResponse
                    }
                    await emitRunwayWarnings(iteration: iteration, toolCallCount: toolCallCount, context: context)
                    forceFinalResponse = true
                } else {
                    await reportBudgetExhaustion(budgetExhaustionResource, toolCallCount: toolCallCount, context: context)
                    context.continuation.yield(.completed)
                    return
                }
            }
        }
        await reportBudgetExhaustion(.rounds, toolCallCount: toolCallCount, context: context)
        throw AgentStreamError.iterationLimitReached
    }

    func reportBudgetExhaustion(
        _ resource: AgentLoopBudgetResource?,
        toolCallCount: Int,
        context: AgentLoopContext
    ) async {
        guard let resource else { return }
        await context.runway.reportExhaustion(resource, toolCallCount: toolCallCount)
    }

    func emitRunwayWarnings(
        iteration: Int,
        toolCallCount: Int,
        context: AgentLoopContext
    ) async {
        await context.runway.roundWarnings(
            roundsUsed: iteration,
            toolCallsUsed: toolCallCount,
            activeTimeRemaining: await context.timeoutController.remainingTime()
        )
    }

    func transcriptAssistantMessage(
        for message: ChatCompletionResponse.Message,
        toolCalls: [ToolCall]
    ) -> ChatMessage {
        ChatMessage(
            role: .assistant,
            content: message.content ?? "",
            reasoningContent: message.reasoningContent.flatMap { $0.isEmpty ? nil : $0 },
            toolCalls: toolCalls
        )
    }

    func completeToolRound(
        choice: ChatCompletionResponse.Choice,
        conversationMessages: inout [ChatMessage],
        toolCallCount: inout Int,
        loadedMCP: inout [String],
        context: AgentRoundContext
    ) async throws -> (willForceFinal: Bool, exhaustionResource: AgentLoopBudgetResource?) {
        guard let toolCalls = choice.message.toolCalls, Set(toolCalls.map(\.id)).count == toolCalls.count else {
            throw AgentStreamError.invalidResponse
        }
        guard try yieldNativeImages(choice, continuation: context.loop.continuation) else {
            throw CancellationError()
        }
        let budget = context.loop.loopBudget
        let remaining = max(0, budget.maxToolCalls - toolCallCount)
        let executableCount = min(toolCalls.count, min(budget.maxToolCallsPerIteration, remaining))
        let executable = Array(toolCalls.prefix(executableCount))
        let rejected = Array(toolCalls.dropFirst(executableCount))
        toolCallCount += executable.count
        await context.loop.runway.updateProgress(roundsUsed: context.roundNumber, toolCallsUsed: toolCallCount)
        let assistant = transcriptAssistantMessage(for: choice.message, toolCalls: toolCalls)
        let willForceFinal = context.nextIsFinal || toolCallCount >= budget.maxToolCalls || !rejected.isEmpty
        let exhaustionResource: AgentLoopBudgetResource?
        if toolCallCount >= budget.maxToolCalls {
            exhaustionResource = .toolCalls
        } else if !rejected.isEmpty {
            exhaustionResource = .toolsPerRound
        } else if context.nextIsFinal {
            exhaustionResource = .rounds
        } else {
            exhaustionResource = nil
        }
        let nextTools = willForceFinal ? [] : context.loop.toolRegistry.definitions
        let toolPlaceholders = toolCalls.map {
            ChatMessage(role: .tool, content: "", toolCallId: $0.id, toolName: $0.function.name)
        }
        let toolBudget = toolRoundBudget(
            requestMessages: context.requestMessages, promptTokens: context.promptTokens,
            contextWindowTokens: context.loop.contextWindowTokens,
            tools: nextTools
        )
        let resultLimit = try toolResultCharacterLimit(
            budget: toolBudget, transcript: [assistant] + toolPlaceholders, tools: nextTools, resultCount: toolCalls.count
        )
        let executedResults = try await authorizedToolResults(
            executable,
            advertised: context.advertised,
            context: context.loop,
            maximumCharacters: resultLimit
        )
        try Task.checkCancellation()
        guard context.loop.isConfigurationCurrent() else { throw AgentStreamError.configurationChanged }
        let results = orderedResults(
            toolCalls: toolCalls,
            executed: executedResults,
            rejected: rejected,
            maximumBytes: resultLimit
        )
        var transcript = [assistant] + results.map(toolMessage)
        if !loadedMCP.isEmpty || results.contains(where: { !$0.executionResult.mcpMatches.isEmpty }) {
            loadedMCP = willForceFinal ? [] : selectMCPTools(
                results, previous: loadedMCP, context: context.loop, transcript: transcript, budget: toolBudget
            )
            updateSearchResults(in: &transcript, results: results, loaded: loadedMCP, maximumBytes: resultLimit)
        }
        conversationMessages.append(contentsOf: transcript)
        context.loop.continuation.yield(.transcriptAppended(transcript))
        return (willForceFinal, willForceFinal ? exhaustionResource : nil)
    }

    func authorizedToolResults(
        _ toolCalls: [ToolCall],
        advertised: [ToolDefinition],
        context: AgentLoopContext,
        maximumCharacters: Int
    ) async throws -> [ToolCallResult] {
        let plan = context.toolRegistry.makeAuthorizationPlan(for: toolCalls, advertised: advertised)
        let outcomes = try await resolveAuthorization(plan, context: context)
        try Task.checkCancellation()
        guard context.isConfigurationCurrent() else { throw AgentStreamError.configurationChanged }
        var authorized = outcomes.compactMap { outcome -> ToolRegistry.AuthorizedInvocation? in
            guard case .authorized(let invocation) = outcome else { return nil }
            return invocation
        }
        authorized = try await answerUserQuestions(authorized, context: context)
        let denied = outcomes.compactMap { outcome -> ToolCallResult? in
            guard case .denied(let toolCall, let reason) = outcome else { return nil }
            return ToolCallResult(
                toolCallId: toolCall.id,
                toolName: toolCall.function.name,
                executionResult: ToolExecutionResult(text: reason)
            )
        }
        let executed = try await executeToolCalls(
            authorized,
            registry: context.toolRegistry,
            isConfigurationCurrent: context.isConfigurationCurrent,
            continuation: context.continuation,
            maximumCharacters: maximumCharacters
        )
        return executed + denied.map {
            boundedToolResult($0, maximumCharacters: maximumCharacters)
        }
    }

    func executeToolCalls(
        _ invocations: [ToolRegistry.AuthorizedInvocation],
        registry: ToolRegistry,
        isConfigurationCurrent: @escaping @MainActor @Sendable () -> Bool,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation,
        maximumCharacters: Int
    ) async throws -> [ToolCallResult] {
        try await withThrowingTaskGroup(of: ToolCallResult.self) { group in
            for invocation in invocations {
                continuation.yield(.toolCallStarted(invocation.toolCall))
                group.addTask {
                    try await executeToolCall(
                        invocation,
                        registry: registry,
                        isConfigurationCurrent: isConfigurationCurrent,
                        continuation: continuation
                    )
                }
            }
            var results: [ToolCallResult] = []
            for try await result in group {
                try Task.checkCancellation()
                let bounded = boundedToolResult(result, maximumCharacters: maximumCharacters)
                results.append(bounded)
                continuation.yield(.toolCallCompleted(
                    toolCallId: bounded.toolCallId,
                    result: bounded.executionResult.text,
                    searchResults: bounded.executionResult.searchResults
                ))
            }
            return results
        }
    }

    func executeToolCall(
        _ invocation: ToolRegistry.AuthorizedInvocation,
        registry: ToolRegistry,
        isConfigurationCurrent: @escaping @MainActor @Sendable () -> Bool,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws -> ToolCallResult {
        let toolCall = invocation.toolCall
        do {
            guard isConfigurationCurrent() else { throw AgentStreamError.configurationChanged }
            let result = try await registry.execute(invocation)
            try Task.checkCancellation()
            guard isConfigurationCurrent() else { throw AgentStreamError.configurationChanged }
            // Publish before the task group collects results so a sibling failure cannot discard completed images.
            for image in result.images {
                continuation.yield(.generatedImage(image))
            }
            return ToolCallResult(
                toolCallId: toolCall.id,
                toolName: toolCall.function.name,
                executionResult: result
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AgentStreamError where error == .configurationChanged {
            throw error
        } catch {
            return ToolCallResult(
                toolCallId: toolCall.id,
                toolName: toolCall.function.name,
                executionResult: ToolExecutionResult(
                    text: "Error executing \(toolCall.function.name): \(error.localizedDescription)"
                )
            )
        }
    }

    func resolveAuthorization(
        _ plan: ToolRegistry.AuthorizationPlan,
        context: AgentLoopContext
    ) async throws -> [ToolRegistry.AuthorizationOutcome] {
        guard plan.requiresUserDecision else {
            return try await context.toolRegistry.resolveAuthorization(plan)
        }
        await context.timeoutController.pause()
        do {
            let outcomes = try await context.toolRegistry.resolveAuthorization(plan)
            await context.timeoutController.resume()
            return outcomes
        } catch {
            await context.timeoutController.cancel()
            throw error
        }
    }

    func orderedResults(
        toolCalls: [ToolCall],
        executed: [ToolCallResult],
        rejected: [ToolCall],
        maximumBytes: Int
    ) -> [ToolCallResult] {
        let executedById = executed.reduce(into: [String: ToolCallResult]()) { results, result in
            results[result.toolCallId] = result
        }
        let rejectedIds = Set(rejected.map(\.id))
        return toolCalls.compactMap { toolCall in
            if let result = executedById[toolCall.id] { return result }
            guard rejectedIds.contains(toolCall.id) else { return nil }
            let result = ToolCallResult(
                toolCallId: toolCall.id,
                toolName: toolCall.function.name,
                executionResult: ToolExecutionResult(text: "Tool execution skipped: agent tool-call budget exceeded.")
            )
            return boundedToolResult(result, maximumCharacters: maximumBytes)
        }
    }

    func toolMessage(_ result: ToolCallResult) -> ChatMessage {
        return ChatMessage(
            role: .tool,
            content: result.executionResult.text,
            toolCallId: result.toolCallId,
            toolName: result.toolName,
            isEphemeralToolResult: result.executionResult.isEphemeral ? true : nil
        )
    }

    func emitUsage(
        _ round: AgentRoundResult,
        aggregate: inout TokenUsage,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) {
        guard let usage = round.response.usage else {
            continuation.yield(.promptUsage(nil))
            return
        }
        let generationSeconds = round.generationSeconds
        let updated = TokenUsage(
            promptTokens: aggregate.promptTokens + (usage.promptTokens ?? 0),
            completionTokens: aggregate.completionTokens + (usage.completionTokens ?? 0),
            totalTokens: aggregate.totalTokens + (usage.totalTokens ?? 0),
            generationSeconds: aggregate.generationSeconds.map { $0 + (generationSeconds ?? 0) } ?? generationSeconds
        )
        aggregate = updated
        continuation.yield(.usage(updated))
        continuation.yield(.promptUsage(usage.promptTokens.flatMap { $0 > 0 ? $0 : nil }))
    }

    func yieldSkillGeneratedFiles(
        _ files: [SkillGeneratedFile]?,
        continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) {
        guard let files, !files.isEmpty else { return }
        continuation.yield(.skillGeneratedFiles(files))
    }

    func rebudgetedMessages(
        _ messages: [ChatMessage],
        contextWindowTokens: Int?,
        tools: [ToolDefinition]
    ) throws -> [ChatMessage] {
        guard let contextWindowTokens, contextWindowTokens > 0 else { return messages }
        let systemPrompt = messages.first(where: { $0.role == .system })?.content ?? ""
        let conversation = messages.filter { $0.role != .system }
        let context = ContextWindowBuilder(checksTokenizedPrompt: repository.checksTokenizedPrompt).build(
            messages: conversation,
            systemPrompt: systemPrompt,
            summary: nil,
            model: LLMModel(id: "agent", maxInputTokens: contextWindowTokens),
            tools: tools
        )
        guard !context.isLatestTurnOverBudget else { throw ChatContextError.latestTurnExceedsContextWindow }
        if systemPrompt.isEmpty { return context.messages }
        return [ChatMessage(role: .system, content: systemPrompt)] + context.messages
    }
}
