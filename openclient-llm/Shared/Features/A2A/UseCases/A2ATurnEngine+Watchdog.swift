//
//  A2ATurnEngine+Watchdog.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Watching a turn's stream for silence. A2A agents send no heartbeat and the stream's own idle
/// timeout is an hour, so a connection dropped silently, by a proxy's idle timeout or a NAT
/// rebinding say, would otherwise leave the chat waiting that hour while the agent goes on
/// working. While a turn streams in the foreground and its stream delivers no event for
/// `streamSilenceInterval`, one cheap ask of the session's tasks checks whether it holds a task
/// status newer than what the stream delivered. It does: the stream closed without saying so,
/// the chat attaches to the task again, and the subscription's snapshot rebuilds the reply. It
/// does not: a long tool call among them, the stream is kept. A chat left in the background is the
/// returning scene's job, not this watch's.
extension A2ATurnEngine {
    // MARK: - The watch

    /// Starts watching the stream of a turn that just began streaming, replacing any watch still
    /// held. The watch counts frames from here on, so a stream's slow start is not mistaken for
    /// silence from the turn's beginning.
    func startStreamWatchdog(for generation: Int) {
        streamWatchdogTask?.cancel()
        streamFrameCount = 0
        streamStatusAt = nil
        let interval = streamSilenceInterval
        streamWatchdogTask = Task { [weak self] in
            var checkedFrames = 0
            while !Task.isCancelled {
                do {
                    // The chat is not held across the wait, so a watch no longer wanted, and one
                    // whose chat went away, ends on its own.
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self else { return }
                if self.streamFrameCount != checkedFrames {
                    // The stream delivered since the last look: it is alive, and the beat starts
                    // over rather than asking about progress its frames already carry.
                    checkedFrames = self.streamFrameCount
                    continue
                }
                guard await self.streamWatchdogTick(for: generation) else { return }
            }
        }
    }

    /// Ends the watch on the stream. Called when its turn ends, its stream closes, or the scene
    /// leaves the foreground; a turn attached to again starts a fresh watch with its new stream.
    func stopStreamWatchdog() {
        streamWatchdogTask?.cancel()
        streamWatchdogTask = nil
    }

    /// Puts the watch back when the scene comes to the foreground with a turn still streaming on a
    /// stream the return kept, one whose task the server never named among them: a return that
    /// attaches to the run again starts its watch with that stream instead.
    func restartStreamWatchdogIfNeeded() {
        guard isInForeground, phase == .streaming, streamWatchdogTask == nil else { return }
        startStreamWatchdog(for: turnGeneration)
    }

    // MARK: - One beat

    /// One beat of the watch: asks the server about the turn's task and decides what the stream
    /// should do.
    /// - returns: Whether the watch goes on.
    @discardableResult
    func streamWatchdogTick(for generation: Int) async -> Bool {
        guard keepsStreamWatchdog(for: generation) else { return false }
        // The watch can only attach to a task a frame named; a stream that dies before that is
        // caught up through the message the chat sent, as before.
        guard let contextID = session?.id ?? self.agentContextID, let runningTaskID = taskID else { return true }
        let after = streamStatusAt ?? latestActivityAt ?? .distantPast
        let agentID = agentID
        let newest: Date?
        do {
            if let a2aRepository = self.a2aRepository {
                newest = try await a2aRepository.getTask(id: runningTaskID, historyLength: nil).status.timestamp
            } else {
                let repository = try await activeRepository()
                newest = try await repository.latestTaskStatus(
                    sessionID: contextID, agentID: agentID, after: after
                )
            }
        } catch {
            // A failed ask says nothing and blames nothing: the stream may be alive and slow. The
            // next beat asks again, and a watch no longer wanted stops by its own guards.
            return keepsStreamWatchdog(for: generation)
        }
        guard keepsStreamWatchdog(for: generation) else { return false }
        // Not newer than what this stream delivered is not progress it missed, however the server
        // phrased the answer; the stream stands.
        guard let newest, newest > after else { return true }
        // Move the watermark before re-attaching, so a later ask looks only for what is newer than
        // even this answer: a run that keeps advancing is caught up once per advance, never
        // re-attached over a status the chat already holds.
        noteActivity(at: newest)
        // The server holds news this stream never brought: the run moved on, or ended or parked
        // while the connection said nothing. Close the stream without stopping the run and attach
        // to the task again; the subscription's first frame, a snapshot, rebuilds the reply. A run
        // the server no longer lets a stream join ends this turn as lost, and the lost stream's
        // catch-up reads the whole of it back.
        // Let go of this task before the turn closes: a task started from a cancelled one is
        // born cancelled, and the re-attached stream must not be. The watch is wanted no
        // longer: the attached stream starts its own.
        streamWatchdogTask = nil
        closeTurnStream()
        reattach(to: runningTaskID)
        return false
    }

    /// Whether the watch still owns a turn streaming in the foreground of this generation. A turn
    /// being stopped is the user's, not the watch's.
    private func keepsStreamWatchdog(for generation: Int) -> Bool {
        generation == turnGeneration && isInForeground && phase == .streaming
    }
}
