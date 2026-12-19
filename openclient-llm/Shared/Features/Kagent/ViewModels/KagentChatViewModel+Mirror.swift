//
//  KagentChatViewModel+Mirror.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Local mirror

extension KagentChatViewModel {
    /// Queues a write of the transcript into the local conversation. Consecutive writes collapse
    /// into one, so a fast turn does not write twice at once.
    func scheduleMirrorPersistence() {
        mirrorTask?.cancel()
        mirrorTask = Task { [weak self] in
            await self?.persistMirror()
        }
    }

    /// Writes the transcript into the local conversation and refreshes the session binding. The
    /// kagent server holds the truth; this copy feeds recents, search, and offline reading.
    func persistMirror() async {
        // A chat opened with a session adopts the conversation bound to it, so a session has one
        // conversation however the chat was opened.
        if mirroredConversation == nil, let sessionID = session?.id {
            let bindings = (try? await conversationRepository.loadAgentBindings()) ?? []
            let localConversations = (try? await conversationRepository.loadLocal()) ?? []
            if let binding = bindings.first(where: { $0.sessionID == sessionID }),
               let conversation = localConversations.first(where: { $0.id == binding.conversationId }) {
                mirroredConversation = conversation
                conversationID = conversation.id
            }
        }
        let messages = mirroredMessages()
        var record = mirroredConversation ?? Conversation(
            id: conversationID,
            title: derivedMirrorTitle(),
            modelId: Conversation.agentModelID(for: agent.id),
            messages: messages
        )
        record.modelId = Conversation.agentModelID(for: agent.id)
        record.messages = messages
        if record.title.isEmpty { record.title = derivedMirrorTitle() }
        record.updatedAt = Date()
        do {
            let saved = try await conversationRepository.save(record, expectedBase: mirroredConversation)
            mirroredConversation = saved
            try await conversationRepository.saveAgentBinding(
                ConversationAgentBinding(
                    conversationId: conversationID,
                    agentID: agent.id,
                    sessionID: session?.id,
                    lastTaskID: taskID ?? settledTaskID
                )
            )
            NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
        } catch {
            LogManager.error("Kagent chat mirror persistence failed category=chat")
        }
    }

    /// The title a mirrored conversation gets: the session's name, or the user's first words.
    func derivedMirrorTitle() -> String {
        if let name = session?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let firstUserText = blocks.lazy.compactMap { block -> String? in
            if case .userMessage(_, let text, _) = block { return text }
            return nil
        }
        .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let firstUserText else { return "" }
        return String(firstUserText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
    }

    /// The transcript as `ChatMessage`s: the user's text, the replies with their reasoning and
    /// token usage, and the tool calls with their results. Message ids hash the kagent block ids,
    /// so the same block maps to the same message across reloads.
    func mirroredMessages() -> [ChatMessage] {
        var messages: [ChatMessage] = []
        var reasoningByArtifactID: [String: String] = [:]
        for block in blocks {
            switch block {
            case .userMessage(let id, let text, let sentAt):
                messages.append(ChatMessage(
                    id: KagentChatBlockView.uuid(for: id),
                    role: .user,
                    content: text,
                    timestamp: sentAt
                ))
            case .thought(let id, let text):
                let artifactID = id.hasSuffix("/thought") ? String(id.dropLast("/thought".count)) : id
                reasoningByArtifactID[artifactID] = text
            case .agentText(let id, let text, _, let sentAt, let usage):
                messages.append(ChatMessage(
                    id: KagentChatBlockView.uuid(for: id),
                    role: .assistant,
                    content: text,
                    reasoningContent: reasoningByArtifactID[id],
                    timestamp: sentAt ?? Date(),
                    tokenUsage: usage
                ))
            case .tool(let row):
                let pairingKey = row.activity.pairingKey
                messages.append(ChatMessage(
                    id: KagentChatBlockView.uuid(for: "\(row.id)/call"),
                    role: .assistant,
                    content: "",
                    timestamp: Date(),
                    toolCalls: [ToolCall(
                        id: pairingKey,
                        type: "function",
                        function: ToolCallFunction(name: row.activity.name, arguments: row.activity.arguments)
                    )]
                ))
                messages.append(ChatMessage(
                    id: KagentChatBlockView.uuid(for: row.id),
                    role: .tool,
                    content: row.activity.response
                        ?? (row.endedWithoutResult ? KagentChatToolRow.endedWithoutResultText : ""),
                    timestamp: Date(),
                    toolCallId: pairingKey,
                    toolName: row.activity.name
                ))
            case .notice:
                break
            }
        }
        return messages
    }

    /// Rebuilds the visible rows from the local mirror for a chat that opens before the server
    /// answers: the rows an offline chat reads, and the rows a failed load leaves behind. A
    /// transcript the server holds replaces them when a load succeeds.
    func seedBlocksFromMirror() {
        guard blocks.isEmpty, let messages = mirroredConversation?.messages, !messages.isEmpty else { return }
        var seeded: [KagentChatBlock] = []
        // Consecutive tool calls of one response share a round; a user message or the reply that
        // ends the turn starts the next.
        var roundArtifactID: String?
        var roundIndex = 0
        var awaitingResultIndex: Int?
        for message in messages {
            switch message.role {
            case .user:
                roundArtifactID = nil
                awaitingResultIndex = nil
                seeded.append(.userMessage(id: message.id.uuidString, text: message.content, sentAt: message.timestamp))
            case .assistant:
                if let reasoning = message.reasoningContent?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !reasoning.isEmpty {
                    seeded.append(.thought(id: "\(message.id.uuidString)/thought", text: reasoning))
                }
                if let toolCall = message.toolCalls?.first {
                    let artifactID = roundArtifactID ?? "seeded/\(message.id.uuidString)"
                    roundArtifactID = artifactID
                    roundIndex += 1
                    seeded.append(.tool(KagentChatToolRow(
                        id: "\(artifactID)/\(roundIndex)",
                        activity: KagentToolActivity(
                            id: "\(artifactID)/\(roundIndex)", callID: toolCall.id, name: toolCall.function.name,
                            arguments: toolCall.function.arguments, response: nil, usage: nil
                        )
                    )))
                    awaitingResultIndex = seeded.count - 1
                } else {
                    roundArtifactID = nil
                    awaitingResultIndex = nil
                    seeded.append(.agentText(
                        id: message.id.uuidString, text: message.content, isStreaming: false,
                        sentAt: message.timestamp, usage: message.tokenUsage
                    ))
                }
            case .tool:
                guard let index = awaitingResultIndex, case .tool(var row) = seeded[index] else { continue }
                row.activity.response = message.content
                row.resultID = message.id.uuidString
                seeded[index] = .tool(row)
            case .system:
                break
            }
        }
        blocks = seeded
        // The mirror holds a transcript whose turn is over, so a call without a result is one
        // whose turn ended before it returned.
        endOpenToolRows()
    }
}
