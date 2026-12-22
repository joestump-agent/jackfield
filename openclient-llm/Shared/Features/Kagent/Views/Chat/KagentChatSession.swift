//
//  KagentChatSession.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

// MARK: - KagentChatSession

/// The chat shell's adapter over `KagentChatViewModel`: a chat with one kagent agent over A2A.
/// The view model does not change beyond what this adapter needs. The agent chat has no view
/// model of its own that reads the chat server's catalog, so the session keeps one for the
/// picker's Models section.
@Observable
@MainActor
final class KagentChatSession: @MainActor ChatSession {
    // MARK: - Properties

    let viewModel: KagentChatViewModel

    /// The chat server's models, for the picker's Models section.
    private(set) var availableModels: [LLMModel] = []
    private let fetchModelsUseCase: FetchModelsUseCaseProtocol
    private let getSelectedModelUseCase: GetSelectedModelUseCaseProtocol
    private var catalogTask: Task<Void, Never>?

    /// Bumped never: a kagent chat's rows report no layout changes of their own.
    var renderedMessageRevision = 0

    /// Unused by an agent chat, which has no edit sheet; the protocol requires them.
    var editingMessage: ChatMessage?
    var editingMessageText = ""

    // MARK: - Init

    init(
        _ viewModel: KagentChatViewModel,
        fetchModelsUseCase: FetchModelsUseCaseProtocol = FetchModelsUseCase(),
        getSelectedModelUseCase: GetSelectedModelUseCaseProtocol = GetSelectedModelUseCase()
    ) {
        self.viewModel = viewModel
        self.fetchModelsUseCase = fetchModelsUseCase
        self.getSelectedModelUseCase = getSelectedModelUseCase
        loadCatalog()
    }

    isolated deinit {
        catalogTask?.cancel()
    }

    private func loadCatalog() {
        catalogTask?.cancel()
        catalogTask = Task { [weak self] in
            guard let self else { return }
            let models = (try? await self.fetchModelsUseCase.execute()) ?? []
            guard !Task.isCancelled else { return }
            self.availableModels = models.filter(\.isChatChoice)
        }
    }

    // MARK: Target and identity

    var chatTarget: ChatTarget? { .agent(viewModel.agent) }

    var navigationTitle: String { viewModel.agent.name }

    var navigationSubtitle: String? { viewModel.agent.id }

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

    var transcriptValue: [ChatTranscriptItem<KagentChatMessage>] {
        KagentChatFeed.transcriptItems(
            for: viewModel.blocks,
            isTurnActive: viewModel.isTurnActive,
            showsDebugDetails: viewModel.showsDebugDetails
        )
    }

    var scrollSnapshot: ChatScrollState.Snapshot { viewModel.scrollSnapshot }

