//
//  ChatTurnEngine.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - ChatTurnRequest

/// One turn of a chat, as the chat view model starts it: the conversation and model the turn runs
/// with, and the collaborators the turn's work uses.
struct ChatTurnRequest: Sendable {
    let chatID: UUID
    /// The placeholder assistant message the turn fills in.
    let assistantMessageID: UUID
    /// The conversation so far, without the placeholder assistant message.
    let messages: [ChatMessage]
    let model: LLMModel
    let parameters: ModelParameters
    let systemPrompt: String
    let contextWindowTokens: Int?
    let contextSummary: String?
    let contextSummaryCursorMessageID: UUID?
    let isPrivateChat: Bool
    /// The tools the turn advertises, as the chat view model assembled them from its discovery
    /// and settings state.
    let toolRegistry: ToolRegistry
    /// The folder attached to the chat and its project instructions, as the system prompt carries
    /// them; empty when the chat has no folder.
    let workspaceContext: String
    /// Where the turn finds skills on this device, so the system prompt can name them.
    var localSkillStore: LocalSkillStore?
    /// Persists a preflight compaction the turn made before sending, keeping the turn's summary
    /// durable until the model accepts the prompt. Fails when the chat changed under the turn.
    let applyCompaction: ChatTurnCompactionApplying
}

/// The closure the engine calls to persist one preflight compaction. `expectedSummary` and
/// `expectedCursorMessageID` are the summary state the turn started with.
typealias ChatTurnCompactionApplying = @Sendable (
    _ compacted: CompactedConversation,
    _ expectedSummary: String?,
    _ expectedCursorMessageID: UUID?
) async throws -> Void

// MARK: - ChatTurnEngine

/// Runs the turns of one chat backend. The chat view model drives the engine: it starts a turn,
/// stops it, resumes it, and answers the questions a turn asks; the engine streams the turn's
/// events, which the view model folds into the transcript.
///
/// The chat-completions engine (`ChatCompletionsTurnEngine`) runs turns over the chat server's
/// `/v1/chat/completions`, with the agent loop, MCP, web search, and built-in tools. The kagent
/// A2A engine joins it behind this protocol.
@MainActor
protocol ChatTurnEngine: Sendable {
    /// Starts a turn for the request and streams its events until the turn completes, fails, or
    /// is stopped. Stopping the turn cancels the stream, which ends the turn's work with it:
    /// model requests, tool calls, approvals, and questions all end when the stream ends.
    func startTurn(_ request: ChatTurnRequest) -> AsyncThrowingStream<AgentEvent, Error>

    /// Stops the turn under way, keeping whatever it delivered so far.
    func stopTurn()

    /// Resumes a turn whose stream ended before the turn completed.
    func resumeTurn() async

    /// Answers the question a turn asked with the user's reply.
    func answer(questionID: UUID, text: String)
}
