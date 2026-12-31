//
//  ChatView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Combine
import SwiftUI
import TipKit

/// The one chat screen. It renders either kind of chat through a `ChatSession`: a model chat over
/// the chat server's `/v1/chat/completions`, or an agent chat over kagent's A2A. Its toolbar and
/// composer read the session's capabilities instead of branching on the kind of chat.
struct ChatView: View {
    // MARK: - Properties

    /// The chat the shell renders: a model chat over the chat server, or an agent chat over
    /// kagent. Both render through one generic body.
    @State var session: AnyChatSession
    @Environment(\.scenePhase) var scenePhase
    @State var showSystemPromptSheet: Bool = false
    @State var showSessionInfoSheet: Bool = false
    @State var showModelParametersSheet: Bool = false
    @State var showFavouritesSheet: Bool = false
    @State var showMediaGallery: Bool = false
    @State var scrollToMessageId: String?
    @State var showImagePicker: Bool = false
    @State var showDocumentPicker: Bool = false
    @State var showCameraPicker: Bool = false
    @State var showImageFilePicker: Bool = false
    @State var showMCPSheet: Bool = false
    @State var showActions: Bool = false
    @State var showsAllTodos: Bool = false
    /// Bumped when the pinned checklist changes height, so a followed bottom stays in view.
    @State var todoPanelRevision = 0
    @State var pendingModelSwitch: PendingModelSwitch?
    @FocusState var composerIsFocused: Bool
    /// The Agents section of the target picker, read from the signed-in kagent server.
    @State var pickerAgents = ChatTargetAgentsModel()

    private let conversationInput: ChatConversationInput?
    var shareItem: ShareExtensionItem?
    var urlSchemeText: String?
    var onConversationUpdated: (() -> Void)?
    var onForkCreated: ((Conversation) -> Void)?
    var onShareItemProcessed: (() -> Void)?
    var onURLSchemeTextProcessed: (() -> Void)?
    /// Opens the drawer of chats, shown as the leading toolbar button. `nil` hides the button.
    var onOpenDrawer: (() -> Void)?
    /// Opens Customization in the app's existing Settings presentation.
    var onCustomizationSettingsTapped: (() -> Void)?
    var isMenuBarPresentation: Bool
    var presentsMCPAuthorization: Bool
    /// The owner of the open agent chats, which keeps agent chats built here and by the target
    /// picker under one roof: one chat per context, the stream cap, and the releases. `nil` for
    /// the presentations that own no root, such as previews.
    var agentChatsOwner: A2AOpenChatsViewModel?
    /// Tells the root that the picker moved this chat to another kind of chat, so the root opens
    /// the chat the shell now shows. `nil` where the shell is the whole presentation, which keeps
    /// the switch to itself.
    var onTargetSwitched: ((ChatTargetSwitchOpenedChat) -> Void)?
    /// A drawer request waiting for this conversation's session to finish loading.
    var customizationRegenerationConversationID: UUID?
    var onCustomizationRegenerationConsumed: (() -> Void)?
    @State private var handledRegenerationRequest = false

    // MARK: - Init

