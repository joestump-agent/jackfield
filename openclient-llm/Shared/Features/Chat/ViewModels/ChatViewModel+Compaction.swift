//
//  ChatViewModel+Compaction.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 26/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct PendingPreflightCompaction {
    let assistantMessageId: UUID
    let previousSummary: String?
    let previousCursorMessageId: UUID?
    let attemptedSummary: String
    let attemptedCursorMessageId: UUID
}

// MARK: - Compaction

extension ChatViewModel {
    func rollbackPendingPreflightCompaction(for assistantMessageId: UUID) {
        guard let pending = pendingPreflightCompaction,
              pending.assistantMessageId == assistantMessageId else { return }
        rollbackPreflightCompaction(pending)
    }
}

// MARK: - Private

extension ChatViewModel {
    func persistPreflightCompaction(
        _ compacted: CompactedConversation,
        expectedSummary: String?,
        expectedCursorMessageId: UUID?,
        sendContext: SendMessageContext
    ) async throws {
        guard case .loaded(var currentState) = state,
              isActiveStream(sendContext.assistantId),
              currentState.selectedModel?.id == sendContext.modelId,
              currentState.modelConfiguration == sendContext.conversationConfiguration,
              currentState.conversation?.contextSummary == expectedSummary,
              currentState.conversation?.contextSummaryCursorMessageId == expectedCursorMessageId,
              hasSameRequestMessages(currentState.messages, as: sendContext) else {
            throw CancellationError()
        }
        let pending = PendingPreflightCompaction(
            assistantMessageId: sendContext.assistantId,
            previousSummary: expectedSummary,
            previousCursorMessageId: expectedCursorMessageId,
            attemptedSummary: compacted.summary,
            attemptedCursorMessageId: compacted.cursorMessageId
        )
        currentState.conversation?.contextSummary = compacted.summary
        currentState.conversation?.contextSummaryCursorMessageId = compacted.cursorMessageId
        refreshContextUsage(in: &currentState)
        state = .loaded(currentState)
        // The local checkpoint rolls back both the summary and the turn if the engine rejects the prompt.
        pendingPreflightCompaction = pending
        let didPersist = await persistConversation()
        if !didPersist {
            rollbackPreflightCompaction(pending)
            try Task.checkCancellation()
            throw ChatContextError.automaticCompactionFailed
        }
        clearPendingPreflightCompaction(pending)
        try Task.checkCancellation()
        guard case .loaded(let persistedState) = state,
              isActiveStream(sendContext.assistantId),
              persistedState.selectedModel?.id == sendContext.modelId,
              persistedState.modelConfiguration == sendContext.conversationConfiguration,
              persistedState.conversation?.contextSummary == compacted.summary,
              persistedState.conversation?.contextSummaryCursorMessageId == compacted.cursorMessageId,
              hasSameRequestMessages(persistedState.messages, as: sendContext) else {
            throw CancellationError()
        }
    }

    func rollbackPreflightCompaction(_ pending: PendingPreflightCompaction) {
        guard case .loaded(var currentState) = state,
              currentState.conversation?.contextSummary == pending.attemptedSummary,
              currentState.conversation?.contextSummaryCursorMessageId == pending.attemptedCursorMessageId else {
            clearPendingPreflightCompaction(pending)
            return
        }
        currentState.conversation?.contextSummary = pending.previousSummary
        currentState.conversation?.contextSummaryCursorMessageId = pending.previousCursorMessageId
        refreshContextUsage(in: &currentState)
        state = .loaded(currentState)
        clearPendingPreflightCompaction(pending)
    }

    func clearPendingPreflightCompaction(_ pending: PendingPreflightCompaction) {
        guard pendingPreflightCompaction?.assistantMessageId == pending.assistantMessageId,
              pendingPreflightCompaction?.attemptedCursorMessageId == pending.attemptedCursorMessageId else { return }
        pendingPreflightCompaction = nil
    }

    func hasSameRequestMessages(_ messages: [ChatMessage], as sendContext: SendMessageContext) -> Bool {
        // Compare original history, not the model-only attachment projection used for requests and compaction.
        messages.filter { $0.id != sendContext.assistantId }.elementsEqual(sendContext.messages) {
            $0.id == $1.id && $0.hasSameRequestContent(as: $1)
        }
    }
}
