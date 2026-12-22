//
//  KagentChatViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import Observation

// MARK: - KagentChatViewModel

/// The chat with one kagent agent. The session is created on the first message, each turn is
/// one A2A stream, and the transcript lives in memory until the view model goes away. Only Stop
/// ends an agent's run: leaving the chat closes the stream, and the chat attaches to the run
/// again when it is back in front. Every finished turn and every transcript reload is also
/// written into the chat's local `Conversation`, which feeds recents, search, and offline
/// reading; the kagent server stays the source of truth.
@Observable
@MainActor
final class KagentChatViewModel {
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
        case updateMetadataTapped
        /// The app came back to the foreground.
        case sceneBecameActive
        /// The app left the foreground.
        case sceneEnteredBackground
        /// The Mac woke from sleep, or a satisfied network path moved to other interfaces. The
        /// scene never moved, yet the chat's stream may have died with the old connection.
        case connectionMayHaveDropped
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

    let agent: KagentAgentSummary

    /// The session the next message goes to. `nil` until the first message creates one.
    var session: KagentSessionSummary?
    var blocks: [KagentChatBlock] = [] { didSet { transcriptRevision &+= 1 } }
    /// Advances with every change to `blocks`, so the transcript can follow its bottom as it grows.
    private(set) var transcriptRevision = 0
    // The send retry keeps the phase across attempts and returns the draft when a send never
    // lands, so both stay writable inside the view model; views read them and change the draft
    // only through `Event.draftChanged`.
    var phase = Phase.idle
    var draft = ""
    /// The agent text block still receiving text, when there is one.
    var streamingBlockID: String?
    var transcript = TranscriptState.notLoaded
    /// The Show Token Usage setting, read when the chat appears.
    private(set) var showsTokenUsage: Bool
    /// The Show Agent Debug Details setting, read when the chat appears.
    private(set) var showsDebugDetails: Bool
    /// The A2UI surfaces the agent's replies build, folded from the A2UI data parts of its turns
    /// and of the transcript. Replaced whenever the transcript is, which rebuilds them from the start.
    private(set) var surfaceStore = A2UISurfaceStore()
    /// Every A2UI batch the store was fed, with the turn each arrived in, in order.
    var appliedA2UIBatches: [KagentA2UIAppliedBatch] = []
    /// The questions a parked turn waits on, when the chat can answer them.
    var pendingQuestion: KagentQuestionRequest?
    /// The answers given so far to the waiting questions, in their order.
    var questionAnswers: [KagentQuestionAnswer] = []
    /// Whether the question on screen is being asked. A question read back with its session
    /// waits in the transcript until the user asks to answer it.
    var isQuestionPresented = false
    let repository: any KagentRepository
    var a2aRepository: (any A2ARepository)?
    private let settingsManager: SettingsManagerProtocol
    private let isSignedIn: @MainActor () -> Bool
    /// Keeps a turn going for a while once the app leaves the foreground.
    let backgroundUseCase: StreamingBackgroundUseCaseProtocol
    let updateConversationMetadataUseCase: UpdateConversationMetadataProtocol
    var activeTurn: KagentTurnStream?
    var turnTask: Task<Void, Never>?
    var transcriptTask: Task<Void, Never>?
    var historyTask: Task<Void, Never>?
    /// The sessions of the History sheet.
    var historySessions: [KagentSessionSummary] = []
    var historyState = HistoryState.idle
    /// The A2A task the current turn runs as, known once a frame names it.
    var taskID: String?
    /// The A2A id the current turn's message was sent under, which the chat chooses so that it can
    /// find that message again in a transcript. Nothing for a turn that sent no message of its own.
    var turnMessageID: String?
    /// A turn lost before any frame named its task, looked for by the message it sent. Nothing
    /// once the chat has found the turn or reported how it ended.
    var lostTurn: LostTurn?
    var turnOutcome: KagentTurnState?
    var turnFailure: KagentError?
    /// A message a send refused, kept so it can be tried again under the same id and, when it
    /// never lands, handed back to the composer exactly as the user typed it. Nothing once the
    /// turn ends for good.
    var sendRetry: PendingSend?
    /// Waits out the pause between two attempts of a refused send. Tests replace it so that
    /// retries run without sleeping.
    var sendRetryWait: @Sendable (TimeInterval) async -> Void = KagentChatViewModel.awaitSendRetry
    /// The tokens the current turn used, as its latest frame that said so counted them.
    var turnUsage: TokenUsage?
    private var isCancelRequested = false
    /// The beat that watches a streaming turn's silence; `nil` when nothing is watched.
    var streamWatchdogTask: Task<Void, Never>?
    /// How many events of the current turn's stream arrived, which the silence watch compares with
    /// what it last saw, so that frames arriving postpone its ask of the server.
    var streamFrameCount = 0
    /// The newest status timestamp this turn's stream delivered, `nil` until a frame carried one.
    /// The silence watch asks from it, falling back to the chat's wider watermark.
    var streamStatusAt: Date?
    /// A turn's stream closed while its run went on: the chat catches up when it is in front.
    var needsResume = false
    /// Whether the app is in the foreground, as the scene last said.
    var isInForeground = true
    /// Catch-ups the chat started on its own since the user last came back to it, so that one
    /// that keeps failing stops trying.
    var automaticResumeCount = 0
    /// The newest task status timestamp the chat has seen, from its last transcript load and from
    /// the frames of its turns. A chat that comes back asks the server only for what is newer.
    var latestActivityAt: Date?
    /// Whether the cheap check of the session's activity is in flight, so the chat asks once.
    var isCheckingActivity = false
    /// How long a foreground stream may deliver nothing before the silence watch asks the server
    /// about its task. kagent sends no heartbeat and the stream's idle timeout is an hour, so
    /// without this a connection dropped without an error is waited out for that long.
    var streamSilenceInterval: Duration = .seconds(60)
    /// A turn attached to again rebuilds its reply from its first frame, a snapshot of the task.
    var rebuildsReplyOnFirstEvent = false
    /// Counts the turns and the transcripts that replaced them. A turn's tasks act only while the
    /// count is still theirs, so a turn the user left cannot write into what came after it.
    private(set) var turnGeneration = 0
    /// The local conversation this chat mirrors its transcript into. It changes with the chat's
    /// target: New Chat in place and opening another session give a new conversation, a chat
    /// opened from a recents row keeps the row's conversation, a chat opened with a session adopts
    /// the conversation bound to that session, and a new chat creates its own.
    var conversationID: UUID
    /// The task of the last turn that settled, kept after the turn's own task id resets, so the
    /// binding can name what the session last ran.
    var settledTaskID: String?
    var agentContextID: String?
    /// The last durable state of the mirrored conversation, which the next save uses as its base.
    var mirroredConversation: Conversation?
    /// Coalesces mirror writes, so a fast turn does not write twice at once.
    var mirrorTask: Task<Void, Never>?
    /// Connects the chat to its session when it was opened from a recents row.
    var resolveSessionTask: Task<Void, Never>?
    /// Writes the transcript into the local conversation store.
    let conversationRepository: ConversationRepositoryProtocol
    /// Called when a turn starts streaming, which the owner of the open chats uses to cap how many chats
    /// stream at once across the app.
    var onTurnBeganStreaming: (@MainActor () -> Void)?
    /// Called when the chat's session or local conversation changes, which the owner of the open
    /// chats uses to keep one chat per session.
    var onTargetChanged: (@MainActor () -> Void)?
    /// Whether the chat is still waiting for the session its conversation is bound to. A chat
    /// opened from a recents row cannot send until that is answered, because a send would start a
    /// new session under the old transcript.
    var awaitsBoundSession = false
    /// Whether the lookup of that session is in flight, so a return to the chat does not start a
    /// second one beside it.
    var isResolvingBoundSession = false

