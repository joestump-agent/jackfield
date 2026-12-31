//
//  ChatViewModel+Agent.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 05/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Agent streaming helpers

extension ChatViewModel {
    func agentToolDefinitions(for loadedState: LoadedState) -> [ToolDefinition] {
        guard loadedState.selectedModel?.capabilities.contains(.functionCalling) == true else { return [] }
        return makeToolRegistry(
            webSearchEnabled: loadedState.isWebSearchEnabled,
            loadedState: loadedState
        ).definitions
    }

    func requestSystemPrompt(
        _ conversationSystemPrompt: String,
        modelCapabilities: [LLMModel.Capability],
        advertisedTools: [ToolDefinition]
    ) -> String {
        guard modelCapabilities.contains(.functionCalling) else { return conversationSystemPrompt }
        return ChatRequestPreparation.agentSystemPrompt(
            conversationSystemPrompt, advertisedTools: advertisedTools
        )
    }

    func applyAgentEvent(_ event: AgentEvent, to state: inout LoadedState, assistantMessageId: UUID) {
        // Handle events that update UI state (no message index needed)
        switch event {
        case .toolCallStarted(let toolCall):
            state.activeToolCallIds.insert(toolCall.id)
            state.activeToolNamesById[toolCall.id] = toolCall.function.name
            state.liveAgentToolCalls.removeAll { $0.toolCall.id == toolCall.id }
            state.liveAgentToolCalls.append(AgentLiveToolCall(toolCall: toolCall))
            // New activity rows grow the list without text, so scroll follow needs its own signal.
            state.streamingRevision += 1
            state.isSearchingWeb = state.activeToolNamesById.values.contains(BuiltInTool.webSearch.rawValue)
            return
        case .toolCallCompleted(let toolCallId, let result, let searchResults):
            state.activeToolCallIds.remove(toolCallId)
            state.activeToolNamesById.removeValue(forKey: toolCallId)
            if let liveIndex = state.liveAgentToolCalls.firstIndex(where: { $0.toolCall.id == toolCallId }) {
                state.liveAgentToolCalls[liveIndex].result = result
            }
            state.isSearchingWeb = state.activeToolNamesById.values.contains(BuiltInTool.webSearch.rawValue)
            mergeSearchResults(searchResults, into: &state, assistantMessageId: assistantMessageId)
            return
        case .budgetWarning(let text):
            // The turn's tool rounds are inserted ahead of the reply, so the anchor is the latest round before it, or
            // the user's message while the first round still runs.
            let anchor = state.messages.prefix(while: { $0.id != assistantMessageId }).last(where: {
                $0.role == .user || ($0.role == .assistant && $0.toolCalls?.isEmpty == false)
            })?.id
            state.agentNotices.append(AgentTranscriptNotice(text: text, afterMessageID: anchor))
            state.streamingRevision += 1
            return
        case .transcriptAppended(let messages):
            guard let index = state.messages.firstIndex(where: { $0.id == assistantMessageId }) else { return }
            state.messages.insert(contentsOf: messages, at: index)
            state.liveAgentToolCalls = []
            if let usage = state.pendingAgentRoundUsage, let roundId = messages.first?.id {
                state.agentRoundUsages[roundId] = usage
            }
            state.pendingAgentRoundUsage = nil
            state.streamingRevision += 1
            refreshContextUsage(in: &state)
            return
        case .completed:
            return
        default:
            break
        }

        // All remaining events update the assistant message content
        guard let index = state.messages.firstIndex(where: { $0.id == assistantMessageId }) else { return }
        applyAgentContentEvent(event, at: index, in: &state)
    }

    func applyAgentContentEvent(_ event: AgentEvent, at index: Int, in state: inout LoadedState) {
        switch event {
        case .token(let text):
            state.messages[index].content += text
        case .reasoning(let text):
            state.messages[index].reasoningContent = (state.messages[index].reasoningContent ?? "") + text
        case .responseDiscarded:
            state.messages[index].content = ""
            state.messages[index].reasoningContent = nil
            state.streamingRevision += 1
        case .budgetExhausted(let text):
            let separator = state.messages[index].content.isEmpty ? "" : "\n\n"
            state.messages[index].content += separator + text
            state.didReportBudgetExhaustion = true
            state.streamingRevision += 1
        case .usage(let usage):
            state.pendingAgentRoundUsage = agentRoundUsage(usage, since: state.messages[index].tokenUsage)
            state.messages[index].tokenUsage = usage
        case .promptUsage(let promptTokens):
            refreshContextUsage(in: &state, calibratedPromptTokens: promptTokens)
        case .image(let imageData):
            appendGeneratedImageAttachment(imageData, mimeType: nil, at: index, in: &state)
        case .generatedImage(let image):
            appendGeneratedImageAttachment(image.data, mimeType: image.mimeType, at: index, in: &state)
        case .skillGeneratedFiles(let files):
            appendSkillGeneratedFiles(files, at: index, in: &state)
        default:
            break
        }
    }

    func generationSecondsDelta(_ current: Double?, since previous: Double?) -> Double? {
        guard let current else { return nil }
        return max(0, current - (previous ?? 0))
    }

