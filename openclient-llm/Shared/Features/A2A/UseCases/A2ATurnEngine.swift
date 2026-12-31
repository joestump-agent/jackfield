//
//  A2ATurnEngine.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import Foundation
import Observation

// MARK: - AgentTurnState from A2A

extension AgentTurnState {
    /// What an A2A task's state means to a turn. The states a turn's UI distinguishes are kept,
    /// and the rest fall into `.unknown`.
    nonisolated init(_ state: A2ATaskState) {
        switch state {
        case .submitted: self = .submitted
        case .working: self = .working
        case .completed: self = .completed
        case .failed: self = .failed
        case .canceled: self = .cancelled
        case .rejected: self = .rejected
        case .inputRequired: self = .inputRequired
        case .authRequired: self = .authRequired
        case .unspecified: self = .unknown
        }
    }
}

// MARK: - A2ATurnEngine

/// The A2A turn engine: an agent chat's turns over the A2A repository, with the send, stop,
/// resume, silence watch, lost-turn search, and draft restore the agent chat grew behind
/// `ChatTurnEngine`. The engine holds one chat's turn state: the context its turns run in, the
/// task of the turn under way, the generation its tasks act under, and the stream it follows.
///
/// The session is named by the server inside the first turn: a new chat has no context until
/// the agent's first answer carries one. Every turn is one A2A stream,
/// and only Stop ends an agent's run: leaving the chat closes the stream, and the chat attaches
/// to the run again when it is back in front.
///
/// Observable, so the views that read its draft, phase and rows update as they change: without
/// it the composer's Send never sees the typed draft.
@Observable
@MainActor
final class A2ATurnEngine: ChatTurnEngine {
    // MARK: - Types

    enum Phase: Equatable {
        case idle
        /// The stream is being opened.
        case sending
        case streaming
        /// The user stopped the turn and the run is being stopped on the server.
        case cancelling
    }

    enum TranscriptState: Equatable {
        case notLoaded
        /// The server is asked and the chat has no rows to show meanwhile, or is catching up with
        /// a turn whose stream closed. Nothing can be sent.
        case loading
        /// The server is asked while the rows the device saved stay on screen. A message can be
        /// sent, and is held until the refresh ends.
        case refreshing
        case loaded
        case failed(String)
    }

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
        var delay = A2ATurnEngine.sendRetryBaseDelay
        /// The pauses spent on the send so far, which decide when the retries stop.
        var waited: TimeInterval = 0

