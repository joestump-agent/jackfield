//
//  A2ATurnEngine+Mirror.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Local mirror

extension A2ATurnEngine {
    /// Queues a write of the transcript into the local conversation. Consecutive writes collapse
    /// into one, so a fast turn does not write twice at once.
    func scheduleMirrorPersistence() {
        mirrorTask?.cancel()
        mirrorTask = Task { [weak self] in
            await self?.persistMirror()
        }
    }

    /// A new chat's first task names the context the server put its message in. The chat takes
    /// that context as soon as the task starts, and writes its conversation and binding then, so
    /// recents lists the chat from the moment the server took the message and the list's reconcile
    /// already finds the context bound. A chat on a context, or one with a session, keeps its own.
    func adoptServerContext(_ contextID: String, updatedAt: Date? = nil) {
        guard a2aRepository != nil, agentContextID == nil, session == nil, !contextID.isEmpty else { return }
        agentContextID = contextID
        session = KagentSessionSummary(
            id: contextID,
            agentID: agentID,
            name: derivedMirrorTitle(),
            state: .ready,
            updatedAt: updatedAt,
            failureMessage: nil
        )
        onTargetChanged?()
        scheduleMirrorPersistence()
    }

    /// Takes over another conversation of the same session, which the history reconcile keeps in
    /// place of the one this chat wrote. The next write puts the whole transcript into it.
    func adoptMirroredConversation(_ conversation: Conversation) {
        guard conversation.id != conversationID else { return }
        conversationID = conversation.id
        mirroredConversation = conversation
        onTargetChanged?()
    }

    /// Writes the transcript into the local conversation and refreshes the session binding. The
    /// agent server holds the truth; this copy feeds recents, search, and offline reading.
    func persistMirror() async {
        do {
            try await conversationRepository.migrateLegacyAgentTargets()
        } catch {
            LogManager.error("Conversation agent target migration failed category=chat")
            return
        }
        // A chat opened with a session adopts the conversation bound to it, so a session has one
        // conversation however the chat was opened.
        if mirroredConversation == nil, let contextID = agentContextID ?? session?.id {
            await adoptBinding(forContext: contextID)
        }
        guard !Task.isCancelled else { return }
        // The session and the transcript are read before the first wait: a sign-out that lands
        // while the save is in flight must not write a binding without its session.
        let sessionID = session?.id
        let lastTaskID = taskID ?? settledTaskID
        let messages = mirroredMessages()
        guard await saveMirrorRecord(messages: messages) != nil else { return }
        await writeMirrorBinding(sessionID: sessionID, lastTaskID: lastTaskID)
        NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
        let currentID = conversationID
        Task {
            _ = try? await updateConversationMetadataUseCase.execute(
                conversationId: currentID,
                isAutomaticRun: true
            )
        }
    }

    /// The conversation a session adopts: the binding that names the context, preferring the one
    /// for the chat's own agent. Two agents can name the same context, and adopting the other
    /// agent's conversation would rewrite it onto this one.
    private func adoptBinding(forContext contextID: String) async {
        let bindings = (try? await conversationRepository.loadAgentBindings()) ?? []
        let localConversations = (try? await conversationRepository.loadLocal()) ?? []
        func namesContext(_ binding: ConversationAgentBinding) -> Bool {
            binding.contextID == contextID || binding.sessionID == contextID
        }
        guard let binding = bindings.first(where: { namesContext($0) && $0.agentID == agent.id })
            ?? bindings.first(where: namesContext),
              let conversation = localConversations.first(where: { $0.id == binding.conversationId }) else { return }
        mirroredConversation = conversation
        conversationID = conversation.id
        onTargetChanged?()
    }

