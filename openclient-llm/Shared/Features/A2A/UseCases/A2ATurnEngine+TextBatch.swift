//
//  A2ATurnEngine+TextBatch.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - AgentTextBatch

/// The streamed text and thinking of a turn that no row shows yet.
struct AgentTextBatch {
    struct Update: Equatable {
        let blockID: String
        let isThought: Bool
        /// Whether `text` is all the row holds rather than what to add to it.
        var isWhole: Bool
        var text: String
    }

    // MARK: - Properties

    private(set) var updates: [Update] = []
    /// Shows what arrived meanwhile once the interval is over; `nil` when the next text can show at once.
    var flushTask: Task<Void, Never>?

    // MARK: - Updates

    /// Text for the row the last update was for joins that update, so a batch grows with its rows and not its events.
    mutating func add(_ update: Update) {
        guard let last = updates.last, last.blockID == update.blockID, last.isThought == update.isThought else {
            updates.append(update)
            return
        }
        if update.isWhole {
            updates[updates.count - 1] = update
        } else {
            updates[updates.count - 1].text += update.text
        }
    }

    mutating func take() -> [Update] {
        defer { updates = [] }
        return updates
    }
}

// MARK: - Streamed text

/// How streamed text reaches the rows. The first text shows at once, and what follows is shown together every
/// `textFlushInterval`. Whatever is not text shows at once and shows the waiting text first, so rows keep the order the
/// agent wrote them in, and so do a stop, a message that replaces the turn, and the end of the turn.
extension A2ATurnEngine {
    /// Takes the text one event of the stream brought. Its row's id is worked out now, because the task that scopes it
    /// is the one running when the event arrives.
    func enqueueText(_ event: AgentTurnEvent) {
        switch event {
        case .textAppended(let id, let text):
            textBatch.add(.init(blockID: scopedBlockID(id), isThought: isThoughtID(id), isWhole: false, text: text))
        case .textReplaced(let id, let text):
            textBatch.add(.init(blockID: scopedBlockID(id), isThought: isThoughtID(id), isWhole: true, text: text))
        case .thoughtAppended(let id, let text):
            textBatch.add(.init(blockID: scopedBlockID(id), isThought: true, isWhole: false, text: text))
        case .thoughtReplaced(let id, let text):
            textBatch.add(.init(blockID: scopedBlockID(id), isThought: true, isWhole: true, text: text))
        default:
            return
        }
        guard textBatch.flushTask == nil else { return }
        flushText()
        scheduleTextFlush()
    }

    /// Shows the text that waits, now. The interval under way goes on, so text that follows still waits for its end.
    func flushText() {
        for update in textBatch.take() { show(update) }
    }

    /// Shows the text that waits because no more of it comes: the turn is over.
    func endTextBatch() {
        flushText()
        textBatch.flushTask?.cancel()
        textBatch.flushTask = nil
    }

    /// Forgets the text that waits, for a transcript that replaces the rows it belongs to.
    func dropTextBatch() {
        textBatch.flushTask?.cancel()
        textBatch = AgentTextBatch()
    }

    // MARK: - Private

    private func scheduleTextFlush() {
        let interval = textFlushInterval
        textBatch.flushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: interval)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.textBatch.flushTask = nil
            guard !self.textBatch.updates.isEmpty else { return }
            self.flushText()
            self.scheduleTextFlush()
        }
    }

    private func show(_ update: AgentTextBatch.Update) {
        if growLiveReply(with: update) { return }
        guard !update.isWhole, let index = blocks.lastIndex(where: { $0.id == update.blockID }) else {
            return replaceText(of: update.blockID, isThought: update.isThought, with: update.text)
        }
        switch blocks[index] {
        case .thought where update.isThought, .agentText where !update.isThought && streamingBlockID == update.blockID:
            blocks[index].appendText(update.text)
        case .agentText(_, let existing, _, _, _) where !update.isThought:
            // A row that was done writing goes on, which makes it the one that streams again.
            replaceText(of: update.blockID, isThought: false, with: existing + update.text)
        default:
            replaceText(of: update.blockID, isThought: update.isThought, with: update.text)
        }
    }

    private func replaceText(of blockID: String, isThought: Bool, with text: String) {
        if isThought {
            setThought(id: blockID, text: text)
        } else {
            setAgentText(id: blockID, text: text)
        }
    }

    /// Whether a stream id names an artifact's thinking rather than its text. The kind is read
    /// from the id's end, which says the same whether a task scoped it or not.
    private func isThoughtID(_ id: String) -> Bool {
        if case .thought = AgentTranscriptID(bare: id)?.kind { return true }
        return false
    }
}
