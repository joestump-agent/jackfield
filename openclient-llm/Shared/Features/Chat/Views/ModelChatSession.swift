//
//  ModelChatSession.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit

// MARK: - ModelChatSession

/// The chat shell's adapter over `ChatViewModel`: a chat with the chat server's models over
/// `/v1/chat/completions`, with the on-device tool loop. The view model does not change beyond
/// what this adapter needs.
@Observable
@MainActor
final class ModelChatSession: @MainActor ChatSession {
    // MARK: - Properties

    let viewModel: ChatViewModel
    /// The message the edit sheet is open on.
    var editingMessage: ChatMessage?
    /// The edit sheet's text.
    var editingMessageText: String = ""
    /// Bumped when a row's rendered layout changed after it arrived, so a followed bottom stays
    /// in view.
    var renderedMessageRevision = 0
    /// Model sessions share this set so switching targets cannot start a second model-pool run.
    private static var startersRegenerationsInFlight: Set<CustomizationStarterContext> = []
    @ObservationIgnored private var customizationModelObservationTask: Task<Void, Never>?

    // MARK: - Init

    init(_ viewModel: ChatViewModel) {
        self.viewModel = viewModel
        viewModel.onChatLoaded = { [weak self] in
            self?.regenerateStartersIfNeeded()
        }
        customizationModelObservationTask = Task { [weak self] in
            let notifications = NotificationCenter.default
                .notifications(named: .customizationModelDidChange)
            for await _ in notifications {
                guard let self else { return }
                self.regenerateStartersIfNeeded()
            }
        }
    }

    isolated deinit {
        customizationModelObservationTask?.cancel()
    }

    // MARK: Target and identity