    /// Forgets every surface, for a transcript that starts over and rebuilds its own.
    func resetSurfaces() {
        surfaceStore = A2UISurfaceStore()
        appliedA2UIBatches = []
    }

    var isTurnActive: Bool {
        phase != .idle
    }

    var isSignedOut: Bool {
        !isSignedIn()
    }

    var canSend: Bool {
        // A transcript still loading would replace the turn when it arrives, and a turn that
        // waits for an answer is not over: a new message would leave it parked for good. And a
        // session whose lifecycle refuses messages, such as one that failed, is not offered a
        // send the server would reject. And a chat still waiting for the session its conversation
        // is bound to waits as well: a send would start a new session under the old transcript.
        phase == .idle && transcript != .loading && !isSignedOut && pendingQuestion == nil
            && !sessionRefusesMessages && !awaitsBoundSession
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether a turn is parked on a question and nothing is streaming.
    var isWaitingForAnswer: Bool {
        pendingQuestion != nil && phase == .idle
    }

    /// - parameter repository: Defaults to the live repository for the configured server. Without
    ///   a valid server URL every call fails as unconfigured, which the transcript reports.
    /// - parameter isSignedIn: Read while the view renders, so a sign-out or a server change that
    ///   ends the session updates the view.
    init(
        agent: KagentAgentSummary,
        session: KagentSessionSummary? = nil,
        conversation: Conversation? = nil,
        repository: (any KagentRepository)? = nil,
        a2aRepository: (any A2ARepository)? = nil,
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        backgroundUseCase: StreamingBackgroundUseCaseProtocol = StreamingBackgroundUseCase(),
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        updateConversationMetadataUseCase: UpdateConversationMetadataProtocol =
            UpdateConversationMetadataUseCase(),
        isSignedIn: @escaping @MainActor () -> Bool = { true }
    ) {
        self.agent = agent
        self.session = session
        conversationID = conversation?.id ?? UUID()
        mirroredConversation = conversation
        awaitsBoundSession = conversation != nil && session == nil
        self.conversationRepository = conversationRepository
        self.updateConversationMetadataUseCase = updateConversationMetadataUseCase
        self.repository = repository ?? UnavailableKagentRepository()
        self.a2aRepository = a2aRepository
        self.settingsManager = settingsManager
        self.backgroundUseCase = backgroundUseCase
        showsTokenUsage = settingsManager.getShowTokenUsage()
        showsDebugDetails = settingsManager.getShowAgentDebugDetails()
        self.isSignedIn = isSignedIn
    }

    isolated deinit {
        // Closing the stream leaves the agent's run going: reopening the session finds it.
        activeTurn?.cancel()
        turnTask?.cancel()
        streamWatchdogTask?.cancel()
        transcriptTask?.cancel()
        historyTask?.cancel()
        mirrorTask?.cancel()
        resolveSessionTask?.cancel()
        backgroundUseCase.end(success: false)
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
            resolveBindingSession()
            loadTranscriptIfNeverAsked()
            seedBlocksFromMirror()
            userCameBack()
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
        case .updateMetadataTapped:
            updateMetadata()
        case .sceneBecameActive, .sceneEnteredBackground, .connectionMayHaveDropped:
            sceneChanged(event)
        }
    }

