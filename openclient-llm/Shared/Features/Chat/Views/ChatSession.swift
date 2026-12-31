//
//  ChatSession.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

// MARK: - ChatTarget

/// What a chat talks to: a model of the chat server, or an agent.
enum ChatTarget: Equatable {
    case model(LLMModel)
    case agent(A2AAgentSummary)

    /// The name the picker's label shows for this target.
    var displayName: String {
        switch self {
        case .model(let model): model.displayName
        case .agent(let agent): agent.name
        }
    }

    /// Whether this target is the model: the picker's single checkmark goes on the chat's target,
    /// so a model the chat has left for an agent is not marked.
    func isSelected(_ model: LLMModel) -> Bool {
        if case .model(let selected) = self { return selected.id == model.id }
        return false
    }

    /// Whether this target is the agent the picker lists.
    func isSelected(_ agent: ChatTargetAgent) -> Bool {
        if case .agent(let selected) = self { return selected.id == agent.id }
        return false
    }
}

// MARK: - ChatCapabilities

/// What a chat's target supports. The shell's toolbar and composer read these instead of
/// branching on the kind of chat.
nonisolated struct ChatCapabilities: Equatable {
    /// The composer attaches images and PDFs.
    var supportsAttachments = false
    /// The chat offers a system prompt and model parameters.
    var supportsModelSettings = false
    /// The chat runs its tools on device: MCP, web search, and built-in tools.
    var supportsOnDeviceTools = false
    /// Messages offer edit, regenerate, and fork, and the chat keeps its own export, favourites,
    /// and media gallery.
    var supportsMessageEditing = false
    /// The composer records speech for transcription.
    var supportsAudioRecording = false
    /// Messages show token usage.
    var showsTokenUsage = false
    /// The chat can be private: an empty chat offers the toggle, and a private chat saves nothing.
    var supportsPrivateChat = false
}

// MARK: - ChatComposerNotice

/// A notice that takes the composer's place when the chat cannot offer one.
nonisolated struct ChatComposerNotice: Equatable {
    let text: String
    let symbolName: String
    /// Why something went wrong, the server's own text when it said one.
    let failureReason: String?
}

// MARK: - ChatSession

/// The chat the shell renders. Two adapters wrap the two kinds of chat: one over `ChatViewModel`,
/// driving the chat server's `/v1/chat/completions` with the on-device tool loop, and one over
/// `ChatViewModel` driving its `A2ATurnEngine`, driving an agent over A2A. Neither view model
/// changes beyond what its adapter needs.
@MainActor
protocol ChatSession: AnyObject {
    /// The transcript value the shared scroll view carries: everything the content closure needs.
    associatedtype TranscriptValue: Equatable
    /// The transcript's content, as its provider draws it.
    associatedtype TranscriptContent: View
    /// The composer's controls, as its provider draws them.
    associatedtype ComposerControls: View

    // MARK: Target and identity

    /// What the chat talks to, `nil` while it has no target yet.
    var chatTarget: ChatTarget? { get }
    /// The title the chat's title area shows.
    var navigationTitle: String { get }
    /// The subtitle the title area shows on macOS, when it has one.
    var navigationSubtitle: String? { get }
    /// What the target supports.
    var capabilities: ChatCapabilities { get }
    /// Whether the whole screen is still loading its first state.
    var isScreenLoading: Bool { get }

    // MARK: Transcript

    /// The transcript value the shared scroll view carries.
    var transcriptValue: TranscriptValue { get }
    /// What the shared transcript scroll follows.
    var scrollSnapshot: ChatScrollState.Snapshot { get }
    /// The transcript's content: its rows and whatever surrounds them.
    @ViewBuilder func transcriptContent(
        _ value: TranscriptValue,
        onCustomizationSettingsTapped: (() -> Void)?
    ) -> TranscriptContent
    /// The date of the first dated message among the items in view.
    func visibleDate(in value: TranscriptValue, visibleIDs: [String]) -> Date?
    /// The reply streaming into the transcript, `nil` for a chat whose `transcriptValue` carries it.
    var liveReply: ChatLiveReply? { get }
    /// The transcript as it is right now, live reply included, for a reader who scrolls while it streams.
    func frozenTranscript(_ value: TranscriptValue) -> TranscriptValue
    /// Carries what may change while a reader scrolls through a frozen transcript.
    func refreshFrozenTranscript(frozen: TranscriptValue, live: TranscriptValue) -> TranscriptValue
    /// Whether a response is under way, which replaces Send with Stop.
    var isStreaming: Bool { get }
    /// Whether the chat holds no message yet.
    var isEmptyChat: Bool { get }
    /// Bumped when a row's rendered layout changed after it arrived, so a followed bottom stays
    /// in view.
    var renderedMessageRevision: Int { get }
    /// The message the edit sheet is open on.
    var editingMessage: ChatMessage? { get set }
    /// The edit sheet's text.
    var editingMessageText: String { get set }