        /// The pause before the next attempt: what the server asked for on the first refusal,
        /// then at least as long again, up to the longest pause however long each ask is.
        func nextDelay(after hint: TimeInterval?) -> TimeInterval {
            guard attempts > 0 else {
                return hint.flatMap { $0 > 0 ? min($0, A2ATurnEngine.maximumSendRetryDelay) : nil }
                    ?? A2ATurnEngine.sendRetryBaseDelay
            }
            return min(max(delay * 2, hint ?? 0), A2ATurnEngine.maximumSendRetryDelay)
        }
    }

    /// What the end of a turn does after a refused send had its say.
    enum SendRefusalOutcome: Equatable {
        /// The refusal belonged to a pending send, which took the turn over.
        case retried
        /// The turn ends as usual, with this failure or none.
        case ends(AgentChatError?)
    }

    /// A turn whose stream closed before any frame named the task it runs as, which the chat looks
    /// for in the session's transcript by the message it sent. A transcript that holds that message
    /// shows the turn; one that does not is the server's answer that it never took the message,
    /// which is what `failure` then says.
    struct LostTurn: Equatable {
        /// The A2A id the chat sent the turn's message under.
        let messageID: String
        /// The error the stream failed with, when it failed with one. Nothing means the run simply
        /// went quiet, which the chat reports as an interrupted turn.
        let failure: AgentChatError?
    }

    enum HistoryState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    // MARK: - Properties

    /// The agent the chat talks to.
    let agent: A2AAgentSummary

    /// The `namespace/name` of the agent the chat talks to, which the local binding records.
    var agentID: String { agent.id }

    /// The conversation starters shown when the transcript has no messages.
    var conversationStarters: [ConversationStarter] = []
    /// Whether the manual starter-pool and metadata regeneration is under way.
    var isRegeneratingCustomization = false

    /// Sources the conversation starters of an empty chat, per context.
    let getConversationStartersUseCase: GetConversationStartersUseCaseProtocol

    /// Writes the conversation metadata the customization ledger keeps.
    let updateConversationMetadataUseCase: UpdateConversationMetadataProtocol

    /// The agent's A2A data access, built for the agent card the chat talks to. It is the one
    /// way the chat reaches the server.
    let a2aRepository: any A2ARepository

    /// Keeps a turn going for a while once the app leaves the foreground.
    let backgroundUseCase: StreamingBackgroundUseCaseProtocol
    /// Writes the transcript into the local conversation store.
    let conversationRepository: ConversationRepositoryProtocol
    let settingsManager: SettingsManagerProtocol
    /// Read while the view renders, so a sign-out or a server change that ends the session
    /// updates the view.
    private let isSignedIn: @MainActor () -> Bool

    /// The session the chat is on. `nil` until the first message names a context.
    var session: A2AContextSummary?
    /// The transcript rows. Text streamed into the last of them changes them without announcing it here: what draws that
    /// row observes `liveReply`; see `A2ATurnEngine+LiveReply.swift`.
    var blocks: [AgentChatBlock] {
        get {
            access(keyPath: \.blocks)
            return storedBlocks
        }
        _modify {
            access(keyPath: \.blocks)
            _$observationRegistrar.willSet(self, keyPath: \.blocks)
            defer {
                _$observationRegistrar.didSet(self, keyPath: \.blocks)
                transcriptRevision &+= 1
                settleLiveReply()
            }
            yield &storedBlocks
        }
    }
    @ObservationIgnored var storedBlocks: [AgentChatBlock] = []
    /// The row the agent is writing, whose text grows without the rest of the transcript.
    let liveReply = ChatLiveReply()
    /// Advances with every announced change to `blocks`, so the transcript can follow its bottom as it grows. The live
    /// reply counts its own growth.
    private(set) var transcriptRevision = 0
    // The send retry keeps the phase across attempts and returns the draft when a send never
    // lands, so both stay writable inside the engine; views read them and change the draft only
    // through `Event.draftChanged`.
    var phase = Phase.idle
    var draft = ""
    /// The agent text block still receiving text, when there is one.
    var streamingBlockID: String?
    /// Streamed text that waits to be shown together; see `A2ATurnEngine+TextBatch.swift`.
    @ObservationIgnored var textBatch = AgentTextBatch()
    /// How long streamed text waits to be shown together.
    @ObservationIgnored var textFlushInterval: Duration = .milliseconds(50)
    var transcript = TranscriptState.notLoaded
    /// The Show Token Usage setting, read when the chat appears.
    var showsTokenUsage: Bool
    /// The Show Agent Debug Details setting, read when the chat appears.
    var showsDebugDetails: Bool
    /// The A2UI surfaces the agent's replies build, folded from the A2UI data parts of its turns
    /// and of the transcript. Replaced whenever the transcript is, which rebuilds them from the start.
    private(set) var surfaceStore = A2UISurfaceStore()
    /// Every A2UI batch the store was fed, with the turn each arrived in, in order.
    var appliedA2UIBatches: [A2UIAppliedBatch] = []
    /// The questions a parked turn waits on, when the chat can answer them.
    var pendingQuestion: KagentQuestionRequest?
    /// The answers given so far to the waiting questions, in their order.
    var questionAnswers: [KagentQuestionAnswer] = []
    /// Whether the question sheet is open. A restored question opens automatically; dismissing
    /// the sheet leaves the question waiting so the transcript's Answer row can reopen it.
    var isQuestionPresented = false

    /// The A2A task the current turn runs as, known once a frame names it.
    var taskID: String?
    /// The A2A id the current turn's message was sent under, which the chat chooses so that it can
    /// find that message again in a transcript. Nothing for a turn that sent no message of its own.
    var turnMessageID: String?
    /// A turn lost before any frame named its task, looked for by the message it sent. Nothing
    /// once the chat has found the turn or reported how it ended.
    var lostTurn: LostTurn?
    var turnOutcome: AgentTurnState?
    var turnFailure: AgentChatError?
    /// A message a send refused, kept so it can be tried again under the same id and, when it
    /// never lands, handed back to the composer exactly as the user typed it. Nothing once the
    /// turn ends for good.
    var sendRetry: PendingSend?
    /// Waits out the pause between two attempts of a refused send. Tests replace it so that
    /// retries run without sleeping.
    var sendRetryWait: @Sendable (TimeInterval) async -> Void = A2ATurnEngine.awaitSendRetry
    /// The tokens the current turn used, as its latest frame that said so counted them.
    var turnUsage: TokenUsage?
    var isCancelRequested = false
    /// The stop of a run the server has not answered yet, which the next message waits for.
    var stopTask: Task<Void, Never>?
    /// Whether the turn's message is waiting to be sent, so that the server holds nothing of it.
    var isSendHeld = false
    /// Whether the draft waits to replace the turn that is running.
    var isSteering = false
    /// How long a stopped turn is followed for the frame that names its task, without which there
    /// is nothing to stop on the server. It outlasts the ten seconds an agent may hold a message
    /// before it refuses it.
    var stopNamingWait: Duration = .seconds(15)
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
    /// about its task. A2A agents send no heartbeat and the stream's idle timeout is an hour, so
    /// without this a connection dropped without an error is waited out for that long.
    var streamSilenceInterval: Duration = .seconds(60)
    /// A turn attached to again rebuilds its reply from its first frame, a snapshot of the task.
    var rebuildsReplyOnFirstEvent = false
    /// Counts the turns and the transcripts that replaced them. A turn's tasks act only while the
    /// count is still theirs, so a turn the user left cannot write into what came after it.
    var turnGeneration = 0
    /// The local conversation this chat mirrors its transcript into. It changes with the chat's
    /// target: New Chat in place and opening another session give a new conversation, a chat
    /// opened from a recents row keeps the row's conversation, a chat opened with a session adopts
    /// the conversation bound to that session, and a new chat creates its own.
    var conversationID: UUID
    /// The task of the last turn that settled, kept after the turn's own task id resets, so the
    /// binding can name what the session last ran.
    var settledTaskID: String?
    /// The last durable state of the mirrored conversation, which the next save uses as its base.
    var mirroredConversation: Conversation? { didSet { savedMessageIDs = nil } }
    /// The message UUIDs `mirroredConversation` holds, by agent transcript id, once something asked for one.
    @ObservationIgnored var savedMessageIDs: [String: UUID]?
    /// The message UUIDs given this chat to agent transcript ids that the mirrored conversation
    /// did not already hold one for, so a row keeps the message it was first written as. It is a
    /// memo rather than state a view draws from, and the chat session fills it while a view's body
    /// runs, so observation ignores it: a write made during `body` would otherwise invalidate the
    /// view that just read it and cost a second render pass.
    @ObservationIgnored var agentMessageIDs: [String: UUID] = [:]
    /// Coalesces mirror writes, so a fast turn does not write twice at once.
    var mirrorTask: Task<Void, Never>?
    /// Connects the chat to its session when it was opened from a recents row.
    var resolveSessionTask: Task<Void, Never>?

    var activeTurn: AgentTurnStream?
    var turnTask: Task<Void, Never>?
    var transcriptTask: Task<Void, Never>?
    /// The first message the user sent while the transcript was refreshing. Its row and the ones
    /// after it are the device's alone, so they stay when the server's transcript lands.
    var refreshSentRowID: String?
    var historyTask: Task<Void, Never>?
    /// The sessions of the History sheet.
    var historySessions: [A2AContextSummary] = []
    var historyState = HistoryState.idle

    /// Called when a turn starts streaming, which the owner of the open chats uses to cap how many
    /// chats stream at once across the app.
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

    /// The continuation of the turn's stream, which every stream of the turn feeds: the send's
    /// stream, the subscription of a turn attached to again, and the answer that opens a new run.
    var turnContinuation: AsyncThrowingStream<AgentEvent, Error>.Continuation?

    /// The context the chat's turns run in, named by the chat's first turn when no session is
    /// open on it. A2A needs no call to make a context.
    var agentContextID: String?

    // MARK: - Retry bounds

    /// The bound on the pauses a refused send may cost before the chat gives up on it. A2A agents
    /// wait ten seconds themselves before refusing a busy session, so it spans a few settle periods.
    static let maximumSendRetryWindow: TimeInterval = 60
    /// The pause a refused send starts with when the server asked for none. Each later refusal
    /// waits at least as long again.
    static let sendRetryBaseDelay: TimeInterval = 1
    /// The longest pause between two attempts, however much the backoff or the server's ask grew.
    static let maximumSendRetryDelay: TimeInterval = 8
    /// The catch-ups a chat starts on its own before it waits for the user to come back to it, so
    /// that a server that keeps closing the stream is not asked again and again.
    static let maximumAutomaticResumes = 3

    // MARK: - Derived state

    var isTurnActive: Bool {
        phase != .idle
    }

    var isSignedOut: Bool {
        !isSignedIn()
    }

    var canSend: Bool {
        phase == .idle && acceptsDraft
    }

    /// Whether the chat could take the draft, whatever its turn is doing.
    var acceptsDraft: Bool {
        // A transcript loading under no saved rows has nothing to write under yet, and a turn that
        // waits for an answer is not over: a new message would leave it parked for good. A
        // refresh under saved rows takes a message and holds it until the refresh ends. And a
        // session whose lifecycle refuses messages, such as one that failed, is not offered a
        // send the server would reject. And a chat still waiting for the session its conversation
        // is bound to waits as well: a send would start a new session under the old transcript.
        transcript != .loading && !isSignedOut && pendingQuestion == nil && !sessionRefusesMessages
            && !awaitsBoundSession && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether a turn is parked on a question and nothing is streaming.
    var isWaitingForAnswer: Bool {
        pendingQuestion != nil && phase == .idle
    }

    /// Whether the transcript shows no row yet.
    var isEmpty: Bool {
        blocks.isEmpty
    }

    /// What the shared transcript scroll view follows. Another session is another transcript, each
    /// user message starts a response, and every change to the rows is streamed content. A turn
    /// caught up in the background starts no response, so it leaves a reader who scrolled away
    /// where they are.
    var scrollSnapshot: ChatScrollState.Snapshot {
        ChatScrollState.Snapshot(
            sessionId: "a2a/\(agentID)/\(session?.id ?? "new")",
            lastMessageId: blocks.last?.id,
            responseRevision: userMessageCount,
            streamingRevision: transcriptRevision,
            isStreaming: isTurnActive
        )
    }

    /// Forgets every surface, for a transcript that starts over and rebuilds its own.
    func resetSurfaces() {
        surfaceStore = A2UISurfaceStore()
        appliedA2UIBatches = []
    }

    // MARK: - Init

    /// - Parameters:
    ///   - a2aRepository: The agent's A2A data access, built for its card. A chat always has one:
    ///     there is nothing behind a chat whose agent cannot be reached.
    init(
        agent: A2AAgentSummary,
        session: A2AContextSummary? = nil,
        conversation: Conversation? = nil,
        a2aRepository: any A2ARepository,
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        backgroundUseCase: StreamingBackgroundUseCaseProtocol = StreamingBackgroundUseCase(),
        conversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        updateConversationMetadataUseCase: UpdateConversationMetadataProtocol =
            UpdateConversationMetadataUseCase(),
        getConversationStartersUseCase: GetConversationStartersUseCaseProtocol = GetConversationStartersUseCase(),
        isSignedIn: @escaping @MainActor () -> Bool = { true }
    ) {
        self.agent = agent
        self.session = session
        conversationID = conversation?.id ?? UUID()
        mirroredConversation = conversation
        awaitsBoundSession = conversation != nil && session == nil
        self.a2aRepository = a2aRepository
        self.conversationRepository = conversationRepository
        self.settingsManager = settingsManager
        self.backgroundUseCase = backgroundUseCase
        self.updateConversationMetadataUseCase = updateConversationMetadataUseCase
        self.getConversationStartersUseCase = getConversationStartersUseCase
        conversationStarters = (conversation?.messages ?? []).isEmpty
            ? getConversationStartersUseCase.execute(count: 4, context: .agent(id: agent.id))
            : []
        showsTokenUsage = settingsManager.getShowTokenUsage()
        showsDebugDetails = settingsManager.getShowAgentDebugDetails()
        self.isSignedIn = isSignedIn
    }

    isolated deinit {
        // Closing the stream leaves the agent's run going: reopening the session finds it.
        activeTurn?.cancel()
        textBatch.flushTask?.cancel()
        turnTask?.cancel()
        streamWatchdogTask?.cancel()
        transcriptTask?.cancel()
        historyTask?.cancel()
        mirrorTask?.cancel()
        resolveSessionTask?.cancel()
        backgroundUseCase.end(success: false)
    }
}
