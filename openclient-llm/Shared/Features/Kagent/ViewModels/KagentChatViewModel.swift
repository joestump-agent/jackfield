//
//  KagentChatViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import Observation

// MARK: - KagentChatBlock

/// One row of a kagent chat. Rows exist only in the ViewModel's memory: a kagent chat is never
/// written to the local `Conversation` store, sync, widgets, or backups.
nonisolated enum KagentChatBlock: Equatable, Identifiable, Sendable {
    case userMessage(id: String, text: String, sentAt: Date)
    /// `sentAt` is the time the server gave a stored reply; a reply still arriving has none.
    /// `usage` is the token usage of the whole turn, on the last text the agent wrote in it.
    case agentText(id: String, text: String, isStreaming: Bool, sentAt: Date? = nil, usage: TokenUsage? = nil)
    case tool(KagentChatToolRow)
    case notice(KagentChatNotice)

    var id: String {
        switch self {
        case .userMessage(let id, _, _): id
        case .agentText(let id, _, _, _, _): id
        case .tool(let row): row.id
        case .notice(let notice): notice.id
        }
    }

    var text: String? {
        switch self {
        case .userMessage(_, let text, _): text
        case .agentText(_, let text, _, _, _): text
        case .tool, .notice: nil
        }
    }
}

/// A tool call with its result once it arrived.
nonisolated struct KagentChatToolRow: Equatable, Sendable {
    let id: String
    var activity: KagentToolActivity
}

/// How a turn ended other than by completing, or why something failed. The text is already
/// localized: it never carries a server payload.
nonisolated enum KagentChatNotice: Equatable, Identifiable, Sendable {
    case turnEnded(id: String, state: KagentTurnState)
    case failure(id: String, message: String)

    var id: String {
        switch self {
        case .turnEnded(let id, _): id
        case .failure(let id, _): id
        }
    }
}

// MARK: - KagentChatViewModel

/// The chat with one kagent agent. The session is created on the first message, each turn is
/// one A2A stream, and the transcript lives in memory until the view model goes away.
@Observable
@MainActor
final class KagentChatViewModel {
    // MARK: - Types

    enum Event {
        case draftChanged(String)
        case sendTapped
        case stopTapped
        case viewAppeared
        case transcriptRetryTapped
        case historyOpened
        case historyRefreshTapped
        case sessionSelected(KagentSessionSummary)
        case newChatTapped
        case signedOut
    }

    enum Phase: Equatable {
        case idle
        /// The session is being created or the stream is being opened.
        case sending
        case streaming
        /// The user stopped the turn and the run is being stopped on the server.
        case cancelling
    }

    enum TranscriptState: Equatable {
        case notLoaded
        case loading
        case loaded
        case failed(String)
    }

    // MARK: - Properties

    let agent: KagentAgentSummary

    /// The session the next message goes to. `nil` until the first message creates one.
    private(set) var session: KagentSessionSummary?
    var blocks: [KagentChatBlock] = []
    private(set) var phase = Phase.idle
    private(set) var draft = ""
    /// The agent text block still receiving text, when there is one.
    var streamingBlockID: String?
    private(set) var transcript = TranscriptState.notLoaded
    /// The Show Token Usage setting, read when the chat appears.
    private(set) var showsTokenUsage: Bool

    let repository: any KagentRepository
    private let settingsManager: SettingsManagerProtocol
    private let isSignedIn: @MainActor () -> Bool
    private var activeTurn: KagentTurnStream?
    private var turnTask: Task<Void, Never>?
    private var transcriptTask: Task<Void, Never>?
    var historyTask: Task<Void, Never>?
    /// The sessions of the History sheet.
    var historySessions: [KagentSessionSummary] = []
    var historyState = HistoryState.idle
    /// The A2A task the current turn runs as, known once a frame names it.
    var taskID: String?
    var turnOutcome: KagentTurnState?
    var turnFailure: KagentError?
    /// The tokens the current turn used, as its latest frame that said so counted them.
    var turnUsage: TokenUsage?
    private var isCancelRequested = false
    /// Counts the turns and the transcripts that replaced them. A turn's tasks act only while the
    /// count is still theirs, so a turn the user left cannot write into what came after it.
    private var turnGeneration = 0

    var isTurnActive: Bool {
        phase != .idle
    }

    var isSignedOut: Bool {
        !isSignedIn()
    }

