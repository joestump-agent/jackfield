//
//  ChatViewModel+StreamingUpdates.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 20/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

enum StreamingTextUpdate {
    case token(String)
    case reasoning(String)
}

struct StreamingUpdateBuffer {
    var assistantMessageId: UUID?
    var updates: [StreamingTextUpdate] = []
    var flushTask: Task<Void, Never>?
}

// MARK: - Streaming UI updates

extension ChatViewModel {
    @discardableResult
    func enqueueStreamingTextUpdate(_ update: StreamingTextUpdate, assistantMessageId: UUID) -> Bool {
        guard isActiveStream(assistantMessageId) else { return false }
        switch update {
        case .token(let text), .reasoning(let text):
            guard !text.isEmpty else { return false }
        }
        if streamingUpdateBuffer.assistantMessageId != assistantMessageId {
            resetStreamingTextUpdates()
            streamingUpdateBuffer.assistantMessageId = assistantMessageId
        }

        guard streamingUpdateBuffer.flushTask != nil else {
            applyStreamingTextUpdates([update], assistantMessageId: assistantMessageId)
            scheduleStreamingTextFlush(for: assistantMessageId)
            return true
        }
        streamingUpdateBuffer.updates.append(update)
        return false
    }

    @discardableResult
    func flushStreamingTextUpdates(for assistantMessageId: UUID) -> Bool {
        let updates = takeStreamingTextUpdates(for: assistantMessageId)
        guard !updates.isEmpty else { return false }
        applyStreamingTextUpdates(updates, assistantMessageId: assistantMessageId)
        return true
    }

    func takeStreamingTextUpdates(for assistantMessageId: UUID) -> [StreamingTextUpdate] {
        guard streamingUpdateBuffer.assistantMessageId == assistantMessageId else { return [] }
        streamingUpdateBuffer.flushTask?.cancel()
        streamingUpdateBuffer.flushTask = nil
        let updates = streamingUpdateBuffer.updates
        streamingUpdateBuffer.updates = []
        return updates
    }

    func resetStreamingTextUpdates() {
        streamingUpdateBuffer.flushTask?.cancel()
        streamingUpdateBuffer = StreamingUpdateBuffer()
    }

    func applyStreamingTextUpdates(
        _ updates: [StreamingTextUpdate],
        assistantMessageId: UUID
    ) {
        guard !updates.isEmpty, case .loaded(var loadedState) = storedState,
              let index = loadedState.messages.lastIndex(where: { $0.id == assistantMessageId }) else { return }
        let span = PerformanceSignpost.start(.streamFlush)
        defer {
            span.end()
            PerformanceSignpost.end(.firstToken)
        }
        // Leaves `loadedState` the only owner of the messages, so that text is added to one in place.
        storedState = .loading
        let hadReasoning = !(loadedState.messages[index].reasoningContent ?? "").isEmpty
        applyStreamingTextUpdates(updates, to: &loadedState.messages[index])
        loadedState.streamingRevision += 1
        let hasReasoning = !(loadedState.messages[index].reasoningContent ?? "").isEmpty

        // The first thinking changes how the transcript lays the reply out, so it is announced like any other change.
        guard liveReply.itemID == assistantMessageId.uuidString, hadReasoning == hasReasoning else {
            state = .loaded(loadedState)
            return
        }
        storedState = .loaded(loadedState)
        liveReply.append(updates)
    }

    /// Brings what the screen draws up to date with the settled state.
    func settlePresentation() {
        presentation.update(from: storedState, activeID: activeAssistantMessageId)
        liveReply.settle(on: storedState)
    }

    func applyStreamingTextUpdates(_ updates: [StreamingTextUpdate], to message: inout ChatMessage) {
        for update in updates {
            switch update {
            case .token(let text):
                message.content += text
            case .reasoning(let text):
                message.reasoningContent = (message.reasoningContent ?? "") + text
            }
        }
    }
}

// MARK: - Private

private extension ChatViewModel {
    func scheduleStreamingTextFlush(for assistantMessageId: UUID) {
        streamingUpdateBuffer.flushTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let self,
                  self.streamingUpdateBuffer.assistantMessageId == assistantMessageId else { return }
            self.streamingUpdateBuffer.flushTask = nil
            let updates = self.streamingUpdateBuffer.updates
            self.streamingUpdateBuffer.updates = []
            guard !updates.isEmpty else { return }
            self.applyStreamingTextUpdates(updates, assistantMessageId: assistantMessageId)
            self.scheduleStreamingTextFlush(for: assistantMessageId)
        }
    }
}
