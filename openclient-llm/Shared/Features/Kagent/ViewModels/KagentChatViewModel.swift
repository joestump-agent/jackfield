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

    /// What the user does with a question the agent asked.
    enum QuestionEvent {
        /// The row of a waiting question asked for the question to be shown.
        case answerTapped
        /// The user answered the question on screen: the choices picked and what was typed.
        case submitted([String])
        case skipped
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
    /// The Show Agent Debug Details setting, read when the chat appears.
    private(set) var showsDebugDetails: Bool
    /// The questions a parked turn waits on, when the chat can answer them.
    var pendingQuestion: KagentQuestionRequest?
    /// The answers given so far to the waiting questions, in their order.
    var questionAnswers: [KagentQuestionAnswer] = []
    /// Whether the question on screen is being asked. A question read back with its session
    /// waits in the transcript until the user asks to answer it.
    var isQuestionPresented = false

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
    private(set) var turnGeneration = 0

    var isTurnActive: Bool {
        phase != .idle
    }

    var isSignedOut: Bool {
        !isSignedIn()
    }

    var canSend: Bool {
        // A transcript still loading would replace the turn when it arrives, and a turn that
        // waits for an answer is not over: a new message would leave it parked for good.
        phase == .idle && transcript != .loading && !isSignedOut && pendingQuestion == nil
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether a turn is parked on a question and nothing is streaming.
    var isWaitingForAnswer: Bool {
        pendingQuestion != nil && phase == .idle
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
        showsDebugDetails = settingsManager.getShowAgentDebugDetails()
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
            showsDebugDetails = settingsManager.getShowAgentDebugDetails()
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
        beginTurn(showing: text) { repository, sessionID, agentID in
            try await repository.streamTurn(sessionID: sessionID, agentID: agentID, text: text)
        }
    }

    /// Starts a turn: shows what the user sent, creates the session when there is none, and
    /// applies the events of the stream `open` returns until it ends.
    /// - parameter open: Sends the turn. It receives the repository, the session id, and the
    ///   agent id.
    func beginTurn(
        showing text: String,
        open: @escaping @Sendable (any KagentRepository, String, String) async throws -> KagentTurnStream
    ) {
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
                let turn = try await open(repository, target, agentID)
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
        guard isTurnActive else {
            // Nothing streams, but a turn that waits for an answer is still the server's to stop.
            stopWaitingForAnswer()
            return
        }
        phase = .cancelling
        isCancelRequested = true
        // Close the stream now so the user is never left waiting on a run that keeps going.
        activeTurn?.cancel()
        turnTask?.cancel()
        turnTask = nil
        guard let taskID, let sessionID = session?.id else { return }
        let repository = repository
        let agentID = agent.id
        let generation = turnGeneration
        Task { [weak self] in
            do {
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
        // A stop reaches the server, and a stopped run asks nothing any more.
        if wasCancelled { resetQuestion() }
        clearTurn()
        // Only a turn parked on a question it can still be given leaves a call running.
        if failure != nil || outcome != .inputRequired || pendingQuestion == nil { endOpenToolRows() }
        if let failure {
            if Self.invalidatesSession(failure) {
                discardTranscript()
            }
            appendFailure(failure.localizedDescription)
        } else if outcome == .inputRequired, pendingQuestion != nil {
            // The turn is parked on a question the chat can answer: it is asked, not reported.
            isQuestionPresented = true
        } else if let outcome, outcome != .completed, !(wasCancelled && outcome == .inputRequired) {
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
        resetQuestion()
        session = summary
        blocks = []
        transcript = .notLoaded
        loadTranscript()
    }

    private func startNewChat() {
        abandonTurn()
        resetQuestion()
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
        resetQuestion()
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
}

// MARK: - Stored transcripts

extension KagentChatViewModel {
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