    @ViewBuilder
    func transcriptContent(_ items: [ChatTranscriptItem<KagentChatMessage>]) -> some View {
        if isEmptyChat, viewModel.transcript != .loading, !isTranscriptFailed {
            emptyStateView
        } else {
            populatedTranscriptView(items)
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        ChatEmptyStateView(
            selectedModel: selectedModel,
            conversationStarters: viewModel.conversationStarters,
            isPrivateChat: false,
            isAgentChat: true,
            onSuggestionTapped: { [weak self] suggestion in
                guard let self else { return }
                self.viewModel.send(.draftChanged(suggestion))
                self.viewModel.send(.sendTapped)
            },
            onRefreshStarters: { [weak self] in
                guard let self else { return }
                self.viewModel.conversationStarters = self.viewModel.getConversationStartersUseCase.execute(
                    count: 4,
                    context: .agent(id: self.viewModel.agent.id)
                )
            }
        )
    }

    @ViewBuilder
    private func populatedTranscriptView(_ items: [ChatTranscriptItem<KagentChatMessage>]) -> some View {
        VStack(spacing: ChatTranscriptLayout.messageSpacing) {
            transcriptFailureView
            if viewModel.transcript == .loading {
                ProgressView()
                    .tint(.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(String(localized: "Loading the conversation"))
            }
            if !items.isEmpty {
                ChatTranscriptList(items: items) { _, message in
                    switch message {
                    case .block(let block, let reasoning):
                        if case .a2ui(let batch) = block {
                            KagentA2UISurfaceView(batch: batch, store: self.viewModel.surfaceStore)
                        } else {
                            KagentChatBlockView(
                                block: block, reasoning: reasoning, showsTokenUsage: self.viewModel.showsTokenUsage
                            )
                        }
                    case .checkpoint(let checkpoint, let reasoning):
                        KagentChatCheckpointView(
                            checkpoint: checkpoint, reasoning: reasoning,
                            showsTokenUsage: self.viewModel.showsTokenUsage
                        )
                    }
                }
            }
            if isWaitingForFirstText, !endsWithActiveThinking(items) {
                waitingRow
            }
            if viewModel.isWaitingForAnswer {
                questionRow
            }
        }
        .chatTranscriptColumn()
    }

    func visibleDate(
        in items: [ChatTranscriptItem<KagentChatMessage>],
        visibleIDs: [String]
    ) -> Date? {
        KagentChatFeed.visibleDate(in: items, visibleIDs: visibleIDs)
    }

    func refreshFrozenTranscript(
        frozen: [ChatTranscriptItem<KagentChatMessage>],
        live: [ChatTranscriptItem<KagentChatMessage>]
    ) -> [ChatTranscriptItem<KagentChatMessage>] {
        frozen
    }

    private var isTranscriptFailed: Bool {
        if case .failed = viewModel.transcript { return true }
        return false
    }

    var isStreaming: Bool {
        viewModel.isTurnActive || viewModel.isWaitingForAnswer
    }

    var isEmptyChat: Bool { viewModel.isEmpty }

    /// Whether the feed ends with thinking still under way, which already says the agent is at
    /// work.
    private func endsWithActiveThinking(_ items: [ChatTranscriptItem<KagentChatMessage>]) -> Bool {
        if case .thinking(_, _, true)? = items.last { return true }
        return false
    }

    /// Whether a turn waits for its first text, which keeps the waiting row up.
    private var isWaitingForFirstText: Bool {
        viewModel.isTurnActive && viewModel.streamingBlockID == nil
    }

    // MARK: Composer

    var composerText: String { viewModel.draft }

    func setComposerText(_ text: String) {
        viewModel.send(.draftChanged(text))
    }

    var canSend: Bool { viewModel.canSend }

    func submit() {
        viewModel.send(.sendTapped)
    }

    func stop() {
        viewModel.send(.stopTapped)
    }

    var composerNotice: ChatComposerNotice? {
        if viewModel.isSignedOut {
            return ChatComposerNotice(
                text: String(
                    localized: "Sign in to the kagent server in Settings > Agents to chat with agents."
                ),
                symbolName: "person.crop.circle.badge.exclamationmark",
                failureReason: nil
            )
        }
        guard let notice = viewModel.sessionLifecycleNotice else { return nil }
        return ChatComposerNotice(
            text: notice.text, symbolName: notice.symbolName, failureReason: notice.failureReason
        )
    }

    var composerErrorText: String? { nil }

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
        KagentChatComposerView(
            text: Binding(
                get: { self.viewModel.draft },
                set: { self.viewModel.send(.draftChanged($0)) }
            ),
            // A turn that waits for an answer is not over: Stop ends it.
            isStreaming: viewModel.isTurnActive || viewModel.isWaitingForAnswer,
            isFocused: isFocused,
            onSend: { self.submit() },
            onStop: { self.stop() }
        )
    }

    // MARK: Questions

    var presentedQuestion: UserQuestion? {
        viewModel.isQuestionPresented ? viewModel.currentQuestion : nil
    }

    var presentedQuestionTitle: String {
        guard let progress = viewModel.questionProgress else { return String(localized: "Question") }
        return String(localized: "Question \(progress.number) of \(progress.count)")
    }

    func answerPresentedQuestion(_ values: [String]) {
        viewModel.send(.submitted(values))
    }

    func skipPresentedQuestion() {
        viewModel.send(.skipped)
    }

    func stopPresentedQuestionTurn() {
        viewModel.send(.stopTapped)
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

    var isPickerDisabled: Bool { false }

    // MARK: Options menu

    func optionsMenuActions() -> [ChatView.MenuAction] {
        var actions: [ChatView.MenuAction] = [.newChat]
        if viewModel.mirroredConversation != nil {
            actions.append(.updateMetadata)
        }
        if viewModel.isEmpty {
            actions.append(.regenerateStarters)
        }
        return actions.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    var menuExportedData: Data? { nil }

    var showsOptionsMenuTip: Bool { false }

    func startNewChatInPlace() {
        viewModel.send(.newChatTapped)
    }

    func regenerateStarters() {
        Task { [weak self] in
            guard let self else { return }
            if let replacements = try? await self.viewModel.getConversationStartersUseCase.regenerate(
                context: .agent(id: self.viewModel.agent.id)
            ) {
                if self.viewModel.isEmpty {
                    self.viewModel.conversationStarters = replacements
                }
            }
        }
    }

    func updateMetadata() {
        viewModel.send(.updateMetadataTapped)
    }

    // MARK: Screen plumbing

    var modelViewModel: ChatViewModel? { nil }

    func screenAppeared() {
        viewModel.send(.viewAppeared)
        regenerateStartersIfNeeded()
    }

    private func regenerateStartersIfNeeded() {
        guard viewModel.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            if let replacements = try? await self.viewModel.getConversationStartersUseCase.regenerateIfNeeded(
                context: .agent(id: self.viewModel.agent.id)
            ) {
                if self.viewModel.isEmpty {
                    self.viewModel.conversationStarters = replacements
                }
            }
        }
    }

    func screenDisappeared() {}

    func screenBecameActive() {
        viewModel.send(.sceneBecameActive)
    }

    func screenEnteredBackground() {
        viewModel.send(.sceneEnteredBackground)
    }

    func flushDraftIfNeeded() {}

    func refreshDraft(for changedID: UUID?) {}
}

// MARK: - Transcript rows

extension KagentChatSession {
    /// A session read back while its agent waits for an answer: the way to answer it. A session
    /// that refuses messages offers none, since the server would refuse the answer too.
    private var questionRow: some View {
        HStack(spacing: 8) {
            Label(String(localized: "The agent is waiting for your answer."), systemImage: "questionmark.bubble")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !viewModel.sessionRefusesMessages {
                Button(String(localized: "Answer")) {
                    self.viewModel.send(.answerTapped)
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
        .padding(.leading, ChatTranscriptLayout.avatarInset)
    }

    private var waitingRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 14))
                .foregroundStyle(Color.appAccent)
                .frame(width: 28, height: 28)
                .glassEffect(.regular, in: .circle)
            if viewModel.phase == .cancelling {
                Label(String(localized: "Stopping..."), systemImage: "stop.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(String(localized: "Thinking..."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 28, alignment: .center)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(viewModel.phase == .cancelling
            ? String(localized: "Stopping the agent")
            : String(localized: "Waiting for the agent"))
    }

    @ViewBuilder
    private var transcriptFailureView: some View {
        if case .failed(let message) = viewModel.transcript {
            HStack(spacing: 8) {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(String(localized: "Retry")) {
                    self.viewModel.send(.transcriptRetryTapped)
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
    }
}
