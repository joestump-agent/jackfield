//
//  ChatTranscriptBuilder.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The rows of a model chat's transcript and what they are made of.
struct ChatTranscriptContent: Equatable {
    /// Everything the rows are built from. `ChatTranscriptBuilder` sees nothing else, so whatever a row depends on has
    /// to be here, where a change to it builds the rows again.
    struct Source: Equatable {
        let messages: [ChatMessage]
        let roundUsages: [UUID: TokenUsage]
        let liveToolCalls: [AgentLiveToolCall]
        let liveRoundUsage: TokenUsage?
        let mcpTools: [MCPToolInfo]
        let showsDebugDetails: Bool
        let isStreaming: Bool
        let notices: [AgentTranscriptNotice]

        init(loadedState: ChatViewModel.LoadedState) {
            messages = loadedState.messages
            roundUsages = loadedState.agentRoundUsages
            liveToolCalls = loadedState.liveAgentToolCalls
            liveRoundUsage = loadedState.pendingAgentRoundUsage
            mcpTools = loadedState.availableMCPTools
            showsDebugDetails = loadedState.showAgentDebugDetails
            isStreaming = loadedState.isStreaming
            notices = loadedState.agentNotices
        }
    }

    /// The messages the list shows, without tool results and empty placeholders.
    let messages: [ChatMessage]
    let agentRounds: [UUID: AgentRoundCardState]
    let liveAgentRound: AgentRoundCardState?
    let items: [ChatTranscriptItem<ChatMessage>]
}

/// Builds a model chat's rows from its settled messages, and keeps them until one of their sources changes: a message
/// added, edited or removed, a tool call's progress, a notice, or a setting the rows show.
final class ChatTranscriptBuilder {
    // MARK: - Properties

    let callStates = AgentToolCallStateCache()
    /// How many times the rows were built rather than reused.
    private(set) var buildCount = 0
    private var built: (source: ChatTranscriptContent.Source, content: ChatTranscriptContent)?
    private var pinned: PinnedList?

    /// The checklist, with what it was read from.
    private struct PinnedList {
        let messages: [ChatMessage]
        let liveCalls: [AgentLiveToolCall]
        let list: ChatTodoList?
    }

    // MARK: - Build

    func content(for source: ChatTranscriptContent.Source) -> ChatTranscriptContent {
        // Unchanged arrays share their storage, which makes comparing them immediate however long the chat is.
        if let built, built.source == source { return built.content }
        buildCount += 1
        let content = callStates.pass { build(source) }
        built = (source, content)
        return content
    }

    /// The checklist pinned above the composer.
    func todoList(for loadedState: ChatViewModel.LoadedState) -> ChatTodoList? {
        let messages = loadedState.messages
        let liveCalls = loadedState.liveAgentToolCalls
        if let pinned, pinned.messages == messages, pinned.liveCalls == liveCalls { return pinned.list }
        let list = ChatTodoList.current(messages: messages, liveCalls: liveCalls, callStates: callStates)
        pinned = PinnedList(messages: messages, liveCalls: liveCalls, list: list)
        return list
    }

    // MARK: - Private

    private func build(_ source: ChatTranscriptContent.Source) -> ChatTranscriptContent {
        let mcpTools = source.mcpTools.reduce(into: [:]) { tools, tool in
            tools[tool.prefixedName] = tool
        }
        let builtRounds = AgentRoundCardState.rounds(
            in: source.messages,
            usages: source.roundUsages,
            mcpTools: mcpTools,
            showsDebugDetails: source.showsDebugDetails,
            callStates: callStates
        )
        let rounds = builtRounds.byMessage
        let liveRound = AgentRoundCardState.live(
            from: source.liveToolCalls,
            roundIndex: builtRounds.countInLatestTurn + 1,
            usage: source.liveRoundUsage,
            mcpTools: mcpTools,
            showsDebugDetails: source.showsDebugDetails,
            callStates: callStates
        )
        let lastMessageId = source.messages.last?.id
        let messages = source.messages.filter { message in
            guard message.role != .tool else { return false }
            if rounds[message.id] != nil { return true }
            let isEmptyAssistant = message.role == .assistant
                && (message.toolCalls?.isEmpty ?? true)
                && message.content.isEmpty
                && (message.reasoningContent ?? "").isEmpty
                && message.attachments.isEmpty
            return !isEmptyAssistant || message.isInterruptedResponse
                || (source.isStreaming && message.id == lastMessageId)
        }
        return ChatTranscriptContent(
            messages: messages,
            agentRounds: rounds,
            liveAgentRound: liveRound,
            items: ChatMessageListState.items(
                messages: messages, rounds: rounds, liveRound: liveRound, isStreaming: source.isStreaming,
                notices: source.notices
            )
        )
    }
}