    /// - parameter agent: The agent the chat talks to, which the agent store must hold: its card
    ///   is what the agent's repository is built from. With one, the chat is an agent chat and
    ///   `agentSession` reopens one of its earlier sessions; without, or for an agent the store no
    ///   longer holds, it is a model chat.
    /// - parameter modelChat: The model chat the root's `ModelChatOwner` holds, rendered as it is.
    ///   Without it, or one of the other chats, each call to this initializer makes a chat of its
    ///   own, which only the first one uses.
    /// - parameter agentChat: An agent chat the owner of the open chats already holds, which the
    ///   shell renders as it is so the same chat is the one when it is opened again.
    init(
        conversation: Conversation? = nil,
        initialFolderID: UUID? = nil,
        isPrivateChat: Bool = false,
        shareItem: ShareExtensionItem? = nil,
        urlSchemeText: String? = nil,
        isMenuBarPresentation: Bool = false,
        presentsMCPAuthorization: Bool = true,
        viewModel: ChatViewModel? = nil,
        modelChat: ModelChatSession? = nil,
        agent: A2AAgentSummary? = nil,
        agentSession: A2AContextSummary? = nil,
        agentChat: AgentChatSession? = nil,
        onConversationUpdated: (() -> Void)? = nil,
        onForkCreated: ((Conversation) -> Void)? = nil,
        onShareItemProcessed: (() -> Void)? = nil,
        onURLSchemeTextProcessed: (() -> Void)? = nil,
        onOpenDrawer: (() -> Void)? = nil,
        onCustomizationSettingsTapped: (() -> Void)? = nil,
        agentChatsOwner: A2AOpenChatsViewModel? = nil,
        onTargetSwitched: ((ChatTargetSwitchOpenedChat) -> Void)? = nil,
        customizationRegenerationConversationID: UUID? = nil,
        onCustomizationRegenerationConsumed: (() -> Void)? = nil
    ) {
        if let agentChat {
            _session = State(initialValue: .agent(agentChat))
        } else if let modelChat {
            _session = State(initialValue: .model(modelChat))
        } else if let agent,
                  let engine = Self.agentEngine(for: agent, session: agentSession, conversation: conversation) {
            let chat = viewModel ?? ChatViewModel(conversation: conversation, turnEngine: engine)
            _session = State(initialValue: .agent(AgentChatSession(chat, engine: engine, agent: agent)))
        } else {
            let chat = viewModel ?? ChatViewModel(
                conversation: conversation,
                initialFolderID: shareItem == nil && urlSchemeText == nil && !isMenuBarPresentation
                    ? initialFolderID : nil,
                isPrivateChat: isPrivateChat
            )
            _session = State(initialValue: .model(ModelChatSession(chat)))
        }
        conversationInput = conversation.map(ChatConversationInput.init)
        self.shareItem = shareItem
        self.urlSchemeText = urlSchemeText
        self.isMenuBarPresentation = isMenuBarPresentation
        self.presentsMCPAuthorization = presentsMCPAuthorization
        self.onConversationUpdated = onConversationUpdated
        self.onForkCreated = onForkCreated
        self.onShareItemProcessed = onShareItemProcessed
        self.onURLSchemeTextProcessed = onURLSchemeTextProcessed
        self.onOpenDrawer = onOpenDrawer
        self.onCustomizationSettingsTapped = onCustomizationSettingsTapped
        self.agentChatsOwner = agentChatsOwner
        self.onTargetSwitched = onTargetSwitched
        self.customizationRegenerationConversationID = customizationRegenerationConversationID
        self.onCustomizationRegenerationConsumed = onCustomizationRegenerationConsumed
    }
    /// The turn engine of an agent chat opened here: the agent's repository is built from its
    /// saved card, the way every agent chat's is. An agent the store no longer holds has nothing
    /// to reach it, so the chat is not opened on it.
    @MainActor
    private static func agentEngine(
        for agent: A2AAgentSummary, session: A2AContextSummary?, conversation: Conversation?
    ) -> A2ATurnEngine? {
        let store = A2AAgentStore.shared
        guard let record = store.listAgents().record(named: agent.id) else { return nil }
        return A2ATurnEngine(
            agent: agent, session: session, conversation: conversation,
            a2aRepository: store.repository(for: record),
            isSignedIn: { store.isSignedIn(record) }
        )
    }

    // MARK: - View

    var body: some View {
        sessionBody
            // The session on screen is the one that says which agent chat is visible: the picker
            // can move it off the conversation this view was opened with.
            .onChange(of: session.agentSession.map { ObjectIdentifier($0.viewModel) }, initial: true) {
                agentChatsOwner?.markVisible(session.agentSession)
            }
            .onChange(of: customizationRegenerationConversationID, initial: true) { _, _ in
                handledRegenerationRequest = false
                handleCustomizationRegenerationRequest()
            }
            .onChange(of: session.isScreenLoading) { _, _ in
                handleCustomizationRegenerationRequest()
            }
            .onChange(of: session.chatTarget) { _, _ in
                session.modelSession?.reevaluateStarters()
            }
            .sheet(isPresented: $showSessionInfoSheet) {
                if let info = session.sessionInfo {
                    SessionInfoView(info: info)
                }
            }
    }

    private func handleCustomizationRegenerationRequest() {
        guard let conversationID = customizationRegenerationConversationID,
              !handledRegenerationRequest,
              conversationInput?.conversation.id == conversationID,
              !session.isScreenLoading else { return }
        handledRegenerationRequest = true
        session.regenerateCustomization()
        onCustomizationRegenerationConsumed?()
    }

    @ViewBuilder
    private var sessionBody: some View {
        switch session {
        case .model(let modelSession):
            platformBody(modelSession)
                .mcpToolAuthorizationPresentation(
                    viewModel: modelSession.viewModel,
                    compact: isMenuBarPresentation,
                    isEnabled: presentsMCPAuthorization
                )
                .userQuestionPresentation(
                    viewModel: modelSession.viewModel,
                    compact: isMenuBarPresentation,
                    isEnabled: presentsMCPAuthorization
                )
        case .agent(let agentSession):
            platformBody(agentSession)
                .onChange(of: agentSession.engine.isSignedOut) { _, isSignedOut in
                    if isSignedOut { agentSession.engine.send(.signedOut) }
                }
                .sheet(isPresented: agentQuestionBinding(agentSession)) {
                    if let question = agentSession.presentedQuestion {
                        agentQuestionView(question, session: agentSession)
                    }
                }
        }
    }