    // MARK: - Private

    func updateMetadata() {
        let id = conversationID
        Task {
            if let updated = try? await updateConversationMetadataUseCase.execute(
                conversationId: id,
                isAutomaticRun: false
            ) {
                self.mirroredConversation = updated
            }
        }
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        // A send the server never takes returns to the composer exactly as the user typed it.
        let typed = draft
        draft = ""
        automaticResumeCount = 0
        // The chat names the message it sends: that id is what a turn whose stream closed before the
        // server named its task is still found by in the session's transcript.
        let messageID = UUID().uuidString
        let activeA2ARepository = a2aRepository
        beginTurn(showing: text, messageID: messageID) { repository, sessionID, agentID in
            if let a2aRepository = activeA2ARepository {
                let message = A2AMessage(messageID: messageID, contextID: sessionID, text: text)
                return try await Self.kagentTurnStream(from: a2aRepository.startTurn(A2ASendRequest(message)))
            }
            return try await repository.streamTurn(
                sessionID: sessionID, agentID: agentID, text: text, messageID: messageID
            )
        }
        sendRetry = PendingSend(draft: typed, text: text, messageID: messageID)
    }

    /// Starts a turn: shows what the user sent, creates the session when there is none, and
    /// applies the events of the stream `open` returns until it ends.
    /// - parameter messageID: The A2A id to send the message under, which the chat keeps so that it
    ///   can look its own message up in a transcript. Without one the row takes an id of its own, as
    ///   answering a question does: the repository names that message, so it has nothing to look for.
    /// - parameter open: Sends the turn. It receives the repository, the session id, and the agent id.
    func beginTurn(
        showing text: String,
        messageID: String? = nil,
        open: @escaping @Sendable (any KagentRepository, String, String) async throws -> KagentTurnStream
    ) {
        phase = .sending
        taskID = nil
        turnMessageID = messageID
        lostTurn = nil
        turnOutcome = nil
        turnFailure = nil
        turnUsage = nil
        isCancelRequested = false
        blocks.append(.userMessage(id: messageID ?? UUID().uuidString, text: text, sentAt: Date()))
        let repository = repository
        let agentID = agent.id
        let existingSessionID = session?.id
        let name = Self.sessionName(for: text)
        turnGeneration += 1
        let generation = turnGeneration
        backgroundUseCase.begin { [weak self] in
            self?.backgroundTimeExpired()
        }
        turnTask = Task { [weak self] in
            do {
                let target: String
                if let existingSessionID {
                    target = existingSessionID
                } else if self?.a2aRepository != nil {
                    target = self?.agentContextID ?? ""
                    if self?.transcript == .notLoaded { self?.transcript = .loaded }
                } else {
                    let created = try await repository.createSession(agentID: agentID, name: name)
                    guard self?.adopt(created, for: generation) == true else { return }
                    target = created.id
                    // A stop that lost the race with the answer must not send the message.
                    try Task.checkCancellation()
                }
                let turn = try await open(repository, target, agentID)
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

    /// Takes the session a turn created, unless the turn was left while it was being created.
    private func adopt(_ created: KagentSessionSummary, for generation: Int) -> Bool {
        guard turnGeneration == generation else { return false }
        session = created
        if a2aRepository == nil { agentContextID = created.id }
        // It was created here, empty: there is no stored transcript to load over the turn.
        transcript = .loaded
        awaitsBoundSession = false
        // The conversation and its binding are written as soon as the session exists, not only
        // when the turn ends: a reconcile that runs during the first turn would otherwise give the
        // session a second conversation, and recents shows the chat from its first message.
        if !blocks.isEmpty { scheduleMirrorPersistence() }
        onTargetChanged?()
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
        let endingTurn = turnTask
        turnTask?.cancel()
        turnTask = nil
        guard let taskID, let sessionID = session?.id else { return }
        let repository = repository
        let a2aRepository = a2aRepository
        let agentID = agent.id
        let generation = turnGeneration
        Task { [weak self] in
            do {
                // The cancelled turn cleans itself up when it resumes, and on a busy main actor
                // that resumption can land after a fast cancel answer. Waiting for it keeps the
                // turn's Stopped notice in place before a completed run's transcript loads over it.
                await endingTurn?.value
                let state: KagentTurnState
                if let a2aRepository {
                    state = KagentChatViewModel.kagentState(from: try await a2aRepository.cancelTask(id: taskID).status.state)
                } else {
                    state = try await repository.cancelTurn(sessionID: sessionID, agentID: agentID, taskID: taskID)
                }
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
    func turnDidEnd(for generation: Int, failingWith error: (any Error)? = nil) {
        guard turnGeneration == generation else { return }
        turnDidEnd(failingWith: isCancelRequested || error is CancellationError ? nil : error)
    }

    private func turnDidEnd(failingWith error: (any Error)? = nil) {
        if let error {
            turnFailure = (error as? KagentError) ?? (error as? A2AError).map { KagentError($0) } ?? .unknown
        }
        let outcome = turnOutcome
        let wasCancelled = isCancelRequested
        let runningTaskID = taskID
        let lostMessageID = runningTaskID == nil ? turnMessageID : nil
        // The stream of a turn the user stopped can close as cancelled, which is the stop itself.
        // A send the server refused to take is tried again under the same id while the bound
        // lasts, and handed back to the composer when it does not. Neither is the plain end of a
        // turn below: a message that may still land, or never landed at all, is not left shown
        // as sent.
        guard case .ends(let failure) = settleSendRefusal(
            wasCancelled && turnFailure == .cancelled ? nil : turnFailure, wasCancelled: wasCancelled
        ) else { return }
        // A stop reaches the server, and a stopped run asks nothing any more.
        if wasCancelled { resetQuestion() }
        clearTurn(succeeded: failure == nil && (outcome == nil || outcome == .completed))
        // Only a turn parked on a question it can still be given leaves a call running.
        if failure != nil || outcome != .inputRequired || pendingQuestion == nil { endOpenToolRows() }
        // The server never said how a run it had started ended: it may still be going. A turn whose
        // task was never named is caught up by the message it sent, which the server may have taken
        // even though no frame ever said so.
        let mayStillRun = !wasCancelled && session != nil
            && (outcome == nil || outcome == .interrupted) && failure.map(Self.invalidatesSession) != true
            && (runningTaskID != nil || lostMessageID != nil)
        if mayStillRun, turnLostItsStream(failingWith: failure, through: lostMessageID) { return }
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
        if let runningTaskID { settledTaskID = runningTaskID }
        // A failure that invalidates the session emptied the transcript above, so the blocks left
        // are its notice alone: writing them would replace the local conversation's transcript
        // with nothing, and sync that to the device's other copies.
        let keepsTranscript = failure.map(Self.invalidatesSession) != true
        if keepsTranscript, !blocks.isEmpty {
            if a2aRepository != nil, agentContextID == nil, let runningTaskID {
                scheduleA2ATaskMirrorPersistence(taskID: runningTaskID)
            } else {
                scheduleMirrorPersistence()
            }
        }
    }
}

// MARK: - Turns and lifecycle

extension KagentChatViewModel {
    /// Starts tracking a new turn, already running as `taskID` when it is one attached to again.
    /// - returns: The turn's generation, which its tasks check before they act.
    func beginTurn(taskID: String? = nil) -> Int {
        phase = .sending
        self.taskID = taskID
        turnMessageID = nil
        turnOutcome = nil
        turnFailure = nil
        turnUsage = nil
        isCancelRequested = false
        turnGeneration += 1
        backgroundUseCase.begin { [weak self] in
            self?.backgroundTimeExpired()
        }
        return turnGeneration
    }

    /// Shows a turn's events as they arrive, until its stream ends or the chat moves on from it.
    /// The view model stays alive for as long as the turn streams; Stop, leaving the turn, and a
    /// turn that ends release it.
    func follow(_ turn: KagentTurnStream, for generation: Int) async {
        guard turnGeneration == generation, !Task.isCancelled else {
            turn.cancel()
            turnDidEnd(for: generation)
            return
        }
        activeTurn = turn
        phase = .streaming
        onTurnBeganStreaming?()
        startStreamWatchdog(for: generation)
        for await event in turn.events {
            guard turnGeneration == generation else { break }
            if agentContextID == nil { agentContextID = session?.id }
            if agentContextID == nil, case .taskStarted(_, let contextID) = event, !contextID.isEmpty {
                adoptContext(contextID)
            }
            rebuildReplyIfFirst(event)
            apply(event)
            streamFrameCount += 1
            if case .statusTimestamp(let stamped) = event { streamStatusAt = stamped }
            if let phase = Self.backgroundPhase(for: event) { backgroundUseCase.update(phase) }
        }
        turnDidEnd(for: generation)
    }

    /// Keys the chat by a context a frame named, as soon as it arrives: a new chat has no context
    /// until its first turn's frames name the server-assigned one, and the chat is keyed by it
    /// from there, so the turn's binding names it, the next turn opens the same context, and a
    /// stream that closes mid-reply is caught up on it instead of reading as interrupted.
    private func adoptContext(_ contextID: String) {
        agentContextID = contextID
        if session == nil {
            session = KagentSessionSummary(
                id: contextID,
                agentID: agent.id,
                name: derivedMirrorTitle(),
                state: .ready,
                updatedAt: nil,
                failureMessage: nil
            )
        }
        onTargetChanged?()
    }

    /// Leaves a turn for another transcript. Its stream closes here and the agent's run goes on
    /// on the server, where reopening the session finds it.
    private func abandonTurn() {
        closeTurnStream()
        needsResume = false
    }

    /// Closes the stream of the turn in progress without stopping its run on the server.
    func closeTurnStream() {
        if isTurnActive {
            activeTurn?.cancel()
            turnTask?.cancel()
            clearTurn(succeeded: false)
        }
        // Whatever the turn's tasks do from here on belongs to no transcript.
        turnGeneration += 1
        isCancelRequested = false
        lostTurn = nil
    }

    /// Lets go of a chat that is off screen and idle: its pending writes and lookups end with
    /// it, and the next opening makes a fresh chat that catches up from the server.
    func release() {
        mirrorTask?.cancel()
        resolveSessionTask?.cancel()
        transcriptTask?.cancel()
        historyTask?.cancel()
        streamWatchdogTask?.cancel()
        backgroundUseCase.end(success: false)
    }

    func open(_ summary: KagentSessionSummary, keepingConversation: Bool = false) {
        abandonTurn()
        resetQuestion()
        // A mirror write of the previous target, still in flight, must not bind the chat this
        // one opens to the context the previous one ran in.
        mirrorTask?.cancel()
        if !keepingConversation {
            // Another session is another conversation. The next write adopts the one bound to
            // this session or makes it a new one, instead of writing this session's turns over the
            // old session's transcript.
            conversationID = UUID()
            mirroredConversation = nil
        }
        awaitsBoundSession = false
        session = summary
        agentContextID = summary.id
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        loadTranscript()
        onTargetChanged?()
    }

    private func startNewChat() {
        abandonTurn()
        resetQuestion()
        // A mirror write of the previous chat, still in flight, must not bind the blank chat to
        // the context the previous one ran in.
        mirrorTask?.cancel()
        session = nil
        agentContextID = nil
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        // A new chat is a new conversation: keeping the old one's id would write the new session's
        // turns over the old session's transcript and rebind its conversation.
        conversationID = UUID()
        mirroredConversation = nil
        awaitsBoundSession = false
        onTargetChanged?()
    }

    /// Signs the user out of this chat: the session and its transcript belong to a principal.
    private func sessionInvalidated() {
        abandonTurn()
        discardTranscript()
    }

    func discardTranscript() {
        resetQuestion()
        session = nil
        agentContextID = nil
        blocks = []
        resetSurfaces()
        transcript = .notLoaded
        historySessions = []
        historyState = .idle
        // The conversation stays the chat's, so a later sign-in finds its session again. Nothing
        // is sent until that happens.
        awaitsBoundSession = mirroredConversation != nil
    }


}
