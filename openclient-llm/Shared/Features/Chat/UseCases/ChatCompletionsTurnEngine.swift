//
//  ChatCompletionsTurnEngine.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - ChatCompletionsTurnEngine

/// The chat-completions turn engine: the agent loop over the chat server's `/v1/chat/completions`,
/// with MCP, web search, and built-in tools, plus the regular streaming and dedicated image flows
/// the routing rules define.
///
/// A dedicated `.imageGeneration` model runs the dedicated image flow; every other model with
/// `.functionCalling` runs the agent loop; every other model runs regular chat streaming and
/// receives no tools.
struct ChatCompletionsTurnEngine: ChatTurnEngine {
    // MARK: - Properties

    private let agentStreamUseCase: (any AgentStreamUseCaseProtocol)?
    private let streamMessageUseCase: (any StreamMessageUseCaseProtocol)?
    private let generateImageUseCase: (any GenerateImageUseCaseProtocol)?
    private let compactConversationUseCase: (any CompactConversationUseCaseProtocol)?
    private let settingsManager: SettingsManagerProtocol
    private let attachmentRepository: AttachmentRepositoryProtocol
    private let repositoryFactory: ChatRepositoryFactory
    private let getUserProfileContextUseCase: (any GetUserProfileContextUseCaseProtocol)?
    private let getMemoryContextUseCase: (any GetMemoryContextUseCaseProtocol)?
    private let mcpAuthorizationCoordinator: MCPToolAuthorizationCoordinator
    private let userQuestionCoordinator: UserQuestionCoordinator
    /// Active time a coding turn gets on top of the loop's base timeout: builds and tests are slow.
    static let codingExecutionTime = Duration.seconds(3_600)

    private let loadedMCPToolStore: MCPLoadedToolStore

    // MARK: - Init

    init(
        agentStreamUseCase: (any AgentStreamUseCaseProtocol)? = nil,
        streamMessageUseCase: (any StreamMessageUseCaseProtocol)? = nil,
        generateImageUseCase: (any GenerateImageUseCaseProtocol)? = nil,
        compactConversationUseCase: (any CompactConversationUseCaseProtocol)? = nil,
        settingsManager: SettingsManagerProtocol,
        attachmentRepository: AttachmentRepositoryProtocol,
        getUserProfileContextUseCase: (any GetUserProfileContextUseCaseProtocol)? = nil,
        getMemoryContextUseCase: (any GetMemoryContextUseCaseProtocol)? = nil,
        mcpAuthorizationCoordinator: MCPToolAuthorizationCoordinator,
        userQuestionCoordinator: UserQuestionCoordinator,
        loadedMCPToolStore: MCPLoadedToolStore = MCPLoadedToolStore()
    ) {
        self.agentStreamUseCase = agentStreamUseCase
        self.streamMessageUseCase = streamMessageUseCase
        self.generateImageUseCase = generateImageUseCase
        self.compactConversationUseCase = compactConversationUseCase
        self.settingsManager = settingsManager
        self.attachmentRepository = attachmentRepository
        self.repositoryFactory = ChatRepositoryFactory(
            settingsManager: settingsManager, attachmentRepository: attachmentRepository
        )
        self.getUserProfileContextUseCase = getUserProfileContextUseCase
        self.getMemoryContextUseCase = getMemoryContextUseCase
        self.mcpAuthorizationCoordinator = mcpAuthorizationCoordinator
        self.userQuestionCoordinator = userQuestionCoordinator
        self.loadedMCPToolStore = loadedMCPToolStore
    }

    // MARK: - ChatTurnEngine

