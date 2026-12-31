//
//  AgentChatSession.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

// MARK: - AgentChatSession

/// The chat shell's adapter over the agent chat: `ChatViewModel` driving its `A2ATurnEngine`, a
/// chat with one agent over A2A. The engine holds the chat's turn state and transcript rows; the
/// view model hosts the engine behind the `turnEngine` seam. The agent chat has no view model of
/// its own that reads the chat server's catalog, so the session keeps one for the picker's Models
/// section.
@Observable
@MainActor
final class AgentChatSession: @MainActor ChatSession {
    // MARK: - Properties

    let viewModel: ChatViewModel
    /// The engine running the agent chat's turns.
    let engine: A2ATurnEngine
    /// The agent the chat talks to.
    let agent: A2AAgentSummary

    /// The chat server's models, for the picker's Models section.
    private(set) var availableModels: [LLMModel] = []
    private let fetchModelsUseCase: FetchModelsUseCaseProtocol
    private let getSelectedModelUseCase: GetSelectedModelUseCaseProtocol
    private var catalogTask: Task<Void, Never>?

    /// Bumped never: an agent chat's rows report no layout changes of their own.
    var renderedMessageRevision = 0
    @ObservationIgnored let transcriptBuilder = AgentChatTranscriptBuilder()

    /// Unused by an agent chat, which has no edit sheet; the protocol requires them.
    var editingMessage: ChatMessage?
    var editingMessageText = ""

    // MARK: - Init

    init(
        _ viewModel: ChatViewModel,
        engine: A2ATurnEngine,
        agent: A2AAgentSummary,
        fetchModelsUseCase: FetchModelsUseCaseProtocol = FetchModelsUseCase(),
        getSelectedModelUseCase: GetSelectedModelUseCaseProtocol = GetSelectedModelUseCase()
    ) {
        self.viewModel = viewModel
        self.engine = engine
        self.agent = agent
        self.fetchModelsUseCase = fetchModelsUseCase
        self.getSelectedModelUseCase = getSelectedModelUseCase
        loadCatalog()
    }

    isolated deinit {
        catalogTask?.cancel()
    }

    private func loadCatalog() {
        catalogTask?.cancel()
        availableModels = (fetchModelsUseCase.lastKnownModels ?? []).filter(\.isChatChoice)
        catalogTask = Task { [weak self] in
            guard let self, let models = try? await self.fetchModelsUseCase.execute(),
                  !Task.isCancelled else { return }
            self.availableModels = models.filter(\.isChatChoice)
        }
    }

    // MARK: Target and identity

    var chatTarget: ChatTarget? { .agent(agent) }

    var navigationTitle: String {
        if let title = engine.mirroredConversation?.title, !title.isEmpty { return title }
        let derivedTitle = engine.derivedMirrorTitle()
        return derivedTitle.isEmpty ? agent.name : derivedTitle
    }

    var navigationSubtitle: String? { agent.id }

    var capabilities: ChatCapabilities {
        ChatCapabilities(
            supportsAttachments: false,
            supportsModelSettings: false,
            supportsOnDeviceTools: false,
            supportsMessageEditing: false,
            supportsAudioRecording: false,
            showsTokenUsage: true,
            supportsPrivateChat: false
        )
    }

    var isScreenLoading: Bool { false }

    // MARK: Transcript

    var transcriptValue: AgentChatTranscript {
        transcriptBuilder.transcript(for: AgentChatTranscriptBuilder.Source(
            blocks: engine.blocks,
            isTurnActive: engine.isTurnActive,
            showsDebugDetails: engine.showsDebugDetails
        ))
    }

    var scrollSnapshot: ChatScrollState.Snapshot { engine.scrollSnapshot }

    var liveReply: ChatLiveReply? { engine.liveReply }

    func frozenTranscript(_ value: AgentChatTranscript) -> AgentChatTranscript {
        value.frozen(with: engine.liveReply.snapshot)
    }

    @ViewBuilder
    func transcriptContent(
        _ value: AgentChatTranscript,
        onCustomizationSettingsTapped: (() -> Void)?
    ) -> some View {
        if isEmptyChat, engine.transcript != .loading, !isTranscriptFailed {
            emptyStateView(onCustomizationSettingsTapped: onCustomizationSettingsTapped)
        } else {
            populatedTranscriptView(value)
        }
    }