    // MARK: Composer

    /// The composer's text.
    var composerText: String { get }
    /// Replaces the composer's text.
    func setComposerText(_ text: String)
    /// Sends the composer's text.
    func submit()
    /// Ends the response under way.
    func stop()
    /// What sits where the composer would when the chat cannot offer one.
    var composerNotice: ChatComposerNotice? { get }
    /// Text the composer shows as an error banner above its controls.
    var composerErrorText: String? { get }
    /// The checklist the agent is working through, pinned above the composer; `nil` while there is none.
    var todoList: ChatTodoList? { get }
    /// The composer's controls, as its provider draws them.
    @ViewBuilder func composerControls(
        showImagePicker: Binding<Bool>,
        showDocumentPicker: Binding<Bool>,
        showCameraPicker: Binding<Bool>,
        showImageFilePicker: Binding<Bool>,
        showActions: Binding<Bool>,
        showMCPSheet: Binding<Bool>,
        isFocused: FocusState<Bool>.Binding
    ) -> ComposerControls

    // MARK: Questions

    /// The question the chat presents now, when a turn waits on one.
    var presentedQuestion: UserQuestion? { get }
    /// The title of the question on screen, naming its place among several.
    var presentedQuestionTitle: String { get }
    /// Answers the question on screen with the values given.
    func answerPresentedQuestion(_ values: [String])
    /// Skips the question on screen.
    func skipPresentedQuestion()
    /// Stops the run of the turn the question belongs to.
    func stopPresentedQuestionTurn()

    // MARK: Private chat

    /// Whether the chat is private, which only a model chat can be.
    var isPrivateChat: Bool { get }
    /// Whether the private state can still change: before the first message is sent.
    var canTogglePrivateChat: Bool { get }
    /// Toggles the private state.
    func togglePrivateChat()

    // MARK: Picker

    /// The chat server's models, for the picker's Models section.
    var availableModels: [LLMModel] { get }
    /// The model the picker marks as selected, `nil` while the chat waits for a choice.
    var selectedModel: LLMModel? { get }
    /// Whether the chat's model choice is still awaiting the user.
    var isAwaitingModelSelection: Bool { get }
    /// Whether the picker is refused while the chat is busy, loading, or already has messages.
    var isPickerDisabled: Bool { get }

    // MARK: Options menu

    /// The read-only metadata projected for the shared session info sheet.
    var sessionInfo: SessionInfo? { get }
    /// The options menu's actions, in the order they show.
    func optionsMenuActions() -> [ChatView.MenuAction]
    /// The exported conversation data for the menu's share action, `nil` while it would be stale.
    var menuExportedData: Data? { get }
    /// Whether the options menu's tip is eligible.
    var showsOptionsMenuTip: Bool { get }
    /// Empties the chat in place, for the agent chat's New Chat.
    func startNewChatInPlace()
    /// Whether customization regeneration is under way.
    var isRegeneratingCustomization: Bool { get }
    /// Regenerates the starter pool and eligible metadata for the current target context.
    func regenerateCustomization()

    // MARK: Screen plumbing

    /// The view model behind the chat when it is a model chat, so the shell can wire the surfaces
    /// only a model chat has.
    var modelViewModel: ChatViewModel? { get }
    /// The chat's screen appeared.
    func screenAppeared()
    /// The chat's screen went away.
    func screenDisappeared()
    /// The app came back to the foreground.
    func screenBecameActive()
    /// The app left the foreground.
    func screenEnteredBackground()
    /// Flushes the draft when the scene leaves the active phase, for the chats that persist one.
    func flushDraftIfNeeded()
    /// Refreshes the draft after another window of the same chat changed it.
    func refreshDraft(for changedID: UUID?)
}

