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
    /// The rendered Markdown of a private chat, which goes away with the chat.
    @ObservationIgnored let privateMarkdownCache = RenderedMarkdownCache()
    /// What the title area, menus and picker show. They read this rather than the view model's state, which also
    /// changes with everything the composer does.
    private var screen: ChatScreenState { viewModel.presentation.screen }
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
        screen.selectedModel.map(ChatTarget.model)
    }

    var navigationTitle: String { screen.title }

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

    var isScreenLoading: Bool { screen.isLoading }

    // MARK: Transcript

    var transcriptValue: ChatMessageListState { viewModel.presentation.transcript }

    var scrollSnapshot: ChatScrollState.Snapshot { transcriptValue.scrollSnapshot }

    var liveReply: ChatLiveReply? { viewModel.liveReply }

    func frozenTranscript(_ value: ChatMessageListState) -> ChatMessageListState {
        var state = value
        state.frozenReply = viewModel.liveReply.snapshot
        return state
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

    var isStreaming: Bool { screen.isStreaming }

    var isEmptyChat: Bool { screen.isEmpty }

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

    var todoList: ChatTodoList? { viewModel.presentation.todoList }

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

    var canTogglePrivateChat: Bool { !screen.isLoading && screen.isEmpty }

    func togglePrivateChat() {
        viewModel.setPrivateChat(!viewModel.isPrivateChat)
    }

    // MARK: Picker

    var availableModels: [LLMModel] { screen.availableModels }

    var selectedModel: LLMModel? { screen.selectedModel }

    var isAwaitingModelSelection: Bool { screen.isAwaitingModelSelection }

    var isPickerDisabled: Bool { screen.isPickerDisabled }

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
        guard !screen.isLoading else { return [] }
        guard !screen.isStreaming else { return [.info] }
        var items: [ChatView.MenuAction] = [.info]
        if screen.hasConversation, !screen.isEmpty {
            items.append(.export)
        }
        if !screen.isEmpty {
            items.append(.favourites)
            if screen.hasAttachments {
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

    var menuExportedData: Data? { screen.isStreaming ? nil : screen.exportedData }

    var showsOptionsMenuTip: Bool { screen.hasConversation && !screen.isStreaming }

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