    @ViewBuilder
    func platformBody<S: ChatSession>(_ session: S) -> some View {
#if os(macOS)
        macOSBody(session)
#else
        iOSBody(session)
#endif
    }

    func shouldRenderMessage(_ message: ChatMessage, isStreaming: Bool) -> Bool {
        ChatMessageListState.shouldRender(message, isStreaming: isStreaming)
    }
}

// MARK: - Platform bodies

private extension ChatView {
#if os(macOS)
    func macOSBody<S: ChatSession>(_ session: S) -> some View {
        Group {
            if session.isScreenLoading {
                ProgressView()
                    .accessibilityLabel(String(localized: "Loading chat..."))
                    .tint(.secondary)
            } else {
                sessionLoadedView(session)
            }
        }
        .navigationTitle(session.navigationTitle)
        .navigationSubtitle(session.navigationSubtitle ?? "")
        .tint(Color.appAccent)
        .toolbar { chatToolbar(session) }
        .sheet(isPresented: $showSystemPromptSheet) {
            if let modelViewModel = session.modelViewModel {
                ChatSystemPromptView(
                    viewModel: modelViewModel,
                    isPresented: $showSystemPromptSheet
                )
            }
        }
        .sheet(isPresented: $showModelParametersSheet) {
            modelParametersSheet
        }
        .sheet(isPresented: $showFavouritesSheet) {
            if let modelViewModel = session.modelViewModel, case .loaded(let loadedSt) = modelViewModel.state {
                ChatFavouritesView(
                    messages: loadedSt.messages,
                    onMessageSelected: { id in scrollToMessageId = id.uuidString }
                )
                .frame(width: 500, height: 460)
            }
        }
        .sheet(isPresented: $showMediaGallery) {
            if let modelViewModel = session.modelViewModel, case .loaded(let loadedSt) = modelViewModel.state {
                MediaFilesGalleryView(messages: loadedSt.messages) { scrollToMessageId = $0.uuidString }
                    .frame(width: 500, height: 460)
            }
        }
        .sheet(isPresented: $showMCPSheet, content: mcpToolsSheet)
        .sheet(item: editingMessageBinding(session)) { message in
            editMessageSheet(
                message,
                session: session,
                editingMessage: editingMessageBinding(session),
                editingMessageText: Binding(
                    get: { session.editingMessageText },
                    set: { session.editingMessageText = $0 }
                )
            )
        }
        .imagePicker(isPresented: $showImagePicker) { images in
            session.modelViewModel?.send(.imagesSelected(images))
        }
        .documentPicker(isPresented: $showDocumentPicker) { data, fileName, type in
            session.modelViewModel?.send(.attachmentAdded(data: data, fileName: fileName, type: type))
        }
        .imageFilePicker(isPresented: $showImageFilePicker) { data, fileName, type in
            session.modelViewModel?.send(.attachmentAdded(data: data, fileName: fileName, type: type))
        }
        .task { await chatTask(session) }
        .onChange(of: conversationInput?.revision) {
            if let conversation = conversationInput?.conversation {
                session.modelViewModel?.send(.conversationLoaded(conversation))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .a2aAgentDidDelete)) { _ in
            // The picker's Agents section follows the agent list: deleting an agent moves the
            // section without waiting for the next appearance.
            pickerAgents.load(force: true)
        }
        .onAppear { handleViewAppeared(session) }
        .onDisappear { handleViewDisappeared(session) }
    }
#endif