    var canSend: Bool {
        // A transcript still loading would replace the turn when it arrives.
        phase == .idle && transcript != .loading && !isSignedOut
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the transcript shows no row yet.
    var isEmpty: Bool {
        blocks.isEmpty
    }

    // MARK: - Init

    /// - parameter repository: Defaults to the live repository for the configured server. Without
    ///   a valid server URL every call fails as unconfigured, which the transcript reports.
    /// - parameter isSignedIn: Read while the view renders, so a sign-out or a server change that
    ///   ends the session updates the view.
    init(
        agent: KagentAgentSummary,
        session: KagentSessionSummary? = nil,
        repository: (any KagentRepository)? = nil,
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        isSignedIn: @escaping @MainActor () -> Bool = { KagentAuthManager.shared.isSignedIn }
    ) {
        self.agent = agent
        self.session = session
        self.repository = repository ?? (try? ConnectKagentRepository.live()) ?? UnconfiguredKagentRepository()
        self.settingsManager = settingsManager
        showsTokenUsage = settingsManager.getShowTokenUsage()
        self.isSignedIn = isSignedIn
    }

    isolated deinit {
        activeTurn?.cancel()
        turnTask?.cancel()
        transcriptTask?.cancel()
        historyTask?.cancel()
        // Dropping the stream does not stop the agent's run; the server is told best effort.
        guard let taskID, let sessionID = session?.id, phase != .idle else { return }
        let repository = repository
        let agentID = agent.id
        Task { try? await repository.cancelTurn(sessionID: sessionID, agentID: agentID, taskID: taskID) }
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .draftChanged(let text):
            draft = text
        case .sendTapped:
            sendDraft()
        case .stopTapped:
            stopTurn()
        case .viewAppeared:
            showsTokenUsage = settingsManager.getShowTokenUsage()
            loadTranscriptIfNeverAsked()
        case .transcriptRetryTapped:
            retryTranscript()
        case .historyOpened, .historyRefreshTapped:
            loadHistory()
        case .sessionSelected(let summary):
            open(summary)
        case .newChatTapped:
            startNewChat()
        case .signedOut:
            sessionInvalidated()
        }
    }

