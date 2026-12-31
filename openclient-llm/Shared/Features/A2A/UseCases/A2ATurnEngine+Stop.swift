//
//  A2ATurnEngine+Stop.swift
//  openclient-llm
//
//  Created by Joe Stump on 28/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// How a chat stops an agent's run. Closing the stream leaves the run going, and an agent refuses
/// a context's next message while a run of it is still working, so a stop is over only once the
/// server has answered it: the message sent after one waits for that answer.
extension A2ATurnEngine {
    // MARK: - Stopping

    func stopTurn() {
        guard isTurnActive else {
            // Nothing streams, but a turn that waits for an answer is still the server's to stop.
            stopWaitingForAnswer()
            return
        }
        flushText()
        let isStopping = isCancelRequested
        phase = .cancelling
        isCancelRequested = true
        // The stream is already closed and its turn is about to end.
        if isStopping, turnTask == nil { return }
        guard taskID == nil, !isSendHeld, !isStopping else {
            closeStoppedTurn()
            return
        }
        // The message is out and no frame has named its task: closing the stream now would leave
        // a run nobody can stop. The turn is followed until one does, for a bounded while, and a
        // second Stop closes it at once.
        let generation = turnGeneration
        let wait = stopNamingWait
        Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, self.turnGeneration == generation, self.isCancelRequested,
                  self.turnTask != nil else { return }
            self.closeStoppedTurn()
        }
    }

    /// Sends the stop that waited for a frame to name the turn's task.
    func stopRunOnceNamed() {
        guard isCancelRequested, taskID != nil, turnTask != nil else { return }
        closeStoppedTurn()
    }

    /// Stops a run on the server.
    /// - parameter endingTurn: The turn whose stream was just closed, when one was open.
    func stopRun(_ taskID: String, after endingTurn: Task<Void, Never>? = nil) {
        let generation = turnGeneration
        stopTask = Task { [weak self] in
            do {
                // The cancelled turn cleans itself up when it resumes, and on a busy main actor
                // that resumption can land after a fast cancel answer. Waiting for it keeps the
                // turn's Stopped notice in place before a completed run's transcript loads over it.
                await endingTurn?.value
                guard let self else { return }
                let state = A2ATask.agentTurnState(
                    from: try await self.a2aRepository.cancelTask(id: taskID).status.state
                )
                // The run finished before the stop reached it: the server holds the whole reply,
                // and what the closed stream left here is only its beginning.
                guard state == .completed, self.turnGeneration == generation else { return }
                self.loadTranscript()
            } catch A2AError.taskNotFound, A2AError.taskNotCancelable {
                // The run had already ended: there is nothing left to stop.
            } catch {
                self?.warnRunMayContinue(for: generation)
            }
        }
    }

    // MARK: - Sending after a stop

    /// Holds a message until the server has answered the stop before it, and until a refresh of
    /// the transcript has ended. Each is bounded by its request's own timeout, and one that failed
    /// holds nothing back: the send is then refused and retried as any other.
    /// - throws: `CancellationError` when the turn ended during the wait, so nothing is sent.
    func waitForStoppedRun() async throws {
        if let stopTask {
            await Self.awaitUnlessCancelled(stopTask)
            // Another stop may have replaced it during the wait, and that one is still to be
            // waited for. A finished one that stays would be awaited again by every later send.
            if self.stopTask == stopTask { self.stopTask = nil }
        }
        await waitForRefresh()
        try Task.checkCancellation()
        isSendHeld = false
    }

    /// Waits for a task to end, or for the caller to be cancelled. Awaiting the task itself would
    /// not end when the turn is stopped; the stream does.
    static func awaitUnlessCancelled(_ task: Task<Void, Never>) async {
        let (ended, continuation) = AsyncStream<Void>.makeStream()
        Task {
            await task.value
            continuation.finish()
        }
        for await _ in ended {}
    }

    // MARK: - Private

    /// Closes the stream of a turn the user stopped, and stops its run when a frame named it.
    private func closeStoppedTurn() {
        let isHeld = isSendHeld
        let generation = turnGeneration
        // Close the stream now so the user is never left waiting on a run that keeps going.
        activeTurn?.cancel()
        let endingTurn = turnTask
        turnTask?.cancel()
        turnTask = nil
        if let taskID {
            stopRun(taskID, after: endingTurn)
        } else if !isHeld {
            // The server may have taken the message without ever saying so.
            Task { [weak self] in
                await endingTurn?.value
                self?.warnRunMayContinue(for: generation)
            }
        }
    }

    private func warnRunMayContinue(for generation: Int) {
        guard turnGeneration == generation else { return }
        appendFailure(String(localized: "The agent may still be running on the server."))
    }
}