    /// The conversation the transcript is written into: the adopted one when the chat holds it,
    /// otherwise a new conversation for the chat. A write the store refuses is written once more
    /// over what the store holds, because the server's transcript is where this copy comes from.
    /// Returns the conversation the store took, or nil when the write failed for good.
    private func saveMirrorRecord(messages: [ChatMessage]) async -> Conversation? {
        var record = mirroredConversation ?? Conversation(
            id: conversationID,
            title: derivedMirrorTitle(),
            modelId: a2aRepository == nil
                ? Conversation.kagentAgentModelID(for: agentID)
                : Conversation.agentModelID(for: agentID),
            messages: messages
        )
        applyMirror(to: &record, messages: messages)
        let saved: Conversation
        do {
            saved = try await conversationRepository.save(record, expectedBase: mirroredConversation)
            mirroredConversation = saved
        } catch {
            // Another writer changed the conversation since this chat's base, or the store refused
            // the write. What the store holds becomes the base and the transcript is written over
            // it once more. A conversation the store no longer holds is not brought back.
            LogManager.error("Kagent chat mirror persistence failed category=chat")
            let stored = try? await conversationRepository.loadLocal()
            guard !Task.isCancelled,
                  let current = stored?.first(where: { $0.id == conversationID }) else { return nil }
            mirroredConversation = current
            record = current
            applyMirror(to: &record, messages: messages)
            do {
                saved = try await conversationRepository.save(record, expectedBase: current)
            } catch {
                LogManager.error("Kagent chat mirror persistence retry failed category=chat")
                return nil
            }
        }
        mirroredConversation = saved
        // Only a conversation the store took is indexed: a refused write leaves Spotlight with
        // the item it had rather than one the store does not hold.
        SpotlightManager.index(saved)
        return saved
    }

    /// The binding that ties the conversation to the agent, its session, and the context the
    /// chat's turns run in. The card URL lets another device find this agent even while its
    /// store gave the agent a different id.
    private func writeMirrorBinding(sessionID: String?, lastTaskID: String?) async {
        let existingContextID = (try? await conversationRepository.loadAgentBindings())?
            .first { $0.conversationId == conversationID }?.contextID
        let contextID = agentContextID ?? existingContextID ?? sessionID
        let cardURL = A2AAgentStore.shared.listAgents().record(named: agent.id)?.cardURL
        do {
            try await conversationRepository.saveAgentBinding(
                ConversationAgentBinding(
                    conversationId: conversationID,
                    agentID: agentID,
                    sessionID: a2aRepository == nil ? sessionID : nil,
                    contextID: contextID,
                    lastTaskID: lastTaskID,
                    cardURL: cardURL
                )
            )
        } catch {
            LogManager.error("A2A chat binding persistence failed category=chat")
        }
    }

