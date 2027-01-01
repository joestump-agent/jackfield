//
//  ChatViewModel+Message.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Message

extension ChatViewModel {
    struct SendMessageContext {
        let chatID: UUID
        let text: String
        let messages: [ChatMessage]
        let modelId: String
        let assistantId: UUID
        let systemPrompt: String
        let parameters: ModelParameters
        let webSearchEnabled: Bool
        let modelCapabilities: [LLMModel.Capability]
        let selectedModel: LLMModel
        let contextWindowTokens: Int?
        let contextSummary: String?
        let contextSummaryCursorMessageId: UUID?
        let conversationConfiguration: ChatModelConfiguration
    }

    /// Starts one chat turn through the turn engine and folds its events into the transcript.
    func performTurn(_ context: SendMessageContext) async {
        await refreshWorkspaceEnvironment(chatID: context.chatID)
        guard !Task.isCancelled, isActiveStream(context.assistantId),
              case .loaded(let loadedState) = state, loadedState.chatID == context.chatID else { return }
        let request = makeChatTurnRequest(context, loadedState: loadedState)
        // Agent-loop turns checkpoint the transcript as it grows; regular streaming and the
        // dedicated image flow persist once, at completion.
        let checkpointsTranscript = context.selectedModel.mode != .imageGeneration
            && context.modelCapabilities.contains(.functionCalling)
        var reportedPromptTokens: Int?
        var needsFreshContextEstimate = false
        do {
            for try await event in turnEngine.startTurn(request) {
                if case .promptUsage(let promptTokens) = event { reportedPromptTokens = promptTokens }
                if case .toolCallStarted(let toolCall) = event,
                   toolCall.function.name == MCPToolSearchTool.name
                       || BuiltInTool(rawValue: toolCall.function.name)?.refreshesContextEstimate == true {
                    needsFreshContextEstimate = true
                }
                guard !Task.isCancelled,
                      isActiveStream(context.assistantId),
                      await processTurnEvent(
                        event,
                        assistantMessageId: context.assistantId,
                        checkpointsTranscript: checkpointsTranscript
                      ) else { return }
            }
            await handleTurnSuccess(context.assistantId, modelId: context.modelId,
                reportedPromptTokens: needsFreshContextEstimate ? nil : reportedPromptTokens
            )
        } catch is CancellationError {
            if isActiveStream(context.assistantId) { cancelActiveStreaming() }
        } catch {
            await handleTurnFailure(error, assistantMessageId: context.assistantId, modelId: context.modelId)
        }
    }

    /// Launches one turn: it takes ownership of the assistant message, begins the streaming
    /// background phase, and runs the turn through the engine off the current task.
    func startTurn(_ context: SendMessageContext) {
        streamTask?.cancel()
        if case .loaded(var loadedState) = state {
            loadedState.agentNotices = []
            loadedState.didReportBudgetExhaustion = false
            state = .loaded(loadedState)
        }
        activeAssistantMessageId = context.assistantId
        beginStreamingBackground(for: context.assistantId)
        streamingBackgroundUseCase.update(
            context.selectedModel.mode == .imageGeneration ? .generatingImage : .thinking
        )
        streamTask = Task { await performTurn(context) }
    }

    /// Assembles the engine request for a turn from the context the turn was started with and the
    /// chat's current tool discovery state.
    func makeChatTurnRequest(_ context: SendMessageContext, loadedState: LoadedState) -> ChatTurnRequest {
        let usesAgentLoop = context.modelCapabilities.contains(.functionCalling)
        let toolRegistry = usesAgentLoop
            ? makeToolRegistry(
                webSearchEnabled: context.webSearchEnabled, loadedState: loadedState, messages: context.messages
            )
            : ToolRegistry(tools: [])
        if usesAgentLoop { updateImageToolModelNames(registry: toolRegistry) }
        return ChatTurnRequest(
            chatID: context.chatID,
            assistantMessageID: context.assistantId,
            messages: context.messages,
            model: context.selectedModel,
            parameters: context.parameters,
            systemPrompt: context.systemPrompt,
            contextWindowTokens: context.contextWindowTokens,
            contextSummary: context.contextSummary,
            contextSummaryCursorMessageID: context.contextSummaryCursorMessageId,
            isPrivateChat: isPrivateChat,
            toolRegistry: toolRegistry,
            workspaceContext: workspaceContextPrompt(for: loadedState),
            localSkillStore: makeLocalSkillStore(for: loadedState),
            applyCompaction: { [weak self] compacted, expectedSummary, expectedCursorMessageID in
                guard let self else { throw CancellationError() }
                try await self.persistPreflightCompaction(
                    compacted,
                    expectedSummary: expectedSummary,
                    expectedCursorMessageId: expectedCursorMessageID,
                    sendContext: context
                )
            }
        )
    }

