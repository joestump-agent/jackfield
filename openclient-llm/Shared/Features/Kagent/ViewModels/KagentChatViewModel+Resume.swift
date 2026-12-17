//
//  KagentChatViewModel+Resume.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

/// How a chat keeps up with an agent's run it is not streaming: the run goes on on the server
/// when the stream closes, and the chat reloads the session and attaches to it again.
extension KagentChatViewModel {
    /// The catch-ups a chat starts on its own before it waits for the user to come back to it, so
    /// that a server that keeps closing the stream is not asked again and again.
    static let maximumAutomaticResumes = 3

    // MARK: - Stored transcripts

    /// Replaces the transcript with the server's, and attaches to the session's last turn when its
    /// run is still going.
    /// - parameter resuming: Whether the chat is catching up with a turn whose stream closed. Its
    ///   rows stay on screen when the load fails, and the chat tries again when it is next in front.
    func loadTranscript(resuming: Bool = false) {
        guard let sessionID = session?.id else { return }
        transcriptTask?.cancel()
        transcript = .loading
        let repository = repository
        let agentID = agent.id
        transcriptTask = Task { [weak self] in
            do {
                let loaded = try await repository.loadTranscript(sessionID: sessionID, agentID: agentID)
                guard let self, self.session?.id == sessionID, !Task.isCancelled else { return }
                self.noteActivity(at: loaded.lastActivityAt)
                self.load(loaded.entries)
                self.transcript = .loaded
                if case .turnRunning(let taskID)? = loaded.entries.last { self.reattach(to: taskID) }
            } catch {
                // A load another one replaced was cancelled, which is not a failure to show.
                guard let self, self.session?.id == sessionID, !Task.isCancelled else { return }
                let failure = error as? KagentError ?? .unknown(code: .unknown)
                if Self.invalidatesSession(failure) {
                    self.discardTranscript()
                    self.appendFailure(failure.localizedDescription)
                } else if resuming {
                    self.transcript = .loaded
                    self.needsResume = true
                    self.appendFailure(failure.localizedDescription)
                } else {
                    self.transcript = .failed(failure.localizedDescription)
                }
            }
        }
    }

    // MARK: - Catching up

    /// The app came to the foreground, where a turn that lost its stream catches up, or left it.
    func sceneChanged(_ event: Event) {
        guard case .sceneBecameActive = event else {
            isInForeground = false
            return
        }
        let wasInBackground = !isInForeground
        isInForeground = true
        if wasInBackground { reattachAfterBackground() }
        userCameBack()
    }

    /// The app is back from the background, where an open stream may have died without an error.
    /// A turn whose run the server named attaches to it again rather than trusting the connection
    /// it kept; the subscription's first frame, a snapshot of the task, rebuilds its reply. A turn
    /// being stopped, and one waiting for an answer, have nothing to re-attach.
    func reattachAfterBackground() {
        guard isTurnActive, phase != .cancelling, let runningTaskID = taskID else { return }
        closeTurnStream()
        reattach(to: runningTaskID)
    }

    /// The user is back, in front of the chat or of the app. A turn that lost its stream in the
    /// meantime catches up now, and a session that changed while the chat was away is read again.
    func userCameBack() {
        automaticResumeCount = 0
        resumeIfNeeded()
        checkSessionActivity()
    }

    /// The chat asks the server, with one cheap request, whether any task of the session changed
    /// since the newest task status the chat has seen, and reads the transcript again when it did.
    /// A turn streaming here keeps its own frames coming and is left alone, and a check that fails
    /// says nothing: the next time the chat is in front tries again.
    func checkSessionActivity() {
        guard !isCheckingActivity, !isTurnActive, transcript == .loaded,
              let sessionID = session?.id else { return }
        isCheckingActivity = true
        let repository = repository
        let agentID = agent.id
        let after = latestActivityAt ?? .distantPast
        let generation = turnGeneration
        Task { [weak self] in
            let newest: Date?
            do {
                newest = try await repository.latestTaskStatus(sessionID: sessionID, agentID: agentID, after: after)
            } catch {
                self?.isCheckingActivity = false
                return
            }
            guard let self, self.session?.id == sessionID, self.turnGeneration == generation,
                  !Task.isCancelled else {
                self?.isCheckingActivity = false
                return
            }
            self.noteActivity(at: newest)
            self.isCheckingActivity = false
            guard !self.isTurnActive else { return }
            if newest != nil { self.loadTranscript() }
        }
    }