    var chatTarget: ChatTarget? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return loadedState.selectedModel.map(ChatTarget.model)
    }

    var navigationTitle: String {
        guard case .loaded(let loadedState) = viewModel.state else { return "" }
        if let title = loadedState.conversation?.title, !title.isEmpty { return title }
        guard let firstUserMessage = loadedState.messages.first(where: { $0.role == .user }) else {
            return ""
        }
        return String(firstUserMessage.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
    }

    var navigationSubtitle: String? { nil }

    var capabilities: ChatCapabilities {
        ChatCapabilities(
            supportsAttachments: true,
            supportsModelSettings: true,
            supportsOnDeviceTools: true,
            supportsMessageEditing: true,
            supportsAudioRecording: true,
            showsTokenUsage: true,
            supportsPrivateChat: true
        )
    }

    var isScreenLoading: Bool { viewModel.state == .loading }

    // MARK: Transcript

    var transcriptValue: ChatMessageListState {
        guard case .loaded(let loadedState) = viewModel.state else {
            return ChatMessageListState(loadedState: ChatViewModel.LoadedState())
        }
        return ChatMessageListState(loadedState: loadedState, activeID: viewModel.activeAssistantMessageId)
    }

    var scrollSnapshot: ChatScrollState.Snapshot {
        guard case .loaded(let loadedState) = viewModel.state else {
            return ChatScrollState.Snapshot(sessionId: "", lastMessageId: nil, responseRevision: 0)
        }
        return ChatScrollState.Snapshot(loadedState: loadedState)
    }

    @ViewBuilder
    func transcriptContent(
        _ value: ChatMessageListState,
        onCustomizationSettingsTapped: (() -> Void)?
    ) -> some View {
        if value.messages.isEmpty {
            ChatEmptyStateView(
                selectedModel: value.selectedModel,
                conversationStarters: value.conversationStarters,
                isPrivateChat: viewModel.isPrivateChat,
                isCustomizationModelSet: viewModel.settingsManager.getSelectedCustomizationModelId() != nil,
                onSuggestionTapped: { self.viewModel.send(.suggestionTapped($0)) },
                onRefreshStarters: { [weak self] in
                    guard let self else { return }
                    if case .loaded(var loadedState) = self.viewModel.state {
                        loadedState.conversationStarters = self.viewModel.getConversationStartersUseCase.execute(
                            count: 4,
                            context: .model
                        )
                        self.viewModel.state = .loaded(loadedState)
                    }
                },
                onCustomizationSettingsTapped: onCustomizationSettingsTapped
            )
        } else {
            messagesList(value)
        }
    }

    func visibleDate(in value: ChatMessageListState, visibleIDs: [String]) -> Date? {
        value.visibleDate(visibleIDs)
    }

    func refreshFrozenTranscript(
        frozen: ChatMessageListState,
        live: ChatMessageListState
    ) -> ChatMessageListState {
        var state = frozen
        state.speechPlayback = live.speechPlayback
        return state
    }

    var isStreaming: Bool {
        guard case .loaded(let loadedState) = viewModel.state else { return false }
        return loadedState.isStreaming
    }

    var isEmptyChat: Bool {
        guard case .loaded(let loadedState) = viewModel.state else { return true }
        return loadedState.messages.isEmpty
    }

    // MARK: Composer

    var composerText: String { viewModel.composerText }

    func setComposerText(_ text: String) {
        guard case .loaded(let loadedState) = viewModel.state else { return }
        viewModel.editComposerText(text, for: loadedState.chatID)
    }

    var canSend: Bool {
        guard case .loaded(let loadedState) = viewModel.state else { return false }
        // The composer text leads the loaded state's: keystrokes land in the view model's
        // editing text first and reach inputText when the draft flush commits or a send starts.
        let hasText = !viewModel.composerText
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return loadedState.selectedModel != nil
            && (hasText || !loadedState.pendingAttachments.isEmpty)
    }

    func submit() {
        viewModel.send(.sendTapped)
    }

    func stop() {
        viewModel.send(.stopStreamingTapped)
    }

    var composerNotice: ChatComposerNotice? { nil }

    var composerErrorText: String? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return loadedState.errorMessage
    }

    var todoList: ChatTodoList? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return ChatTodoList.current(messages: loadedState.messages, liveCalls: loadedState.liveAgentToolCalls)
    }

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
        if case .loaded(let loadedState) = viewModel.state {
            if let path = loadedState.attachedWorkspacePath {
                HStack {
                    attachedWorkspaceChip(
                        path: path,
                        isLocked: !loadedState.canChangeAttachedWorkspace,
                        isMissing: loadedState.attachedWorkspace == nil,
                        hasInstructions: loadedState.workspaceInstructions?.text != nil,
                        onRemove: { self.viewModel.send(.codingFolderAttached(nil)) }
                    )
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            modelUnavailableHint(loadedState)
            attachmentPreview(loadedState.pendingAttachments, send: { self.viewModel.send($0) })
            ChatInputBarView(
                showImagePicker: showImagePicker,
                showDocumentPicker: showDocumentPicker,
                showCameraPicker: showCameraPicker,
                state: ChatInputBarState(loadedState: loadedState),
                inputText: Binding(
                    get: { self.viewModel.composerText },
                    set: { [chatID = loadedState.chatID] in self.viewModel.editComposerText($0, for: chatID) }
                ),
                onSend: {
                    self.submit()
                    showActions.wrappedValue = false
                },
                onStopStreaming: { self.stop() },
                onStartRecording: { self.viewModel.send(.startRecordingTapped) },
                onStopRecording: { self.viewModel.send(.stopRecordingTapped) },
                onCancelRecording: { self.viewModel.send(.cancelRecordingTapped) },
                onWebSearchToggled: { self.viewModel.send(.webSearchToggled) },
                onMCPButtonTapped: {
                    showMCPSheet.wrappedValue = true
                    self.viewModel.send(.mcpButtonTapped)
                    showActions.wrappedValue = false
                },
                onItemsPasted: {
                    AppTips.chatAttachments.invalidate(reason: .actionPerformed)
                    self.viewModel.send(.itemsPasted($0))
                },
                onAttachFolder: { self.chooseAttachedFolder() },
                showActions: showActions,
                showImageFilePicker: showImageFilePicker
            )
        }
    }

    /// Asks for the folder the chat's coding tools work in. Only the direct-download Mac app has the
    /// picker, and there the chat takes the chosen folder unless the user cancels.
    private func chooseAttachedFolder() {
#if os(macOS)
        Task {
            guard let url = await DesktopWorkspacePicker.chooseFolder() else { return }
            viewModel.send(.codingFolderAttached(url))
        }
#endif
    }

    // MARK: Questions

    var presentedQuestion: UserQuestion? {
        viewModel.userQuestionCoordinator.pendingQuestion
    }

    var presentedQuestionTitle: String { String(localized: "Question") }

    func answerPresentedQuestion(_ values: [String]) {
        guard let question = presentedQuestion else { return }
        viewModel.send(.userQuestionSubmitted(questionId: question.id, text: values.joined(separator: "\n")))
    }

    func skipPresentedQuestion() {
        guard let question = presentedQuestion else { return }
        viewModel.send(.userQuestionDismissed(questionId: question.id))
    }

    func stopPresentedQuestionTurn() {
        viewModel.send(.stopStreamingTapped)
    }

    // MARK: Private chat

    var isPrivateChat: Bool { viewModel.isPrivateChat }

    var canTogglePrivateChat: Bool { viewModel.canTogglePrivateChat }

    func togglePrivateChat() {
        viewModel.setPrivateChat(!viewModel.isPrivateChat)
    }

    // MARK: Picker

    var availableModels: [LLMModel] {
        guard case .loaded(let loadedState) = viewModel.state else { return [] }
        return loadedState.availableModels
    }

    var selectedModel: LLMModel? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return loadedState.selectedModel
    }

    var isAwaitingModelSelection: Bool {
        guard case .loaded(let loadedState) = viewModel.state else { return false }
        return loadedState.awaitingModelSelection
    }

    var isPickerDisabled: Bool {
        guard case .loaded(let loadedState) = viewModel.state else { return true }
        return !loadedState.messages.isEmpty || loadedState.isStreaming || loadedState.isRecording
            || loadedState.isStartingRecording || loadedState.isTranscribing
    }

    // MARK: Options menu

    var sessionInfo: SessionInfo? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        let configuration = viewModel.activeModelConfiguration
            ?? viewModel.effectiveModelConfiguration(for: loadedState)
        return SessionInfoProjection.model(input: ModelSessionInfoInput(
            localID: loadedState.conversation?.id ?? loadedState.pendingSessionId,
            conversation: loadedState.conversation,
            messages: loadedState.messages,
            selectedModel: loadedState.selectedModel,
            storedModelID: loadedState.conversation?.modelId ?? "",
            configuration: configuration,
            contextUsage: loadedState.contextUsage,
            showsTokenUsage: loadedState.showTokenUsage,
            isPrivate: viewModel.isPrivateChat
        ))
    }

    func optionsMenuActions() -> [ChatView.MenuAction] {
        guard case .loaded(let loadedState) = viewModel.state else { return [] }
        guard !loadedState.isStreaming else { return [.info] }
        var items: [ChatView.MenuAction] = [.info]
        if loadedState.conversation != nil, !loadedState.messages.isEmpty {
            items.append(.export)
        }
        if !loadedState.messages.isEmpty {
            items.append(.favourites)
            if loadedState.messages.contains(where: { !$0.attachments.isEmpty }) {
                items.append(.mediaFiles)
            }
        }
        items.append(.modelParameters)
        items.append(.systemPrompt)
        if !viewModel.isPrivateChat {
            items.append(.regenerateCustomization)
        }
        return items.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    var menuExportedData: Data? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return loadedState.isStreaming ? nil : loadedState.exportedData
    }

    var showsOptionsMenuTip: Bool {
        guard case .loaded(let loadedState) = viewModel.state else { return false }
        return loadedState.conversation != nil && !loadedState.isStreaming
    }

    func startNewChatInPlace() {}

    var isRegeneratingCustomization: Bool { viewModel.isRegeneratingCustomization }

    func regenerateCustomization() {
        viewModel.send(.regenerateCustomizationTapped)
    }

    // MARK: Screen plumbing

    var modelViewModel: ChatViewModel? { viewModel }

    func screenAppeared() {
        viewModel.send(.viewAppeared)
        regenerateStartersIfNeeded()
    }

    func reevaluateStarters() {
        regenerateStartersIfNeeded()
    }

    private func regenerateStartersIfNeeded() {
        guard case .loaded(let loadedState) = viewModel.state,
              loadedState.messages.isEmpty,
              !viewModel.isPrivateChat else { return }
        let context = CustomizationStarterContext.model
        guard viewModel.getConversationStartersUseCase.isStaleOrMissing(context: context),
              !Self.startersRegenerationsInFlight.contains(context) else { return }
        Self.startersRegenerationsInFlight.insert(context)
        Task { [weak self] in
            defer { Self.startersRegenerationsInFlight.remove(context) }
            guard let self else { return }
            if let replacements = try? await self.viewModel.getConversationStartersUseCase.regenerateIfNeeded(
                context: context
            ) {
                if case .loaded(var loadedState) = self.viewModel.state, loadedState.messages.isEmpty {
                    loadedState.conversationStarters = replacements
                    self.viewModel.state = .loaded(loadedState)
                }
            }
        }
    }

    func screenDisappeared() {
        viewModel.send(.viewDisappeared)
    }

    func screenBecameActive() {}

    func screenEnteredBackground() {}

    func flushDraftIfNeeded() {
        viewModel.flushDraft()
    }

    func refreshDraft(for changedID: UUID?) {
        viewModel.refreshDraft(for: changedID)
    }
}