    func sendMessage() {
        commitComposerEdit()
        guard case .loaded(var loadedState) = state else { return }
        guard !loadedState.isPreparingAttachment,
              !loadedState.isStartingRecording, !loadedState.isRecording, !loadedState.isTranscribing else { return }
        let text = loadedState.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !loadedState.pendingAttachments.isEmpty,
              let model = loadedState.selectedModel else { return }
        guard validateImageGenerationInput(
            text: text,
            attachments: loadedState.pendingAttachments,
            model: model
        ) else { return }

        if activeAssistantMessageId != nil {
            cancelActiveStreaming()
            guard case .loaded(var loadedState) = state else { return }
            let followUpText = loadedState.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !followUpText.isEmpty || !loadedState.pendingAttachments.isEmpty else { return }
            performSend(text: followUpText, model: model, loadedState: &loadedState)
        } else {
            performSend(text: text, model: model, loadedState: &loadedState)
        }
    }

    func prepareMessageState(text: String, model: LLMModel, loadedState: inout LoadedState) -> UUID {
        let draftParent = draftConversation(in: loadedState)
        if loadedState.conversation == nil, !isPrivateChat {
            loadedState.conversation = Conversation(
                id: loadedState.pendingSessionId,
                modelId: model.id,
                systemPrompt: loadedState.systemPrompt,
                contextWindowTokens: loadedState.contextWindowTokens
            )
        }
        let userMessage = ChatMessage(role: .user, content: text, attachments: loadedState.pendingAttachments)
        loadedState.messages.append(userMessage)
        loadedState.inputText = ""
        loadedState.inputRevision += 1
        loadedState.pendingAttachments = []
        loadedState.isStreaming = true
        loadedState.errorMessage = nil
        let assistantMessage = ChatMessage(role: .assistant, content: "")
        loadedState.messages.append(assistantMessage)
        loadedState.agentRoundUsages = [:]
        loadedState.agentNotices = []
        loadedState.didReportBudgetExhaustion = false
        loadedState.pendingAgentRoundUsage = nil
        loadedState.responseRevision += 1
        refreshContextUsage(in: &loadedState)
        if loadedState.conversation?.title.isEmpty == true {
            loadedState.conversation?.title = text.isEmpty
                ? String(localized: "New Conversation")
                : String(text.prefix(50))
        }
        state = .loaded(loadedState)
        if let draftParent {
            pendingDrafts[draftParent.id] = PendingDraft(text: "", parentRevision: draftParent.updatedAt)
            flushDraft()
        }
        return assistantMessage.id
    }

    private func performSend(text: String, model: LLMModel, loadedState: inout LoadedState) {
        PerformanceSignpost.begin(.firstToken)
        LogManager.info("sendMessage model=\(model.id) attachments=\(loadedState.pendingAttachments.count)")

        let configuration = captureModelConfiguration(for: loadedState)
        let assistantId = prepareMessageState(text: text, model: model, loadedState: &loadedState)
        let currentMessages = loadedState.messages.filter { $0.id != assistantId }
        let systemPrompt = loadedState.systemPrompt
        let parameters = configuration.parameters
        let webSearchEnabled = loadedState.isWebSearchEnabled
        let modelCapabilities = model.capabilities
        let contextWindowTokens = configuration.contextWindowTokens
        let conversationConfiguration = loadedState.modelConfiguration
        let contextSummary = loadedState.conversation?.contextSummary
        let contextSummaryCursorMessageId = loadedState.conversation?.contextSummaryCursorMessageId
        let chatID = loadedState.chatID

        startTurn(SendMessageContext(
            chatID: chatID,
            text: text,
            messages: currentMessages,
            modelId: model.id,
            assistantId: assistantId,
            systemPrompt: systemPrompt,
            parameters: parameters,
            webSearchEnabled: webSearchEnabled,
            modelCapabilities: modelCapabilities,
            selectedModel: model,
            contextWindowTokens: contextWindowTokens,
            contextSummary: contextSummary,
            contextSummaryCursorMessageId: contextSummaryCursorMessageId,
            conversationConfiguration: conversationConfiguration
        ))
    }
}

// MARK: - Private

private extension ChatViewModel {
    func handleTurnFailure(_ error: Error, assistantMessageId: UUID, modelId: String) async {
        guard !Task.isCancelled, isActiveStream(assistantMessageId) else { return }
        flushStreamingTextUpdates(for: assistantMessageId)
        guard case .loaded(var currentState) = state else { return }
        if currentState.didReportBudgetExhaustion {
            await handleTurnSuccess(assistantMessageId, modelId: modelId, reportedPromptTokens: nil)
            return
        }
        LogManager.error("performTurn failed type=\(type(of: error))")
        if let index = currentState.messages.firstIndex(where: { $0.id == assistantMessageId }),
           currentState.messages[index].content.isEmpty,
           (currentState.messages[index].reasoningContent ?? "").isEmpty,
           currentState.messages[index].attachments.isEmpty {
            currentState.messages.remove(at: index)
        }
        currentState.isStreaming = false
        currentState.isSearchingWeb = false
        currentState.activeToolCallIds = []
        currentState.activeToolNamesById = [:]
        currentState.liveAgentToolCalls = []
        currentState.errorMessage = error.localizedDescription
        refreshContextUsage(in: &currentState)
        state = .loaded(currentState)
        scheduleErrorDismiss()
        streamingBackgroundUseCase.update(.saving)
        await persistConversation()
        guard !Task.isCancelled, isActiveStream(assistantMessageId) else { return }
        streamingBackgroundUseCase.end(success: false)
        completeActiveStream(assistantMessageId)
    }