    /// Keeps the newest task status timestamp the chat has seen, so that a later check of the
    /// session asks only for what is newer.
    func noteActivity(at date: Date?) {
        guard let date else { return }
        if let latest = latestActivityAt {
            latestActivityAt = max(latest, date)
        } else {
            latestActivityAt = date
        }
    }

    /// A turn's stream closed while its run may still be going: the server had not said how it
    /// ended. The chat reloads the session now when it is in front, or when it next is.
    /// - returns: Whether the chat took the turn over, so it needs no notice. It has not once it
    ///   gave up catching up on its own, and the notice then says why the turn ended.
    func turnLostItsStream() -> Bool {
        needsResume = true
        guard isInForeground else { return true }
        guard automaticResumeCount < Self.maximumAutomaticResumes else { return false }
        automaticResumeCount += 1
        resumeIfNeeded()
        return true
    }

    func resumeIfNeeded() {
        guard needsResume, session != nil, !isTurnActive, transcript != .loading else { return }
        needsResume = false
        loadTranscript(resuming: true)
    }

    /// Attaches to the session's last turn, whose run is still going on the server. The reply the
    /// transcript showed stays until the first frame, a snapshot of the task, rebuilds it.
    func reattach(to taskID: String) {
        guard let sessionID = session?.id, !isTurnActive else { return }
        let repository = repository
        let agentID = agent.id
        let generation = beginTurn(taskID: taskID)
        rebuildsReplyOnFirstEvent = true
        turnTask = Task { [weak self] in
            do {
                let turn = try await repository.subscribeToTurn(
                    sessionID: sessionID, agentID: agentID, taskID: taskID
                )
                guard let self else {
                    turn.cancel()
                    return
                }
                await self.follow(turn, for: generation)
            } catch {
                self?.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// The first frame of a turn attached to again is a snapshot of the task, which shows the
    /// reply anew: the rows the transcript held for it go. A stream that fails at once shows
    /// nothing, so they stay.
    func rebuildReplyIfFirst(_ event: KagentTurnEvent) {
        guard rebuildsReplyOnFirstEvent else { return }
        if case .failed = event { return }
        rebuildsReplyOnFirstEvent = false
        dropReplyOfLastTurn()
    }

    /// Removes the rows after the last message the user sent: the reply of the turn the chat
    /// attached to again, which that turn's snapshot shows anew under the stream's ids.
    func dropReplyOfLastTurn() {
        let lastMessage = blocks.lastIndex { block in
            if case .userMessage = block { return true }
            return false
        }
        guard let lastMessage else { return }
        blocks.removeSubrange(blocks.index(after: lastMessage)...)
    }

    // MARK: - Background

    /// The system takes back the time it gave the app in the background. The stream closes, the
    /// agent's run goes on, and the chat catches up once it is in front again.
    func backgroundTimeExpired() {
        guard isTurnActive else { return }
        let knowsTheRun = taskID != nil && session != nil
        closeTurnStream()
        if knowsTheRun {
            needsResume = true
        } else {
            // Without a task the server may never have received the message: there is nothing to find.
            appendTurnEnded(.interrupted)
        }
    }

    /// What a turn's event tells the system the app is still doing in the background.
    static func backgroundPhase(for event: KagentTurnEvent) -> StreamingBackgroundPhase? {
        switch event {
        case .taskStarted, .stateChanged, .thoughtAppended, .thoughtReplaced: .thinking
        case .textAppended, .textReplaced: .responding
        case .toolCall, .toolResult: .usingTools
        case .questionAsked, .usageReported, .statusTimestamp, .finished, .failed: nil
        }
    }
}