    func agentRoundUsage(_ usage: TokenUsage, since previous: TokenUsage?) -> TokenUsage {
        let promptTokens = max(0, usage.promptTokens - (previous?.promptTokens ?? 0))
        let completionTokens = max(0, usage.completionTokens - (previous?.completionTokens ?? 0))
        return TokenUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            totalTokens: promptTokens + completionTokens,
            generationSeconds: generationSecondsDelta(usage.generationSeconds, since: previous?.generationSeconds)
        )
    }

    func makeToolRegistry(
        webSearchEnabled: Bool,
        loadedState providedState: LoadedState? = nil,
        messages: [ChatMessage]? = nil
    ) -> ToolRegistry {
        WorkCounter.record(.toolRegistryBuild)
        var tools: [any ChatToolProtocol] = [
            GetCurrentDatetimeTool(), GetLocationTool(), LookupContactTool(), SetReminderTool(), GetRemindersTool(),
            AskUserTool(), TodosTool(),
            ReadSkillTool(
                store: makeLocalSkillStore(for: providedState),
                skillHub: FetchSkillsUseCase(settingsManager: settingsManager)
            )
        ]
        if isPrivateChat == false {
            // Scheduled tasks persist their prompt and write their runs to a saved chat, so they
            // stay out of Private Chat, which keeps nothing.
            tools.append(CronCreateTool(
                store: ScheduledTaskStore.shared, defaultConversationID: resolvedLoadedState(providedState)?.chatID
            ))
            tools.append(CronListTool(store: ScheduledTaskStore.shared))
            tools.append(CronDeleteTool(store: ScheduledTaskStore.shared))
            tools.append(SaveMemoryTool(memoryManager: memoryManager ?? MemoryManager()))
            tools.append(DeleteMemoryTool(memoryManager: memoryManager ?? MemoryManager()))
            let historyUseCase = conversationHistoryUseCase ?? ConversationHistoryUseCase()
            tools.append(ListConversationsTool(conversationHistoryUseCase: historyUseCase))
            tools.append(SearchConversationsTool(conversationHistoryUseCase: historyUseCase))
            tools.append(GetConversationTool(conversationHistoryUseCase: historyUseCase))
        }
        let state = resolvedLoadedState(providedState)
        if let loadedState = state, !loadedState.awaitingModelSelection {
            if webSearchEnabled {
                tools.append(makeSearchTool(for: loadedState))
            }
            appendImageTools(from: loadedState, messages: messages, to: &tools)
        }
        appendDesktopCodingTools(to: &tools, loadedState: state)
        tools = tools.map { ConfiguredBuiltInTool(tool: $0, settingsManager: settingsManager) }
        if let loadedState = state, !loadedState.awaitingModelSelection {
            appendMCPTools(from: loadedState, to: &tools)
        }
        return ToolRegistry(
            tools: tools, servers: state?.availableMCPServers ?? [], mcpAuthorizer: mcpAuthorizationCoordinator,
            a2a: makeA2AToolContext(messages: messages)
        )
    }

    /// The A2A tool dependencies, from the saved agents. Nil when no agent is saved, so the
    /// registry keeps the A2A tools out of a chat that has none to discover. The registry is also
    /// built to estimate the context, so nothing here reads the Keychain until a tool runs.
    /// - parameter messages: The transcript of the turn the registry is for, whose earlier calls
    ///   say which agent runs which task.
    func makeA2AToolContext(messages: [ChatMessage]?) -> A2AToolContext? {
        let settingsManager = self.settingsManager
        let agents = settingsManager.getA2AAgents()
        guard !agents.isEmpty else { return nil }
        if let messages { a2aTaskLedger.restore(from: messages) }
        let store = A2AAgentStore.shared
        let asker = A2AToolQuestionAsker(responder: userQuestionCoordinator)
        return A2AToolContext(
            agents: agents,
            permissionFor: { agentID in await settingsManager.getMCPToolPermission(for: "a2a.\(agentID)") },
            isSignedIn: { agent in await store.isSignedIn(agent) },
            repositoryFor: { agentID in
                guard let record = await store.listAgents().record(named: agentID) else {
                    throw A2AToolError.agentNotFound
                }
                return await store.repository(for: record)
            },
            askPermission: { agentName, request in
                try await asker.askPermission(agentName: agentName, request: request)
            },
            answerQuestions: { agentName, request in try await asker.answers(to: request, agentName: agentName) },
            taskLedger: a2aTaskLedger
        )
    }

    /// Local skills: the user's own skill folders and those of the folder attached to this chat. A chat
    /// without a folder finds none, and so does a build without the coding tools.
    func makeLocalSkillStore(
        for loadedState: LoadedState?, isSupported: Bool = DesktopCodingTools.isSupported
    ) -> LocalSkillStore {
        LocalSkillStore(
            workspaceDirectory: isSupported ? makeDesktopCodingWorkspace(for: loadedState)?.root : nil
        )
    }

    func resolvedLoadedState(_ providedState: LoadedState?) -> LoadedState? {
        if let providedState { return providedState }
        guard case .loaded(let loadedState) = state else { return nil }
        return loadedState
    }
}

// MARK: - Private

private extension ChatViewModel {
    func appendGeneratedImageAttachment(
        _ data: Data,
        mimeType: String?,
        at index: Int,
        in state: inout LoadedState
    ) {
        if let attachment = generatedImageAttachment(data: data, mimeType: mimeType, state: state) {
            state.messages[index].attachments.append(attachment)
        }
    }

    func mergeSearchResults(
        _ searchResults: [LiteLLMSearchResult]?,
        into state: inout LoadedState,
        assistantMessageId: UUID
    ) {
        guard let results = searchResults, !results.isEmpty,
              let index = state.messages.firstIndex(where: { $0.id == assistantMessageId }) else { return }
        var merged = state.messages[index].webSearchResults ?? []
        merged.append(contentsOf: results)
        state.messages[index].webSearchResults = merged
    }

}