// MARK: - Composer hint

private extension ModelChatSession {
    /// Says why Send is off while no model is ready. The error banner already says it while it shows.
    @ViewBuilder
    func modelUnavailableHint(_ loadedState: ChatViewModel.LoadedState) -> some View {
        if loadedState.errorMessage == nil, let reason = loadedState.modelUnavailableReason {
            Label(reason, systemImage: loadedState.isModelCatalogPending ? "hourglass" : "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
    }
}

// MARK: - Messages

extension ModelChatSession {
    /// The transcript's rows as the message list shows them, with the message actions a model
    /// chat supports.
    func messagesList(_ state: ChatMessageListState) -> some View {
        let tipMessageId = state.messages.last {
            $0.role == .assistant && !$0.content.isEmpty && ($0.toolCalls?.isEmpty ?? true)
        }?.id
        let lastMessageId = state.messages.last?.id
        let canReattachImages = !state.isStreaming && state.canAttachImages

        return ChatTranscriptList(items: state.items) { _, message in
            let isLast = message.id == lastMessageId
            let isStreamingMsg = state.isStreaming && isLast && message.role == .assistant
            let tracksLayout = isLast || message.role == .user
            MessageBubbleView(
                message: message,
                blocksRemoteImages: state.blocksRemoteImages,
                isStreaming: isStreamingMsg,
                speechPlayback: state.speechPlayback.messageID == message.id ? state.speechPlayback : .idle,
                hasTTS: state.hasTTS && state.generatingMessageID != message.id,
                showTokenUsage: state.showTokenUsage,
                isLastMessage: isLast,
                isInterruptedRetryEnabled: state.canRetryInterruptedResponse,
                isRunningTool: isLast && state.isRunningTool,
                showsMessageActionsTip: message.id == tipMessageId && !state.isStreaming,
                onSpeakTapped: { self.viewModel.send(.speakMessageTapped(message)) },
                onStopSpeakingTapped: { self.viewModel.send(.stopSpeakingTapped(message.id)) },
                onPauseSpeakingTapped: { self.viewModel.send(.pauseSpeakingTapped(message.id)) },
                onResumeSpeakingTapped: { self.viewModel.send(.resumeSpeakingTapped(message.id)) },
                onEditTapped: message.role == .user && state.selectedModel != nil ? { self.edit(message) } : nil,
                onRegenerateTapped: (message.role == .assistant && isLast && state.selectedModel != nil) ? {
                    self.regenerateResponse(for: message)
                } : nil,
                onForkTapped: state.canFork ? {
                    self.viewModel.send(.forkFromMessage(message.id))
                } : nil,
                onFavouriteTapped: { self.viewModel.send(.toggleFavourite(message.id)) },
                onImageReattached: canReattachImages ? {
                    self.viewModel.send(.imageReattached(messageId: message.id, attachmentId: $0))
                } : nil,
                onLayoutChanged: tracksLayout ? { self.renderedMessageRevision += 1 } : nil
            )
        }
        .chatTranscriptColumn()
    }

    private func edit(_ message: ChatMessage) {
        guard case .loaded = viewModel.state else { return }
        editingMessage = message
        editingMessageText = message.content
    }

    private func regenerateResponse(for message: ChatMessage) {
        if message.isInterruptedResponse {
            viewModel.send(.retryInterruptedResponse(message.id))
        } else {
            viewModel.send(.regenerateLastResponse)
        }
    }
}
