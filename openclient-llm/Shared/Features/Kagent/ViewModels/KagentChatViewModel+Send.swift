//
//  KagentChatViewModel+Send.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// How a chat recovers from a kagent send the server refused to take. kagent declines a message
/// while the session is still dispatching the previous one or held by a lifecycle operation, and
/// both refusals say it may be asked again, so the chat sends the same message under the same id
/// for as long as the bound of waits lasts: kagent accepts a message that opens a task once, and
/// the id is what makes a late-landing attempt and the row already shown one turn. A send that
/// never lands goes back to the composer, and the transcript gives up the row it showed for it,
/// because the server said it took nothing.
extension KagentChatViewModel {
    /// The bound on the pauses a refused send may cost before the chat gives up on it. kagent
    /// waits ten seconds itself before refusing a busy session, so it spans a few settle periods.
    static let maximumSendRetryWindow: TimeInterval = 60
    /// The pause a refused send starts with when the server asked for none. Each later refusal
    /// waits at least as long again.
    static let sendRetryBaseDelay: TimeInterval = 1
    /// The longest pause between two attempts, however much the backoff or the server's ask grew.
    static let maximumSendRetryDelay: TimeInterval = 8

    /// A message a send refused, named by the id every attempt sends it under.
    struct PendingSend: Equatable {
        /// The message exactly as the user typed it, for the composer.
        let draft: String
        /// The message as it was sent: the draft without its surrounding whitespace.
        let text: String
        /// The A2A id every attempt sends the message under, which is also what its row shows by.
        let messageID: String
        /// How many refusals the send has met so far.
        var attempts = 0
        /// The pause before the attempt that last failed.
        var delay = KagentChatViewModel.sendRetryBaseDelay
        /// The pauses spent on the send so far, which decide when the retries stop.
        var waited: TimeInterval = 0

        /// The pause before the next attempt: what the server asked for on the first refusal,
        /// then at least as long again, up to the longest pause however long each ask is.
        func nextDelay(after hint: TimeInterval?) -> TimeInterval {
            guard attempts > 0 else {
                return hint.flatMap { $0 > 0 ? min($0, KagentChatViewModel.maximumSendRetryDelay) : nil }
                    ?? KagentChatViewModel.sendRetryBaseDelay
            }
            return min(max(delay * 2, hint ?? 0), KagentChatViewModel.maximumSendRetryDelay)
        }
    }

    /// What the end of a turn does after a refused send had its say.
    enum SendRefusalOutcome: Equatable {
        /// The refusal belonged to a pending send, which took the turn over.
        case retried
        /// The turn ends as usual, with this failure or none.
        case ends(KagentError?)
    }

    // MARK: - Refusals

    /// Hands a refused send to its retry, and reads a refusal no pending send claims as the failed
    /// precondition it was before refusals were read: a2a-go answers an attach to a run that
    /// already ended with the same detail, and that run took its message long ago, so no notice
    /// may say the message went unsent.
    func settleSendRefusal(_ failure: KagentError?, wasCancelled: Bool) -> SendRefusalOutcome {
        guard !wasCancelled, case .sendNotAccepted(let retryAfter)? = failure, let failure else {
            return .ends(failure)
        }
        return handleSendRefusal(retryAfter: retryAfter, failingWith: failure) ? .retried : .ends(.failedPrecondition)
    }

    /// Takes over a send the server refused: asks again once the pause is over while the bound
    /// lasts, and hands the message back to the composer when it does not. A session that is not
    /// ready is retried too, on the base pause: its operation usually ends within seconds, and
    /// the refusal itself says the session may take the message later.
    /// - returns: Whether the refusal belongs to a retried send, which the plain end of a turn
    ///   must then not report again.
    func handleSendRefusal(retryAfter: TimeInterval?, failingWith failure: KagentError) -> Bool {
        guard let send = sendRetry, send.messageID == turnMessageID else { return false }
        let delay = send.nextDelay(after: retryAfter)
        guard let sessionID = session?.id, send.waited + delay <= Self.maximumSendRetryWindow else {
            giveUpSend(send, failingWith: failure)
            return true
        }
        var retrying = send
        retrying.attempts += 1
        retrying.delay = delay
        retrying.waited += delay
        sendRetry = retrying
        retrySend(retrying, after: delay, in: sessionID)
        return true
    }

    // MARK: - Waiting

    /// The wait between two attempts: a suspension, so the main actor never sleeps, and one a
    /// cancelled wait ends at once for the turn to settle.
    static func awaitSendRetry(seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    // MARK: - Turn teardown

    /// Ends the turn in progress: its stream and task are let go, its rows stop streaming, and
    /// the chat returns to idle. The send retry gives up through it as much as any turn does.
    func clearTurn(succeeded: Bool) {
        // A turn can leave several text rows behind, and none of them is still being written.
        for index in blocks.indices {
            if case .agentText(let id, let text, true, let sentAt, let usage) = blocks[index] {
                blocks[index] = .agentText(id: id, text: text, isStreaming: false, sentAt: sentAt, usage: usage)
            }
        }
        attachTurnUsage()
        streamingBlockID = nil
        activeTurn = nil
        turnTask = nil
        stopStreamWatchdog()
        turnBeganAt = nil
        taskID = nil
        turnMessageID = nil
        sendRetry = nil
        phase = .idle
        rebuildsReplyOnFirstEvent = false
        backgroundUseCase.end(success: succeeded)
    }

    // MARK: - Private

    /// Sends the refused message again once the pause is over, under the same id and beside the
    /// same row: the refusal named no task, so the chat has nothing to re-attach to and asking
    /// again is what a turn still is. The turn keeps its generation, and the user's row stays
    /// because the message may still land under it.
    private func retrySend(_ send: PendingSend, after delay: TimeInterval, in sessionID: String) {
        turnFailure = nil
        turnOutcome = nil
        turnUsage = nil
        taskID = nil
        phase = .sending
        let generation = turnGeneration
        let repository = repository
        let agentID = agent.id
        turnTask = Task { [weak self] in
            guard let self else { return }
            await self.sendRetryWait(delay)
            guard self.turnGeneration == generation, self.sendRetry?.messageID == send.messageID else { return }
            if Task.isCancelled {
                // Stopped during the pause: the turn ends as a send stopped before the server
                // took it does, notice and all.
                self.turnDidEnd(for: generation, failingWith: CancellationError())
                return
            }
            do {
                let turn = try await repository.streamTurn(
                    sessionID: sessionID, agentID: agentID, text: send.text, messageID: send.messageID
                )
                guard self.turnGeneration == generation else {
                    turn.cancel()
                    return
                }
                await self.follow(turn, for: generation)
            } catch {
                self.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// Hands a message the server never took back where it came from: the row shown for it goes,
    /// the composer gets the draft again, and a notice says why the send did not land.
    private func giveUpSend(_ send: PendingSend, failingWith failure: KagentError) {
        clearTurn(succeeded: false)
        blocks.removeAll { $0.id == send.messageID }
        draft = send.draft
        appendFailure(failure.localizedDescription)
    }
}