extension ChatSession {
    var liveReply: ChatLiveReply? { nil }
    func frozenTranscript(_ value: TranscriptValue) -> TranscriptValue { value }
    var isRegeneratingCustomization: Bool { false }
    func regenerateCustomization() {}
}

// MARK: - AnyChatSession

/// The chat the shell renders, as either of its two adapters. The shell switches on it to render
/// both kinds of chat through one generic body, and reads the members both adapters share through
/// it.
enum AnyChatSession {
    case model(ModelChatSession)
    case agent(AgentChatSession)

    var modelSession: ModelChatSession? {
        if case .model(let session) = self { return session }
        return nil
    }

    var agentSession: AgentChatSession? {
        if case .agent(let session) = self { return session }
        return nil
    }

    var chatTarget: ChatTarget? {
        switch self {
        case .model(let session): session.chatTarget
        case .agent(let session): session.chatTarget
        }
    }

    var navigationTitle: String {
        switch self {
        case .model(let session): session.navigationTitle
        case .agent(let session): session.navigationTitle
        }
    }

    var navigationSubtitle: String? {
        switch self {
        case .model(let session): session.navigationSubtitle
        case .agent(let session): session.navigationSubtitle
        }
    }

    var capabilities: ChatCapabilities {
        switch self {
        case .model(let session): session.capabilities
        case .agent(let session): session.capabilities
        }
    }

    var isScreenLoading: Bool {
        switch self {
        case .model(let session): session.isScreenLoading
        case .agent(let session): session.isScreenLoading
        }
    }

    var scrollSnapshot: ChatScrollState.Snapshot {
        switch self {
        case .model(let session): session.scrollSnapshot
        case .agent(let session): session.scrollSnapshot
        }
    }

    var isStreaming: Bool {
        switch self {
        case .model(let session): session.isStreaming
        case .agent(let session): session.isStreaming
        }
    }

    var isEmptyChat: Bool {
        switch self {
        case .model(let session): session.isEmptyChat
        case .agent(let session): session.isEmptyChat
        }
    }

    var renderedMessageRevision: Int {
        switch self {
        case .model(let session): session.renderedMessageRevision
        case .agent(let session): session.renderedMessageRevision
        }
    }

    var editingMessage: ChatMessage? {
        get {
            switch self {
            case .model(let session): session.editingMessage
            case .agent(let session): session.editingMessage
            }
        }
        set {
            switch self {
            case .model(let session): session.editingMessage = newValue
            case .agent(let session): session.editingMessage = newValue
            }
        }
    }

    var editingMessageText: String {
        get {
            switch self {
            case .model(let session): session.editingMessageText
            case .agent(let session): session.editingMessageText
            }
        }
        set {
            switch self {
            case .model(let session): session.editingMessageText = newValue
            case .agent(let session): session.editingMessageText = newValue
            }
        }
    }

    var composerText: String {
        switch self {
        case .model(let session): session.composerText
        case .agent(let session): session.composerText
        }
    }

    func setComposerText(_ text: String) {
        switch self {
        case .model(let session): session.setComposerText(text)
        case .agent(let session): session.setComposerText(text)
        }
    }

    func submit() {
        switch self {
        case .model(let session): session.submit()
        case .agent(let session): session.submit()
        }
    }

    func stop() {
        switch self {
        case .model(let session): session.stop()
        case .agent(let session): session.stop()
        }
    }

    var composerNotice: ChatComposerNotice? {
        switch self {
        case .model(let session): session.composerNotice
        case .agent(let session): session.composerNotice
        }
    }

    var composerErrorText: String? {
        switch self {
        case .model(let session): session.composerErrorText
        case .agent(let session): session.composerErrorText
        }
    }

    var presentedQuestion: UserQuestion? {
        switch self {
        case .model(let session): session.presentedQuestion
        case .agent(let session): session.presentedQuestion
        }
    }

    var presentedQuestionTitle: String {
        switch self {
        case .model(let session): session.presentedQuestionTitle
        case .agent(let session): session.presentedQuestionTitle
        }
    }

