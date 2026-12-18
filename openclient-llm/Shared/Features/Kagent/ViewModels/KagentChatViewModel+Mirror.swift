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
}
