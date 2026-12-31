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
        guard agentContextID == nil, session == nil, !contextID.isEmpty else { return }
        agentContextID = contextID
        session = A2AContextSummary(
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
        let lastTaskID = taskID ?? settledTaskID
        flushText()
        let messages = mirroredMessages()
        // Opening a chat reads its transcript back and lands here. When the server holds nothing
        // new there is nothing to write, and nobody to tell.
        if await mirrorHolds(messages, lastTaskID: lastTaskID) { return }
        guard !Task.isCancelled else { return }
        guard await saveMirrorRecord(messages: messages) != nil else { return }
        await writeMirrorBinding(lastTaskID: lastTaskID)
        let currentID = conversationID
        NotificationCenter.default.postConversationDidUpdate(currentID)
        Task {
            _ = try? await updateConversationMetadataUseCase.execute(
                conversationId: currentID,
                isAutomaticRun: true
            )
        }
    }

    /// Whether the local conversation and its binding already say what a write would put there.
    /// The conversation is compared first: only an unchanged one reads the stored bindings.
    private func mirrorHolds(_ messages: [ChatMessage], lastTaskID: String?) async -> Bool {
        guard let mirroredConversation else { return false }
        var record = mirroredConversation
        applyMirror(to: &record, messages: messages)
        guard record == mirroredConversation else { return false }
        let stored = (try? await conversationRepository.loadAgentBindings())?
            .first { $0.conversationId == conversationID }
        guard let stored else { return false }
        return stored.names(sameTargetAs: mirrorBinding(replacing: stored, lastTaskID: lastTaskID))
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
            modelId: Conversation.agentModelID(for: agentID),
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
            LogManager.error("Agent chat mirror persistence failed category=chat")
            let stored = try? await conversationRepository.loadLocal()
            guard !Task.isCancelled,
                  let current = stored?.first(where: { $0.id == conversationID }) else { return nil }
            mirroredConversation = current
            record = current
            applyMirror(to: &record, messages: messages)
            do {
                saved = try await conversationRepository.save(record, expectedBase: current)
            } catch {
                LogManager.error("Agent chat mirror persistence retry failed category=chat")
                return nil
            }
        }
        mirroredConversation = saved
        // Only a conversation the store took is indexed: a refused write leaves Spotlight with
        // the item it had rather than one the store does not hold.
        SpotlightManager.index(saved)
        return saved
    }

    /// The binding that ties the conversation to the agent and the context the chat's turns
    /// run in. It names no session: an A2A context is the session. The card URL lets another
    /// device find this agent even while its store gave the agent a different id.
    private func writeMirrorBinding(lastTaskID: String?) async {
        let stored = (try? await conversationRepository.loadAgentBindings())?
            .first { $0.conversationId == conversationID }
        do {
            try await conversationRepository.saveAgentBinding(
                mirrorBinding(replacing: stored, lastTaskID: lastTaskID)
            )
        } catch {
            LogManager.error("A2A chat binding persistence failed category=chat")
        }
    }

    /// The binding a write puts in place of the stored one. A chat that reopened ran no turn and
    /// knows no task, so it keeps the task the stored binding names for the same context.
    private func mirrorBinding(
        replacing stored: ConversationAgentBinding?, lastTaskID: String?
    ) -> ConversationAgentBinding {
        let contextID = agentContextID ?? stored?.contextID ?? session?.id
        let storedTaskID = stored?.contextID == contextID ? stored?.lastTaskID : nil
        return ConversationAgentBinding(
            conversationId: conversationID,
            agentID: agentID,
            sessionID: nil,
            contextID: contextID,
            lastTaskID: lastTaskID ?? storedTaskID,
            cardURL: A2AAgentStore.shared.listAgents().record(named: agent.id)?.cardURL
        )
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

    /// The `ChatMessage` UUID of an agent transcript id: the one the mirrored conversation
    /// already holds for it, otherwise a fresh one the chat remembers, so the same row is the
    /// same message across writes and reloads and in the rows the views build for it. No id the
    /// agent server gave is hashed into a UUID.
    func chatMessageID(forAgentTranscriptID id: String) -> UUID {
        if let persisted = savedMessageID(forAgentTranscriptID: id) { return persisted }
        if let remembered = agentMessageIDs[id] { return remembered }
        let created = UUID()
        agentMessageIDs[id] = created
        return created
    }

    /// The UUID the mirrored conversation holds for a transcript id. A transcript asks once per row, so the ids are
    /// read out of the conversation once and not searched for each row.
    private func savedMessageID(forAgentTranscriptID id: String) -> UUID? {
        let messages = mirroredConversation?.messages ?? []
        if savedMessageIDs == nil {
            savedMessageIDs = Dictionary(
                messages.compactMap { message in message.agentSourceID.map { ($0, message.id) } },
                uniquingKeysWith: { first, _ in first }
            )
        }
        return savedMessageIDs?[id]
    }

    /// The `UserQuestion` identity of one question of a request, which the question sheet keeps
    /// state by. It is remembered the way a message's is, and is never a persisted message.
    func questionMessageID(for requestID: String, index: Int) -> UUID {
        let key = "question/\(requestID)/\(index)"
        if let remembered = agentMessageIDs[key] { return remembered }
        let created = UUID()
        agentMessageIDs[key] = created
        return created
    }

    /// The transcript as `ChatMessage`s: the user's text, the replies with their reasoning and
    /// token usage, and the tool calls with their results. A message carries the agent transcript
    /// id it was written from in `agentSourceID` and the UUID the mirrored conversation first
    /// wrote it with, so the same block maps to the same message across reloads, and it keeps the
    /// time it was first written with, so writing the same transcript again leaves the
    /// conversation as it is.
    func mirroredMessages() -> [ChatMessage] {
        var messages: [ChatMessage] = []
        var reasoningByArtifactID: [String: String] = [:]
        let writtenTimes = mirrorWrittenTimes()
        func timestamp(of sourceID: String, sentAt: Date?) -> Date {
            guard let written = writtenTimes[sourceID] else { return sentAt ?? Date() }
            guard let sentAt else { return written }
            // The store keeps milliseconds, so a time read back can differ from the server's own
            // in the last digits. That is the same time, not a change to write.
            return abs(sentAt.timeIntervalSince(written)) < Self.storedTimePrecision ? written : sentAt
        }
        for block in blocks {
            switch block {
            case .userMessage(let id, let text, let sentAt):
                messages.append(ChatMessage(
                    id: chatMessageID(forAgentTranscriptID: id),
                    role: .user,
                    content: text,
                    timestamp: timestamp(of: id, sentAt: sentAt),
                    agentSourceID: id
                ))
            case .thought(let id, let text):
                if let artifactID = AgentTranscriptID(bare: id)?.artifactID {
                    reasoningByArtifactID[artifactID] = text
                }
            case .agentText(let id, let text, _, let sentAt, let usage):
                let artifactID = AgentTranscriptID(bare: id)?.artifactID ?? id
                messages.append(ChatMessage(
                    id: chatMessageID(forAgentTranscriptID: id),
                    role: .assistant,
                    content: text,
                    reasoningContent: reasoningByArtifactID[artifactID],
                    timestamp: timestamp(of: id, sentAt: sentAt),
                    tokenUsage: usage,
                    agentSourceID: id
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

    /// The messages one stored tool row writes: the call, and its result once it arrived. Both
    /// carry the row's transcript id: the result as it is, and the call with the suffix
    /// `AgentChatToolRow.callSourceIDSuffix`, which no transcript id ends in.
    private func toolRowMessages(
        for row: AgentChatToolRow, keepingTimes writtenTimes: [String: Date]
    ) -> [ChatMessage] {
        let pairingKey = row.activity.pairingKey
        let callSourceID = row.callSourceID
        let resultSourceID = row.id
        func timestamp(of sourceID: String) -> Date {
            writtenTimes[sourceID] ?? Date()
        }
        return [
            ChatMessage(
                id: chatMessageID(forAgentTranscriptID: callSourceID),
                role: .assistant,
                content: "",
                timestamp: timestamp(of: callSourceID),
                toolCalls: [ToolCall(
                    id: pairingKey,
                    type: "function",
                    function: ToolCallFunction(name: row.activity.name, arguments: row.activity.arguments)
                )],
                agentSourceID: callSourceID
            ),
            ChatMessage(
                id: chatMessageID(forAgentTranscriptID: resultSourceID),
                role: .tool,
                content: row.activity.response
                    ?? (row.endedWithoutResult ? AgentChatToolRow.endedWithoutResultText : ""),
                timestamp: timestamp(of: resultSourceID),
                toolCallId: pairingKey,
                toolName: row.activity.name,
                agentSourceID: resultSourceID
            )
        ]
    }

    /// When each row of the mirrored conversation was first written, by the agent transcript id
    /// it was written from. A message written before the field existed is kept by its UUID, so
    /// its time is not lost while it stays in the conversation.
    func mirrorWrittenTimes() -> [String: Date] {
        Dictionary(
            (mirroredConversation?.messages ?? []).map { ($0.agentSourceID ?? $0.id.uuidString, $0.timestamp) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Rebuilds the visible rows from the local mirror for a chat that opens before the server
    /// answers: the rows an offline chat reads, and the rows a failed load leaves behind. A
    /// transcript the server holds replaces them when a load succeeds. A message written from an
    /// agent transcript id seeds its row under that id, so the server's load replaces the row one
    /// for one; one written before the field existed seeds under the message's UUID.
    func seedBlocksFromMirror() {
        guard blocks.isEmpty, let messages = mirroredConversation?.messages, !messages.isEmpty else { return }
        var seeded: [AgentChatBlock] = []
        // Consecutive tool calls of one response share a round; a user message or the reply that
        // ends the turn starts the next.
        var roundArtifactID: String?
        var roundIndex = 0
        var awaitingResultIndex: Int?
        for message in messages {
            let sourceID = message.agentSourceID
            switch message.role {
            case .user:
                roundArtifactID = nil
                awaitingResultIndex = nil
                seeded.append(.userMessage(
                    id: sourceID ?? message.id.uuidString, text: message.content, sentAt: message.timestamp
                ))
            case .assistant:
                if let reasoning = message.reasoningContent?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !reasoning.isEmpty {
                    let thoughtID = sourceID.flatMap(AgentTranscriptID.thought(of:))
                        ?? "\(message.id.uuidString)/thought"
                    seeded.append(.thought(id: thoughtID, text: reasoning))
                }
                if let toolCall = message.toolCalls?.first {
                    let row = seededToolRow(
                        for: message, call: toolCall, roundArtifactID: roundArtifactID, roundIndex: roundIndex
                    )
                    roundArtifactID = row.artifactID
                    roundIndex += 1
                    seeded.append(.tool(row))
                    awaitingResultIndex = seeded.count - 1
                } else {
                    roundArtifactID = nil
                    awaitingResultIndex = nil
                    seeded.append(.agentText(
                        id: sourceID ?? message.id.uuidString, text: message.content, isStreaming: false,
                        sentAt: message.timestamp, usage: message.tokenUsage
                    ))
                }
            case .tool:
                guard let index = awaitingResultIndex, case .tool(var row) = seeded[index] else { continue }
                row.activity.response = message.content
                row.resultID = sourceID ?? message.id.uuidString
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

    /// The tool row a mirrored call message seeds. A message written from an agent transcript id
    /// seeds the row it names; one written before the field existed seeds a row under the round's
    /// artifact and its place in it.
    private func seededToolRow(
        for message: ChatMessage, call: ToolCall, roundArtifactID: String?, roundIndex: Int
    ) -> AgentChatToolRow {
        let rowID = message.agentSourceID.flatMap(AgentChatToolRow.rowID(ofCallSourceID:))
            ?? "\(roundArtifactID ?? "seeded/\(message.id.uuidString)")/\(roundIndex + 1)"
        return AgentChatToolRow(
            id: rowID,
            activity: AgentToolActivity(
                id: rowID, callID: call.id, name: call.function.name,
                arguments: call.function.arguments, response: nil, usage: nil
            )
        )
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
                NotificationCenter.default.postConversationDidUpdate(updated.id)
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
    /// The step the conversation store writes times in.
    static let storedTimePrecision: TimeInterval = 0.001

    /// Puts the transcript and the agent into a record and leaves the rest as another writer may
    /// have changed it: the title stays unless it is empty, and the pin, the tags, and the folder
    /// do not move.
    func applyMirror(to record: inout Conversation, messages: [ChatMessage]) {
        let before = record
        record.modelId = Conversation.agentModelID(for: agentID)
        record.messages = messages
        if record.title.isEmpty { record.title = derivedMirrorTitle() }
        // A reopen reads the server's transcript back over the local copy. When the server holds
        // nothing new, the conversation is left as it is: bumping the revision on every reopen
        // would let this device's copy win newest-wins sync over a richer one another device
        // holds. A row keeps the message UUID it was first written with, so the same transcript
        // reads back equal.
        if record != before {
            record.updatedAt = Date()
        }
    }
}

private extension ConversationAgentBinding {
    /// Whether two bindings tie the conversation to the same place, whenever each was written.
    func names(sameTargetAs other: ConversationAgentBinding) -> Bool {
        ConversationAgentBinding(
            conversationId: other.conversationId, agentID: other.agentID, sessionID: other.sessionID,
            contextID: other.contextID, lastTaskID: other.lastTaskID, cardURL: other.cardURL,
            signInID: other.signInID, updatedAt: updatedAt
        ) == self
    }
}