    func processTurnEvent(
        _ event: AgentEvent,
        assistantMessageId: UUID,
        checkpointsTranscript: Bool
    ) async -> Bool {
        if let phase = streamingBackgroundPhase(for: event) {
            streamingBackgroundUseCase.update(phase)
        }
        switch event {
        case .token(let text):
            return await publishAgentTextUpdate(.token(text), assistantMessageId: assistantMessageId)
        case .reasoning(let text):
            return await publishAgentTextUpdate(.reasoning(text), assistantMessageId: assistantMessageId)
        case .completed:
            flushStreamingTextUpdates(for: assistantMessageId)
        default:
            flushStreamingTextUpdates(for: assistantMessageId)
            if case .responseDiscarded = event { resetStreamingTextUpdates() }
            guard case .loaded(var currentState) = state else { return false }
            applyAgentEvent(event, to: &currentState, assistantMessageId: assistantMessageId)
            state = .loaded(currentState)
        }
        if checkpointsTranscript {
            switch event {
            case .transcriptAppended, .generatedImage, .image, .skillGeneratedFiles:
                // The turn goes on while this saves and waits for the last save when it ends.
                scheduleConversationPersistence()
            default:
                break
            }
        }
        return true
    }

    func publishAgentTextUpdate(_ update: StreamingTextUpdate, assistantMessageId: UUID) async -> Bool {
        guard case .loaded = state, isActiveStream(assistantMessageId) else { return false }
        let didPublish = enqueueStreamingTextUpdate(update, assistantMessageId: assistantMessageId)
        if didPublish { await Task.yield() }
        return true
    }

    private func streamingBackgroundPhase(for event: AgentEvent) -> StreamingBackgroundPhase? {
        switch event {
        case .token:
            .responding
        case .reasoning, .transcriptAppended, .responseDiscarded:
            .thinking
        case .toolCallStarted(let call):
            if BuiltInTool(rawValue: call.function.name)?.isImageGenerationTool == true {
                .generatingImage
            } else {
                .usingTools
            }
        case .toolCallCompleted:
            .usingTools
        default:
            nil
        }
    }

    func handleTurnSuccess(
        _ assistantId: UUID,
        modelId: String,
        reportedPromptTokens: Int?
    ) async {
        flushStreamingTextUpdates(for: assistantId)
        guard isActiveStream(assistantId), case .loaded(var finalState) = state else { return }
        finalState.isStreaming = false
        finalState.isSearchingWeb = false
        finalState.activeToolCallIds = []
        finalState.activeToolNamesById = [:]
        finalState.liveAgentToolCalls = []
        finalState.pendingAgentRoundUsage = nil

        if let index = finalState.messages.firstIndex(where: { $0.id == assistantId }),
           finalState.messages[index].content.isEmpty,
           (finalState.messages[index].reasoningContent ?? "").isEmpty,
           finalState.messages[index].attachments.isEmpty {
            finalState.messages.remove(at: index)
            finalState.errorMessage = String(localized: "The model returned an empty response. Please try again.")
        }

        refreshContextUsage(
            in: &finalState,
            calibratedPromptTokens: contextTokensAfterResponse(
                promptTokens: reportedPromptTokens,
                assistantMessageId: assistantId,
                state: finalState
            )
        )
        state = .loaded(finalState)
        LogManager.success("performTurn completed model=\(modelId)")
        streamingBackgroundUseCase.update(.saving)
        let didPersist = await persistConversation()
        if didPersist, let conversationId = finalState.conversation?.id, !isPrivateChat {
            Task {
                if let updated = try? await updateConversationMetadataUseCase.execute(
                    conversationId: conversationId,
                    isAutomaticRun: true
                ) {
                    applyPersistedConversation(updated, submittedConversation: updated)
                }
            }
        }
        guard !Task.isCancelled, isActiveStream(assistantId) else { return }
        let didComplete = isPrivateChat || didPersist
        if didComplete {
            if streamingBackgroundUseCase.shouldSendCompletionNotification {
                notifyStreamingCompletedUseCase.execute()
            }
        } else {
            scheduleConversationPersistence()
        }
        streamingBackgroundUseCase.end(success: didComplete)
        completeActiveStream(assistantId)
    }
}