    /// A chat opened with a session adopts the conversation bound to it, so a session has one
    /// conversation however the chat was opened.
    private func adoptConversationBoundToSession() async {
        guard mirroredConversation == nil, let boundContextID = self.agentContextID ?? session?.id else { return }
        let bindings = (try? await conversationRepository.loadAgentBindings()) ?? []
        let localConversations = (try? await conversationRepository.loadLocal()) ?? []
        if let binding = bindings.first(where: { $0.contextID == boundContextID || $0.sessionID == boundContextID }),
           let conversation = localConversations.first(where: { $0.id == binding.conversationId }) {
            mirroredConversation = conversation
            conversationID = conversation.id
            onTargetChanged?()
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
    /// token usage, and the tool calls with their results. Message ids hash the block ids,
    /// so the same block maps to the same message across reloads, and a message keeps the time it
    /// was first written with, so writing the same transcript again leaves the conversation as it
    /// is.
    func mirroredMessages() -> [ChatMessage] {
        var messages: [ChatMessage] = []
        var reasoningByArtifactID: [String: String] = [:]
        let writtenTimes = Dictionary(
            (mirroredConversation?.messages ?? []).map { ($0.id, $0.timestamp) },
            uniquingKeysWith: { first, _ in first }
        )
        func timestamp(of id: UUID, sentAt: Date?) -> Date {
            sentAt ?? writtenTimes[id] ?? Date()
        }
        for block in blocks {
            switch block {
            case .userMessage(let id, let text, let sentAt):
                let messageID = KagentChatBlockView.uuid(for: id)
                messages.append(ChatMessage(
                    id: messageID,
                    role: .user,
                    content: text,
                    timestamp: timestamp(of: messageID, sentAt: sentAt)
                ))
            case .thought(let id, let text):
                let artifactID = id.hasSuffix("/thought") ? String(id.dropLast("/thought".count)) : id
                reasoningByArtifactID[artifactID] = text
            case .agentText(let id, let text, _, let sentAt, let usage):
                let messageID = KagentChatBlockView.uuid(for: id)
                messages.append(ChatMessage(
                    id: messageID,
                    role: .assistant,
                    content: text,
                    reasoningContent: reasoningByArtifactID[id],
                    timestamp: timestamp(of: messageID, sentAt: sentAt),
                    tokenUsage: usage
                ))
            case .tool(let row):
                messages.append(contentsOf: toolRowMessages(for: row, keepingTimes: writtenTimes))
            case .a2ui, .notice:
                // A surface is agent UI the server holds; the mirror keeps text and tool calls.
                break
            }
        }
        return messages
    }

    /// The messages one stored tool row writes: the call, and its result once it arrived.
    private func toolRowMessages(
        for row: KagentChatToolRow, keepingTimes writtenTimes: [UUID: Date]
    ) -> [ChatMessage] {
        let pairingKey = row.activity.pairingKey
        let callID = KagentChatBlockView.uuid(for: "\(row.id)/call")
        let resultID = KagentChatBlockView.uuid(for: row.id)
        func timestamp(of id: UUID, sentAt: Date?) -> Date {
            sentAt ?? writtenTimes[id] ?? Date()
        }
        return [
            ChatMessage(
                id: callID,
                role: .assistant,
                content: "",
                timestamp: timestamp(of: callID, sentAt: nil),
                toolCalls: [ToolCall(
                    id: pairingKey,
                    type: "function",
                    function: ToolCallFunction(name: row.activity.name, arguments: row.activity.arguments)
                )]
            ),
            ChatMessage(
                id: resultID,
                role: .tool,
                content: row.activity.response
                    ?? (row.endedWithoutResult ? KagentChatToolRow.endedWithoutResultText : ""),
                timestamp: timestamp(of: resultID, sentAt: nil),
                toolCallId: pairingKey,
                toolName: row.activity.name
            )
        ]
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

    /// Runs the manual starter-pool and metadata regeneration for this agent context.
    func regenerateCustomization() {
        guard !isRegeneratingCustomization else { return }
        isRegeneratingCustomization = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isRegeneratingCustomization = false }
            let id = self.conversationID
            if let updated = try? await self.updateConversationMetadataUseCase.execute(
                conversationId: id,
                isAutomaticRun: false
            ) {
                self.mirroredConversation = updated
                NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
            }
            if let replacements = try? await self.getConversationStartersUseCase.regenerate(
                context: .agent(id: self.agent.id)
            ) {
                if self.isEmpty {
                    self.conversationStarters = replacements
                }
            }
        }
    }
}

// MARK: - Private

private extension A2ATurnEngine {
    /// Puts the transcript and the agent into a record and leaves the rest as another writer may
    /// have changed it: the title stays unless it is empty, and the pin, the tags, and the folder
    /// do not move.
    func applyMirror(to record: inout Conversation, messages: [ChatMessage]) {
        let before = record
        record.modelId = a2aRepository == nil
            ? Conversation.kagentAgentModelID(for: agentID)
            : Conversation.agentModelID(for: agentID)
        record.messages = messages
        if record.title.isEmpty { record.title = derivedMirrorTitle() }
        // A reopen reads the server's transcript back over the local copy. When the server holds
        // nothing new, the conversation is left as it is: bumping the revision on every reopen
        // would let this device's copy win newest-wins sync over a richer one another device
        // holds. The message ids hash the block ids, so the same transcript reads back equal.
        if record != before {
            record.updatedAt = Date()
        }
    }
}