    func iOSBody<S: ChatSession>(_ session: S) -> some View {
        NavigationStack {
            Group {
                if session.isScreenLoading {
                    ProgressView()
                        .accessibilityLabel(String(localized: "Loading chat..."))
                        .tint(.secondary)
                } else {
                    sessionLoadedView(session)
                }
            }
            .navigationTitle("")
            .tint(Color.appAccent)
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar { chatToolbar(session) }
            .sheet(isPresented: $showSystemPromptSheet) {
                if let modelViewModel = session.modelViewModel {
                    ChatSystemPromptView(
                        viewModel: modelViewModel,
                        isPresented: $showSystemPromptSheet
                    )
                }
            }
            .sheet(isPresented: $showModelParametersSheet) {
                modelParametersSheet
            }
            .sheet(isPresented: $showFavouritesSheet) {
                if let modelViewModel = session.modelViewModel, case .loaded(let loadedSt) = modelViewModel.state {
                    ChatFavouritesView(
                        messages: loadedSt.messages,
                        onMessageSelected: { id in scrollToMessageId = id.uuidString }
                    )
                }
            }
            .sheet(isPresented: $showMediaGallery) {
                if let modelViewModel = session.modelViewModel, case .loaded(let loadedSt) = modelViewModel.state {
                    MediaFilesGalleryView(messages: loadedSt.messages) { scrollToMessageId = $0.uuidString }
                }
            }
            .sheet(isPresented: $showMCPSheet, content: mcpToolsSheet)
            .sheet(item: editingMessageBinding(session)) { message in
                editMessageSheet(
                    message,
                    session: session,
                    editingMessage: editingMessageBinding(session),
                    editingMessageText: Binding(
                        get: { session.editingMessageText },
                        set: { session.editingMessageText = $0 }
                    )
                )
            }
        }
        .task { await chatTask(session) }
        .onChange(of: conversationInput?.revision) {
            if let conversation = conversationInput?.conversation {
                session.modelViewModel?.send(.conversationLoaded(conversation))
            }
        }
        .onAppear { handleViewAppeared(session) }
        .onDisappear { handleViewDisappeared(session) }
        .imagePicker(isPresented: $showImagePicker) { images in
            session.modelViewModel?.send(.imagesSelected(images))
        }
        .documentPicker(isPresented: $showDocumentPicker) { data, fileName, type in
            session.modelViewModel?.send(.attachmentAdded(data: data, fileName: fileName, type: type))
        }
#if os(iOS)
        .cameraPicker(isPresented: $showCameraPicker) { data, fileName, type in
            session.modelViewModel?.send(.attachmentAdded(data: data, fileName: fileName, type: type))
        }
#endif
    }

    /// The binding the edit sheet opens and closes on, over the session's own editing state.
    func editingMessageBinding<S: ChatSession>(_ session: S) -> Binding<ChatMessage?> {
        Binding(
            get: { session.editingMessage },
            set: { session.editingMessage = $0 }
        )
    }

    /// The binding the agent chat's question sheet opens and closes on. Dismissing the sheet only
    /// lowers it; Skip Question remains the explicit way to decline the question.
    func agentQuestionBinding(_ session: AgentChatSession) -> Binding<Bool> {
        Binding(
            get: { session.presentedQuestion != nil },
            set: { isPresented in
                if !isPresented {
                    session.engine.send(.dismissed)
                }
            }
        )
    }

    /// The agent chat's question sheet: the regular chat's question view, titled with the
    /// question's place among those of its request.
    @ViewBuilder
    func agentQuestionView<S: ChatSession>(_ question: UserQuestion, session: S) -> some View {
        UserQuestionView(
            question: question,
            title: session.presentedQuestionTitle,
            onSubmit: { session.answerPresentedQuestion([$0]) },
            onSubmitSelection: { session.answerPresentedQuestion($0) },
            onDismiss: { session.skipPresentedQuestion() },
            onStop: { session.stopPresentedQuestionTurn() }
        )
        // Each question of a request starts with an empty answer.
        .id(question.id)
#if os(macOS)
        .frame(minWidth: 480, maxWidth: 480, minHeight: 360, maxHeight: 520)
#else
        .presentationDetents([.medium, .large])
#endif
    }

    // MARK: Task and lifecycle

    func chatTask<S: ChatSession>(_ session: S) async {
        if let modelViewModel = session.modelViewModel {
            modelViewModel.onConversationUpdated = onConversationUpdated
            modelViewModel.onForkCreated = onForkCreated
        }
        pickerAgents.load()
        if let modelViewModel = session.modelViewModel {
            await processShareItemIfNeeded(
                viewModel: modelViewModel,
                shareItem: shareItem,
                onShareItemProcessed: onShareItemProcessed
            )
            await processURLSchemeTextIfNeeded(
                viewModel: modelViewModel,
                urlSchemeText: urlSchemeText,
                onURLSchemeTextProcessed: onURLSchemeTextProcessed
            )
        }
    }

    /// Runs before the first frame, so a chat that is ready to read never shows the loading spinner.
    func handleViewAppeared(_ session: some ChatSession) {
        if let conversationID = conversationInput?.conversation.id {
            ConversationVisibilityTracker.shared.markVisible(conversationID)
        }
        session.screenAppeared()
    }

    /// Tells the session this view rendered that it is gone off screen. That is the session the
    /// body was built with, not the shell's current one: after the picker changes the kind of
    /// chat, the view of the chat left behind disappears once the new chat's view is up, and its
    /// `viewDisappeared` reaching the new chat would cancel the load and leave it spinning.
    func handleViewDisappeared(_ session: some ChatSession) {
        if let conversationID = conversationInput?.conversation.id {
            ConversationVisibilityTracker.shared.markHidden(conversationID)
        }
        session.screenDisappeared()
    }
}

#Preview { ChatView() }