    func startTurn(_ request: ChatTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await runTurn(request, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func stopTurn() {
        mcpAuthorizationCoordinator.cancelPending()
        userQuestionCoordinator.cancelPending()
    }

    func resumeTurn() async {
        // A chat-completions turn has no server-side run to re-attach to: its work lives in the
        // stream the view model consumes, and stopping it ends it. An interrupted turn is retried
        // through response regeneration, which starts a fresh turn.
    }

    func answer(questionID: UUID, text: String) {
        userQuestionCoordinator.submit(text: text, questionId: questionID)
    }

    // MARK: - Turn routing

    private func runTurn(
        _ request: ChatTurnRequest,
        into continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        if request.model.mode == .imageGeneration {
            try await runDedicatedImageFlow(request, into: continuation)
            return
        }
        if request.model.capabilities.contains(.functionCalling) {
            try await runAgentLoop(request, into: continuation)
            return
        }
        try await runRegularStreaming(request, into: continuation)
    }

    private func runDedicatedImageFlow(
        _ request: ChatTurnRequest,
        into continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        guard let userMessage = request.messages.last(where: { $0.role == .user }) else {
            throw ImageGenerationInputError.promptRequired
        }
        let useCase = try makeGenerateImageUseCase(for: request)
        let image = try await useCase.execute(
            prompt: userMessage.content,
            model: request.model.id,
            attachments: userMessage.attachments
        )
        try Task.checkCancellation()
        continuation.yield(.generatedImage(image))
        continuation.yield(.completed)
    }

    private func runAgentLoop(
        _ request: ChatTurnRequest,
        into continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        let tools = request.toolRegistry.definitions
        let agentPrompt = ChatRequestPreparation.agentSystemPrompt(
            request.systemPrompt, advertisedTools: tools
        )
        let localSkills = await localSkillSection(for: request, tools: tools)
        let systemPrompt = [agentPrompt, localSkills].compactMap { $0 }.joined(separator: "\n\n")
        let requestContext = try await makeRequestContext(
            for: request, systemPrompt: systemPrompt, tools: tools
        )
        let useCase = try makeAgentStreamUseCase(for: request)
        let stream = useCase.execute(
            messages: [ChatMessage(role: .system, content: requestContext.effectiveSystemPrompt)]
                + requestContext.messages,
            model: request.model.id,
            parameters: cappedParameters(request.parameters, model: request.model),
            contextWindowTokens: request.contextWindowTokens ?? request.model.maxInputTokens,
            toolContext: agentToolContext(for: request)
        )
        for try await event in stream {
            try Task.checkCancellation()
            continuation.yield(event)
        }
    }

    private func runRegularStreaming(
        _ request: ChatTurnRequest,
        into continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation
    ) async throws {
        let requestContext = try await makeRequestContext(
            for: request, systemPrompt: request.systemPrompt, tools: []
        )
        var messages = requestContext.messages
        if !requestContext.effectiveSystemPrompt.isEmpty {
            messages.insert(ChatMessage(role: .system, content: requestContext.effectiveSystemPrompt), at: 0)
        }
        let useCase = try makeStreamMessageUseCase(for: request)
        let stream = useCase.execute(
            messages: messages,
            model: request.model.id,
            parameters: cappedParameters(request.parameters, model: request.model)
        )
        for try await chunk in stream {
            try Task.checkCancellation()
            if case .usage(let usage) = chunk, usage.promptTokens > 0 {
                continuation.yield(.promptUsage(usage.promptTokens))
            }
            continuation.yield(chunk.asAgentEvent)
        }
        continuation.yield(.completed)
    }

    // MARK: - Use case construction

    func makeAgentStreamUseCase(for request: ChatTurnRequest) throws -> any AgentStreamUseCaseProtocol {
        // Mid-turn summaries run through the summary repository, which carries no skills or image modalities.
        try agentStreamUseCase ?? AgentStreamUseCase(
            repository: turnRepository(for: request, summary: false),
            compactionUseCase: makeCompactionUseCase(for: request)
        )
    }

    private func makeStreamMessageUseCase(
        for request: ChatTurnRequest
    ) throws -> any StreamMessageUseCaseProtocol {
        try streamMessageUseCase ?? StreamMessageUseCase(repository: turnRepository(for: request, summary: false))
    }

    private func makeGenerateImageUseCase(for request: ChatTurnRequest) throws -> any GenerateImageUseCaseProtocol {
        try generateImageUseCase ?? GenerateImageUseCase(
            repository: ImageGenerationRepository(apiClient: repositoryFactory.makeAPIClient(chatID: request.chatID)),
            attachmentRepository: attachmentRepository
        )
    }

    private func makeCompactionUseCase(
        for request: ChatTurnRequest
    ) throws -> any CompactConversationUseCaseProtocol {
        try compactConversationUseCase ?? CompactConversationUseCase(
            repository: turnRepository(for: request, summary: true), attachmentRepository: attachmentRepository
        )
    }

    private func turnRepository(for request: ChatTurnRequest, summary: Bool) throws -> ChatRepository {
        repositoryFactory.makeChatRepository(
            chatID: request.chatID,
            generatesImages: !summary && request.model.supportsNativeImageGeneration,
            includesSkills: !summary
        )
    }

    func agentToolContext(for request: ChatTurnRequest) -> AgentToolContext {
        let scope = settingsManager.getMCPAuthorizationScope()
        let definitions = request.toolRegistry.definitions
        let generatesImages = request.model.supportsNativeImageGeneration
            || definitions.contains {
                BuiltInTool(rawValue: $0.function.name)?.isImageGenerationTool == true
            }
        // Skill-enabled rounds buffer one completion while LiteLLM runs the sandbox loop
        // server-side, so they get the same generous execution budget as image generation.
        let hasSkills = !settingsManager.getEnabledSkillIds().isEmpty
        // A coding turn reads, edits and verifies across many rounds, and its commands include
        // builds and tests, so it runs on the coding loop budget with an hour of active time.
        let hasCodingTools = definitions.contains {
            BuiltInTool(rawValue: $0.function.name)?.isDesktopCodingTool == true
        }
        // An agent called through a tool runs a whole turn of its own before the call answers.
        let callsAgents = definitions.contains { $0.function.name == A2AToolName.callAgent.rawValue }
        return AgentToolContext(
            toolRegistry: request.toolRegistry,
            additionalExecutionTime: hasCodingTools
                ? Self.codingExecutionTime
                : (generatesImages || hasSkills || callsAgents) ? .seconds(600) : .zero,
            loopBudget: hasCodingTools ? .coding : .standard,
            maxOutputTokens: request.model.maxOutputTokens,
            isConfigurationCurrent: { [settingsManager] in settingsManager.getMCPAuthorizationScope() == scope },
            userQuestionResponder: userQuestionCoordinator,
            conversationID: request.chatID,
            loadedMCPToolStore: loadedMCPToolStore
        )
    }

    // MARK: - Request preparation

    func makeRequestContext(
        for request: ChatTurnRequest,
        systemPrompt: String,
        tools: [ToolDefinition]
    ) async throws -> ContextWindowBuilder.Context {
        var summary = (text: request.contextSummary, cursorMessageId: request.contextSummaryCursorMessageID)
        var requestContext = try buildRequestContext(
            for: request, systemPrompt: systemPrompt, tools: tools, summary: summary
        )
        guard !request.isPrivateChat,
              (request.contextWindowTokens ?? request.model.maxInputTokens ?? 0) > 0 else {
            return requestContext
        }

        while !requestContext.excludedMessages.isEmpty {
            let compacted = try await compactBeforeSending(
                request,
                systemPrompt: systemPrompt,
                tools: tools,
                summary: summary
            )
            summary = (compacted.summary, compacted.cursorMessageId)
            requestContext = try buildRequestContext(
                for: request, systemPrompt: systemPrompt, tools: tools, summary: summary
            )
        }
        return requestContext
    }

    private func buildRequestContext(
        for request: ChatTurnRequest,
        systemPrompt: String,
        tools: [ToolDefinition],
        summary: (text: String?, cursorMessageId: UUID?)
    ) throws -> ContextWindowBuilder.Context {
        let profileContext = request.isPrivateChat ? "" : getUserProfileContextUseCase?.execute() ?? ""
        let memoryContext = request.isPrivateChat ? "" : getMemoryContextUseCase?.execute() ?? ""
        let effectiveSystemPrompt = ChatRequestPreparation.effectiveSystemPrompt(
            profileContext: profileContext,
            memoryContext: memoryContext,
            workspaceContext: request.workspaceContext,
            conversationSystemPrompt: systemPrompt
        )
        let partition = ChatRequestPreparation.partition(
            messages: request.messages,
            summary: summary.text,
            cursorMessageId: summary.cursorMessageId
        )
        let context = ContextWindowBuilder().build(
            messages: ImageAttachmentContext.messagesForModel(partition.messages, model: request.model),
            systemPrompt: effectiveSystemPrompt,
            summary: summary.text,
            model: ChatRequestPreparation.applyingContextWindow(request.contextWindowTokens, to: request.model),
            tools: tools,
            compactedMessageCount: partition.compactedCount
        )
        guard !context.isLatestTurnOverBudget else { throw ChatContextError.latestTurnExceedsContextWindow }
        return context
    }

    private func compactBeforeSending(
        _ request: ChatTurnRequest,
        systemPrompt: String,
        tools: [ToolDefinition],
        summary: (text: String?, cursorMessageId: UUID?)
    ) async throws -> CompactedConversation {
        try Task.checkCancellation()
        let configuration = CompactionConfiguration(
            existingSummary: summary.text,
            summaryCursorMessageId: summary.cursorMessageId,
            model: request.model.id,
            contextWindowTokens: request.contextWindowTokens ?? request.model.maxInputTokens,
            maxOutputTokens: request.model.maxOutputTokens,
            systemPrompt: ChatRequestPreparation.effectiveSystemPrompt(
                profileContext: request.isPrivateChat ? "" : getUserProfileContextUseCase?.execute() ?? "",
                memoryContext: request.isPrivateChat ? "" : getMemoryContextUseCase?.execute() ?? "",
                workspaceContext: request.workspaceContext,
                conversationSystemPrompt: systemPrompt
            ),
            tools: tools
        )
        guard let compacted = try await makeCompactionUseCase(for: request).execute(
            messages: ImageAttachmentContext.messagesForModel(request.messages, model: request.model),
            configuration: configuration
        ), compactionCursorAdvanced(
            from: summary.cursorMessageId,
            to: compacted.cursorMessageId,
            in: request.messages
        ) else {
            throw ChatContextError.automaticCompactionFailed
        }
        try Task.checkCancellation()
        try await request.applyCompaction(compacted, summary.text, summary.cursorMessageId)
        return compacted
    }

    private func compactionCursorAdvanced(
        from currentCursorMessageId: UUID?,
        to newCursorMessageId: UUID,
        in messages: [ChatMessage]
    ) -> Bool {
        guard let newIndex = messages.firstIndex(where: { $0.id == newCursorMessageId }) else { return false }
        guard let currentCursorMessageId else { return true }
        guard let currentIndex = messages.firstIndex(where: { $0.id == currentCursorMessageId }) else { return false }
        return newIndex > currentIndex
    }
}

// MARK: - Parameter helpers

private extension ChatCompletionsTurnEngine {
    func cappedParameters(_ parameters: ModelParameters, model: LLMModel) -> ModelParameters {
        guard let maxOutputTokens = model.maxOutputTokens, let requested = parameters.maxTokens else {
            return parameters
        }
        return ModelParameters(
            temperature: parameters.temperature,
            maxTokens: min(requested, maxOutputTokens),
            topP: parameters.topP
        )
    }
}

// MARK: - Local skills

private extension ChatCompletionsTurnEngine {
    /// Names the skills installed on this device for a turn that can read them.
    func localSkillSection(for request: ChatTurnRequest, tools: [ToolDefinition]) async -> String? {
        guard let store = request.localSkillStore,
              tools.contains(where: { $0.function.name == ReadSkillTool.name }) else { return nil }
        return SkillPromptSection.makeLocal(skills: await store.loadSkills())
    }
}

// MARK: - StreamChunk mapping

extension StreamChunk {
    /// The turn event a regular streaming chunk folds into as the agent loop's events do.
    var asAgentEvent: AgentEvent {
        switch self {
        case .token(let token):
            .token(token)
        case .reasoning(let text):
            .reasoning(text)
        case .usage(let usage):
            .usage(usage)
        case .image(let imageData):
            .image(imageData)
        case .generatedFiles(let files):
            .skillGeneratedFiles(files)
        }
    }
}