    func answerPresentedQuestion(_ values: [String]) {
        switch self {
        case .model(let session): session.answerPresentedQuestion(values)
        case .agent(let session): session.answerPresentedQuestion(values)
        }
    }

    func skipPresentedQuestion() {
        switch self {
        case .model(let session): session.skipPresentedQuestion()
        case .agent(let session): session.skipPresentedQuestion()
        }
    }

    func stopPresentedQuestionTurn() {
        switch self {
        case .model(let session): session.stopPresentedQuestionTurn()
        case .agent(let session): session.stopPresentedQuestionTurn()
        }
    }

    var isPrivateChat: Bool {
        switch self {
        case .model(let session): session.isPrivateChat
        case .agent(let session): session.isPrivateChat
        }
    }

    var canTogglePrivateChat: Bool {
        switch self {
        case .model(let session): session.canTogglePrivateChat
        case .agent(let session): session.canTogglePrivateChat
        }
    }

    func togglePrivateChat() {
        switch self {
        case .model(let session): session.togglePrivateChat()
        case .agent(let session): session.togglePrivateChat()
        }
    }

    var availableModels: [LLMModel] {
        switch self {
        case .model(let session): session.availableModels
        case .agent(let session): session.availableModels
        }
    }

    var selectedModel: LLMModel? {
        switch self {
        case .model(let session): session.selectedModel
        case .agent(let session): session.selectedModel
        }
    }

    var isAwaitingModelSelection: Bool {
        switch self {
        case .model(let session): session.isAwaitingModelSelection
        case .agent(let session): session.isAwaitingModelSelection
        }
    }

    var isPickerDisabled: Bool {
        switch self {
        case .model(let session): session.isPickerDisabled
        case .agent(let session): session.isPickerDisabled
        }
    }

    var sessionInfo: SessionInfo? {
        switch self {
        case .model(let session): session.sessionInfo
        case .agent(let session): session.sessionInfo
        }
    }

    func optionsMenuActions() -> [ChatView.MenuAction] {
        switch self {
        case .model(let session): session.optionsMenuActions()
        case .agent(let session): session.optionsMenuActions()
        }
    }

    var menuExportedData: Data? {
        switch self {
        case .model(let session): session.menuExportedData
        case .agent(let session): session.menuExportedData
        }
    }

    var showsOptionsMenuTip: Bool {
        switch self {
        case .model(let session): session.showsOptionsMenuTip
        case .agent(let session): session.showsOptionsMenuTip
        }
    }

    func startNewChatInPlace() {
        switch self {
        case .model(let session): session.startNewChatInPlace()
        case .agent(let session): session.startNewChatInPlace()
        }
    }

    var isRegeneratingCustomization: Bool {
        switch self {
        case .model(let session): session.isRegeneratingCustomization
        case .agent(let session): session.isRegeneratingCustomization
        }
    }

    func regenerateCustomization() {
        switch self {
        case .model(let session): session.regenerateCustomization()
        case .agent(let session): session.regenerateCustomization()
        }
    }

    var modelViewModel: ChatViewModel? {
        switch self {
        case .model(let session): session.modelViewModel
        case .agent(let session): session.modelViewModel
        }
    }

    func screenAppeared() {
        switch self {
        case .model(let session): session.screenAppeared()
        case .agent(let session): session.screenAppeared()
        }
    }

    func screenDisappeared() {
        switch self {
        case .model(let session): session.screenDisappeared()
        case .agent(let session): session.screenDisappeared()
        }
    }

    func screenBecameActive() {
        switch self {
        case .model(let session): session.screenBecameActive()
        case .agent(let session): session.screenBecameActive()
        }
    }

    func screenEnteredBackground() {
        switch self {
        case .model(let session): session.screenEnteredBackground()
        case .agent(let session): session.screenEnteredBackground()
        }
    }

    func flushDraftIfNeeded() {
        switch self {
        case .model(let session): session.flushDraftIfNeeded()
        case .agent(let session): session.flushDraftIfNeeded()
        }
    }

    func refreshDraft(for changedID: UUID?) {
        switch self {
        case .model(let session): session.refreshDraft(for: changedID)
        case .agent(let session): session.refreshDraft(for: changedID)
        }
    }
}