    // MARK: - Private

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        draft = ""
        phase = .sending
        taskID = nil
        turnOutcome = nil
        turnFailure = nil
        turnUsage = nil
        isCancelRequested = false
        blocks.append(.userMessage(id: UUID().uuidString, text: text, sentAt: Date()))
        let repository = repository
        let agentID = agent.id
        let existingSessionID = session?.id
        let name = Self.sessionName(for: text)
        turnGeneration += 1
        let generation = turnGeneration
        turnTask = Task { [weak self] in
            do {
                let target: String
                if let existingSessionID {
                    target = existingSessionID
                } else {
                    let created = try await repository.createSession(agentID: agentID, name: name)
                    guard self?.adopt(created, for: generation) == true else { return }
                    target = created.id
                    // A stop that lost the race with the answer must not send the message.
                    try Task.checkCancellation()
                }
                let turn = try await repository.streamTurn(sessionID: target, agentID: agentID, text: text)
                // The view model stays alive for as long as the turn streams; `stop`, sign-out,
                // and a turn that ends release it.
                guard let self, self.turnGeneration == generation, !Task.isCancelled else {
                    turn.cancel()
                    self?.turnDidEnd(for: generation)
                    return
                }
                self.activeTurn = turn
                self.phase = .streaming
                for await event in turn.events {
                    guard self.turnGeneration == generation else { break }
                    self.apply(event)
                }
                self.turnDidEnd(for: generation)
            } catch {
                self?.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// Takes the session a turn created, unless the turn was left while it was being created.
    private func adopt(_ created: KagentSessionSummary, for generation: Int) -> Bool {
        guard turnGeneration == generation else { return false }
        session = created
        // It was created here, empty: there is no stored transcript to load over the turn.
        transcript = .loaded
        return true
    }

    private func stopTurn() {
        guard isTurnActive else { return }
        phase = .cancelling
        isCancelRequested = true
        // Close the stream now so the user is never left waiting on a run that keeps going.
        activeTurn?.cancel()
        let endingTurn = turnTask
        turnTask?.cancel()
        turnTask = nil
        guard let taskID, let sessionID = session?.id else { return }
        let repository = repository
        let agentID = agent.id
        let generation = turnGeneration
        Task { [weak self] in
            do {
                // The cancelled turn cleans itself up when it resumes, and on a busy main actor
                // that resumption can land after a fast cancel answer. Waiting for it keeps the
                // turn's Stopped notice in place before a completed run's transcript loads over it.
                await endingTurn?.value
                let state = try await repository.cancelTurn(sessionID: sessionID, agentID: agentID, taskID: taskID)
                // The run finished before the stop reached it: the server holds the whole reply,
                // and what the closed stream left here is only its beginning.
                guard state == .completed, let self, self.turnGeneration == generation else { return }
                self.loadTranscript()
            } catch KagentError.notFound, KagentError.failedPrecondition {
                // The run had already ended: there is nothing left to stop.
            } catch {
                guard let self, self.turnGeneration == generation else { return }
                self.appendFailure(String(localized: "The agent may still be running on the server."))
            }
        }
    }

    /// Ends the turn a task ran, unless the transcript has moved on from it. A turn the user
    /// stopped ends as stopped, whatever its cancelled call threw.
    private func turnDidEnd(for generation: Int, failingWith error: (any Error)? = nil) {
        guard turnGeneration == generation else { return }
        turnDidEnd(failingWith: isCancelRequested || error is CancellationError ? nil : error)
    }

    private func turnDidEnd(failingWith error: (any Error)? = nil) {
        if let error { turnFailure = error as? KagentError ?? .unknown(code: .unknown) }
        let outcome = turnOutcome
        let wasCancelled = isCancelRequested
        // The stream of a turn the user stopped can close as cancelled, which is the stop itself.
        let failure = wasCancelled && turnFailure == .cancelled ? nil : turnFailure
        clearTurn()
        if let failure {
            if Self.invalidatesSession(failure) {
                discardTranscript()
            }
            appendFailure(failure.localizedDescription)
        } else if let outcome, outcome != .completed {
            appendTurnEnded(outcome)
        } else if wasCancelled {
            appendTurnEnded(.cancelled)
        }
    }

    private func clearTurn() {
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
        taskID = nil
        phase = .idle
    }

    func appendTurnEnded(_ state: KagentTurnState) {
        blocks.append(.notice(.turnEnded(id: UUID().uuidString, state: state)))
    }

    func appendFailure(_ message: String) {
        blocks.append(.notice(.failure(id: UUID().uuidString, message: message)))
    }

    private func open(_ summary: KagentSessionSummary) {
        abandonTurn()
        session = summary
        blocks = []
        transcript = .notLoaded
        loadTranscript()
    }

    private func startNewChat() {
        abandonTurn()
        session = nil
        blocks = []
        transcript = .notLoaded
    }

    /// Signs the user out of this chat: the session and its transcript belong to a principal.
    private func sessionInvalidated() {
        abandonTurn()
        discardTranscript()
    }

    private func discardTranscript() {
        session = nil
        blocks = []
        transcript = .notLoaded
        historySessions = []
        historyState = .idle
    }

    /// Ends a turn without waiting for the server, stopping its run there when it started.
    private func abandonTurn() {
        if isTurnActive {
            stopTurn()
            turnDidEnd()
        }
        // Whatever the turn's tasks do from here on belongs to no transcript.
        turnGeneration += 1
        isCancelRequested = false
    }

    /// A stored session's transcript loads once, the first time its chat appears.
    private func loadTranscriptIfNeverAsked() {
        if session != nil, transcript == .notLoaded { loadTranscript() }
    }

    private func retryTranscript() {
        if case .failed = transcript { loadTranscript() }
    }

    private func loadTranscript() {
        guard let sessionID = session?.id else { return }
        transcriptTask?.cancel()
        transcript = .loading
        let repository = repository
        let agentID = agent.id
        transcriptTask = Task { [weak self] in
            do {
                let entries = try await repository.loadTranscript(sessionID: sessionID, agentID: agentID)
                guard let self, self.session?.id == sessionID, !Task.isCancelled else { return }
                self.load(entries)
                self.transcript = .loaded
            } catch {
                // A load another one replaced was cancelled, which is not a failure to show.
                guard let self, self.session?.id == sessionID, !Task.isCancelled else { return }
                let failure = error as? KagentError ?? .unknown(code: .unknown)
                if Self.invalidatesSession(failure) {
                    self.discardTranscript()
                    self.appendFailure(failure.localizedDescription)
                } else {
                    self.transcript = .failed(failure.localizedDescription)
                }
            }
        }
    }

    /// The title a new session gets from its first message: its first line, cut to 60 characters.
    /// kagent refuses a name that starts or ends with a separator or holds a control character,
    /// so the cut is trimmed again: it can end on the space between two words.
    static func sessionName(for text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var printable = String.UnicodeScalarView()
        for scalar in line.unicodeScalars {
            printable.append(CharacterSet.controlCharacters.contains(scalar) ? " " : scalar)
        }
        return String(String(printable).trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether a failure means the session is no longer the user's to read.
    private static func invalidatesSession(_ error: KagentError) -> Bool {
        error == .unauthenticated || error == .invalidConfiguration(.signedOut)
    }
}

// MARK: - UnconfiguredKagentRepository

/// The repository of a chat without a kagent server: every call fails as unconfigured.
private struct UnconfiguredKagentRepository: KagentRepository {
    func currentUser() async throws -> KagentUser { throw KagentError.invalidConfiguration(.missingServerURL) }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] {
        throw KagentError.invalidConfiguration(.missingServerURL)
    }

    func getAgent(id: String) async throws -> KagentAgentDetail {
        throw KagentError.invalidConfiguration(.missingServerURL)
    }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] {
        throw KagentError.invalidConfiguration(.missingServerURL)
    }

    func getSession(id: String) async throws -> KagentSessionSummary {
        throw KagentError.invalidConfiguration(.missingServerURL)
    }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        throw KagentError.invalidConfiguration(.missingServerURL)
    }

    func streamTurn(sessionID: String, agentID: String, text: String) async throws -> KagentTurnStream {
        throw KagentError.invalidConfiguration(.missingServerURL)
    }
}