    @ViewBuilder
    private func emptyStateView(
        onCustomizationSettingsTapped: (() -> Void)?
    ) -> some View {
        ChatEmptyStateView(
            selectedModel: selectedModel,
            conversationStarters: engine.conversationStarters,
            isPrivateChat: false,
            isAgentChat: true,
            isCustomizationModelSet: engine.settingsManager.getSelectedCustomizationModelId() != nil,
            onSuggestionTapped: { [weak self] suggestion in
                guard let self else { return }
                self.engine.send(.draftChanged(suggestion))
                self.engine.send(.sendTapped)
            },
            onRefreshStarters: { [weak self] in
                guard let self else { return }
                self.engine.conversationStarters = self.engine.getConversationStartersUseCase.execute(
                    count: 4,
                    context: .agent(id: self.engine.agent.id)
                )
            },
            onCustomizationSettingsTapped: onCustomizationSettingsTapped
        )
    }

    @ViewBuilder
    private func populatedTranscriptView(_ value: AgentChatTranscript) -> some View {
        let items = value.items
        let liveReply = value.isFrozen ? nil : engine.liveReply
        VStack(spacing: ChatTranscriptLayout.messageSpacing) {
            transcriptFailureView
            if engine.transcript == .loading || engine.transcript == .refreshing {
                ProgressView()
                    .tint(.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(String(localized: "Loading the conversation"))
            }
            if !items.isEmpty {
                ChatTranscriptList(items: items, liveReply: liveReply) { _, message in
                    switch message {
                    case .block(let block, let reasoning):
                        if case .a2ui(let batch) = block {
                            A2UISurfaceView(batch: batch, store: self.engine.surfaceStore)
                        } else {
                            self.row(for: block, reasoning: reasoning, liveReply: liveReply).equatable()
                        }
                    case .checkpoint(let checkpoint, let reasoning):
                        AgentChatCheckpointView(
                            checkpoint: checkpoint,
                            messageID: self.engine.chatMessageID(forAgentTranscriptID: checkpoint.id),
                            reasoning: reasoning,
                            showsTokenUsage: self.engine.showsTokenUsage
                        )
                    }
                }
            }
            if isWaitingForFirstText, !endsWithActiveThinking(items) {
                waitingRow
            }
            if engine.isWaitingForAnswer {
                questionRow
            }
        }
        .chatTranscriptColumn()
    }

    /// The row of a user message or a reply. Only the reply being written is given the live reply to read.
    func row(for block: AgentChatBlock, reasoning: String?, liveReply: ChatLiveReply?) -> AgentChatBlockView {
        var isStreaming = false
        if case .agentText(_, _, true, _, _) = block { isStreaming = true }
        return AgentChatBlockView(
            block: block,
            messageID: engine.chatMessageID(forAgentTranscriptID: block.id),
            reasoning: reasoning,
            showsTokenUsage: engine.showsTokenUsage,
            liveReply: isStreaming ? liveReply : nil
        )
    }

    func visibleDate(in value: AgentChatTranscript, visibleIDs: [String]) -> Date? {
        AgentChatFeed.visibleDate(in: value.items, visibleIDs: visibleIDs)
    }

    func refreshFrozenTranscript(frozen: AgentChatTranscript, live: AgentChatTranscript) -> AgentChatTranscript {
        frozen
    }

    private var isTranscriptFailed: Bool {
        if case .failed = engine.transcript { return true }
        return false
    }

    var isStreaming: Bool {
        engine.isTurnActive || engine.isWaitingForAnswer
    }

    var isEmptyChat: Bool { engine.isEmpty }

    /// Whether the feed ends with thinking still under way, which already says the agent is at
    /// work.
    private func endsWithActiveThinking(_ items: [ChatTranscriptItem<AgentChatMessage>]) -> Bool {
        if case .thinking(_, _, true)? = items.last { return true }
        return false
    }

    /// Whether a turn waits for its first text, which keeps the waiting row up.
    private var isWaitingForFirstText: Bool {
        engine.isTurnActive && engine.streamingBlockID == nil
    }

    // MARK: Composer

    var composerText: String { engine.draft }

    func setComposerText(_ text: String) {
        engine.send(.draftChanged(text))
    }

    /// Ends the chat turn and frees the capped stream when the owner releases it.
    func release() {
        engine.release()
    }

    var canSend: Bool { engine.canSend || engine.canSteer }

    func submit() {
        engine.send(.sendTapped)
    }

    func stop() {
        engine.send(.stopTapped)
    }

    var composerNotice: ChatComposerNotice? {
        if engine.isSignedOut {
            return ChatComposerNotice(
                text: String(
                    localized: "Sign in to \(agent.name) to chat with it: choose Sign In under Agents in the chat's picker."
                ),
                symbolName: "person.crop.circle.badge.exclamationmark",
                failureReason: nil
            )
        }
        guard let notice = engine.sessionLifecycleNotice else { return nil }
        return ChatComposerNotice(
            text: notice.text, symbolName: notice.symbolName, failureReason: notice.failureReason
        )
    }

    var composerErrorText: String? { nil }

    var todoList: ChatTodoList? { transcriptBuilder.todoList(for: engine.blocks) }

    @ViewBuilder
    func composerControls(
        showImagePicker: Binding<Bool>,
        showDocumentPicker: Binding<Bool>,
        showCameraPicker: Binding<Bool>,
        showImageFilePicker: Binding<Bool>,
        showActions: Binding<Bool>,
        showMCPSheet: Binding<Bool>,
        isFocused: FocusState<Bool>.Binding
    ) -> some View {
        AgentChatComposerView(
            text: Binding(
                get: { self.engine.draft },
                set: { self.engine.send(.draftChanged($0)) }
            ),
            // A turn that waits for an answer is not over: Stop ends it.
            isStreaming: engine.isTurnActive || engine.isWaitingForAnswer,
            canSteer: engine.canSteer,
            isFocused: isFocused,
            onSend: { self.submit() },
            onStop: { self.stop() }
        )
    }

    // MARK: Questions

    var presentedQuestion: UserQuestion? {
        engine.isQuestionPresented ? engine.currentQuestion : nil
    }

    var presentedQuestionTitle: String {
        guard let progress = engine.questionProgress else { return String(localized: "Question") }
        return String(localized: "Question \(progress.number) of \(progress.count)")
    }

    func answerPresentedQuestion(_ values: [String]) {
        engine.send(.submitted(values))
    }

    func skipPresentedQuestion() {
        engine.send(.skipped)
    }

    func stopPresentedQuestionTurn() {
        engine.send(.stopTapped)
    }

    // MARK: Private chat

    var isPrivateChat: Bool { false }

    var canTogglePrivateChat: Bool { false }

    func togglePrivateChat() {}

    // MARK: Picker

    var selectedModel: LLMModel? {
        let saved = getSelectedModelUseCase.execute()
        return availableModels.first { $0.id == saved }
    }

    var isAwaitingModelSelection: Bool { false }

    var isPickerDisabled: Bool { engine.transcript == .loading || !isEmptyChat || isStreaming }

    // MARK: Options menu

    var sessionInfo: SessionInfo? {
        let record = A2AAgentStore.shared.listAgents().record(named: agent.id)
        let conversation = engine.mirroredConversation
        return SessionInfoProjection.agent(input: AgentSessionInfoInput(
            localID: engine.conversationID,
            conversation: conversation,
            messages: conversation?.messages ?? [],
            agent: agent,
            record: record,
            contextID: engine.agentContextID ?? engine.session?.id,
            taskID: engine.taskID ?? engine.settledTaskID,
            currentTokenUsage: engine.turnUsage,
            showsTokenUsage: engine.showsTokenUsage
        ))
    }

    func optionsMenuActions() -> [ChatView.MenuAction] {
        var actions: [ChatView.MenuAction] = [.info, .newChat]
        actions.append(.regenerateCustomization)
        return actions.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    var menuExportedData: Data? { nil }

    var showsOptionsMenuTip: Bool { false }

    func startNewChatInPlace() {
        engine.send(.newChatTapped)
    }

    var isRegeneratingCustomization: Bool { engine.isRegeneratingCustomization }

    func regenerateCustomization() {
        engine.send(.regenerateCustomizationTapped)
    }

    // MARK: Screen plumbing

    var modelViewModel: ChatViewModel? { nil }

    func screenAppeared() {
        engine.send(.viewAppeared)
        regenerateStartersIfNeeded()
    }

    private func regenerateStartersIfNeeded() {
        guard engine.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            if let replacements = try? await self.engine.getConversationStartersUseCase.regenerateIfNeeded(
                context: .agent(id: self.engine.agent.id)
            ) {
                if self.engine.isEmpty {
                    self.engine.conversationStarters = replacements
                }
            }
        }
    }

    func screenDisappeared() {}

    func screenBecameActive() {
        engine.send(.sceneBecameActive)
    }

    func screenEnteredBackground() {
        engine.send(.sceneEnteredBackground)
    }

    func flushDraftIfNeeded() {}

    func refreshDraft(for changedID: UUID?) {}

    // MARK: - Engine forwarding

    /// The session the chat is on, `nil` until its first message names a context.
    var session: A2AContextSummary? {
        get { engine.session }
        set { engine.session = newValue }
    }

    /// The local conversation the chat mirrors its transcript into.
    var conversationID: UUID { engine.conversationID }

    /// The A2A context the chat's turns run in, named by its first turn.
    var agentContextID: String? {
        get { engine.agentContextID }
        set { engine.agentContextID = newValue }
    }

    /// The transcript rows, in order.
    var blocks: [AgentChatBlock] { engine.blocks }

    /// Whether a turn is under way.
    var isTurnActive: Bool { engine.isTurnActive }

    /// The A2A task of the turn under way, `nil` until a frame names it.
    var taskID: String? {
        get { engine.taskID }
        set { engine.taskID = newValue }
    }

    /// Whether a turn is parked on a question and nothing is streaming.
    var isWaitingForAnswer: Bool { engine.isWaitingForAnswer }

    /// Whether the chat is in the foreground.
    var isInForeground: Bool { engine.isInForeground }

    /// Whether the chat owes its session a catch-up, which the next time it is in front reads.
    var needsResume: Bool { engine.needsResume }

    /// The row currently streaming, `nil` when no row is.
    var streamingBlockID: String? { engine.streamingBlockID }

    /// The chat's turn phase.
    var phase: A2ATurnEngine.Phase {
        get { engine.phase }
        set { engine.phase = newValue }
    }

    /// Whether the transcript has been read from the server.
    var transcript: A2ATurnEngine.TranscriptState { engine.transcript }

    /// Called when a turn starts streaming, which the owner of the open chats uses to cap how many
    /// chats stream at once across the app.
    var onTurnBeganStreaming: (@MainActor () -> Void)? {
        get { engine.onTurnBeganStreaming }
        set { engine.onTurnBeganStreaming = newValue }
    }

    /// Called when the chat's session or local conversation changes, which the owner of the open
    /// chats uses to keep one chat per session.
    var onTargetChanged: (@MainActor () -> Void)? {
        get { engine.onTargetChanged }
        set { engine.onTargetChanged = newValue }
    }

    /// Takes over another conversation of the same session.
    func adoptMirroredConversation(_ conversation: Conversation) {
        engine.adoptMirroredConversation(conversation)
    }

    /// Closes the turn's stream under the app's stream cap, leaving the agent's run going.
    func yieldTurnStream() {
        engine.yieldTurnStream()
    }

    func send(_ event: A2ATurnEngine.Event) {
        engine.send(event)
    }

    func send(_ event: A2ATurnEngine.QuestionEvent) {
        engine.send(event)
    }
}

// MARK: - Transcript rows

extension AgentChatSession {
    /// A session read back while its agent waits for an answer: the way to answer it. A session
    /// that refuses messages offers none, since the server would refuse the answer too.
    private var questionRow: some View {
        HStack(spacing: 8) {
            Label(String(localized: "The agent is waiting for your answer."), systemImage: "questionmark.bubble")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !engine.sessionRefusesMessages {
                Button(String(localized: "Answer")) {
                    self.engine.send(.answerTapped)
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
        .padding(.leading, ChatTranscriptLayout.activityInset)
    }

    private var waitingRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if engine.phase == .cancelling {
                Label(String(localized: "Stopping..."), systemImage: "stop.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(String(localized: "Thinking..."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(engine.phase == .cancelling
            ? String(localized: "Stopping the agent")
            : String(localized: "Waiting for the agent"))
    }

    @ViewBuilder
    private var transcriptFailureView: some View {
        if case .failed(let message) = engine.transcript {
            HStack(spacing: 8) {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(String(localized: "Retry")) {
                    self.engine.send(.transcriptRetryTapped)
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .disabled(!engine.canRetryTranscript)
            }
        }
    }
}
