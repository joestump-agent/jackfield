//
//  ChatViewModel.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

@Observable
@MainActor
final class ChatViewModel {
    // MARK: - Properties

    /// What `state` holds. Only streamed text is added here directly; everything else goes through `state`.
    @ObservationIgnored var storedState: State
    /// The chat's state. It always has the whole text of a streaming reply, but text that arrives while nothing else
    /// changes is not announced here: what draws it observes `liveReply`.
    var state: State {
        get {
            access(keyPath: \.state)
            return storedState
        }
        set {
            withMutation(keyPath: \.state) { storedState = newValue }
            settlePresentation()
        }
    }
    /// The reply that is streaming, for the row that shows it.
    let liveReply = ChatLiveReply()
    /// What the chat's screen draws, in parts that change on their own.
    let presentation = ChatPresentation()
    /// Whether the manual starter-pool and metadata regeneration is under way.
    var isRegeneratingCustomization = false

    var onConversationUpdated: (() -> Void)?
    var onForkCreated: ((Conversation) -> Void)?
    /// Fires when the chat's state becomes `.loaded` — after the catalog build publishes the
    /// initial state, or a conversation load lands — so the shell can react to a freshly loaded
    /// chat, such as asking the customization model for a starter pool while it is still empty.
    var onChatLoaded: (() -> Void)?
    /// Whether the chat saves nothing. It can change until the first message is sent; after that
    /// the first message decides whether the chat was saved or withheld.
    private(set) var isPrivateChat: Bool
    let draftStore: ChatDraftStore
    /// The folders saved chats attached for coding tools, on this Mac only.
    let workspaceStore: DesktopWorkspaceStore
    var editingText: String?
    @ObservationIgnored var pendingDrafts: [UUID: PendingDraft] = [:]
    @ObservationIgnored var draftSaveTask: Task<Void, Never>?
    @ObservationIgnored var draftLoadTask: Task<Void, Never>?
    /// The chat that was opened and whose saved draft is still on its way.
    @ObservationIgnored var openingDraftID: UUID?
    /// Marks the draft changes this chat makes, so that it does not read them back.
    @ObservationIgnored let draftOrigin = UUID()
    /// The folder the chat would have been filed into before it was turned private, so turning
    /// the private state back off restores it.
    @ObservationIgnored private var folderIDBeforePrivateChat: UUID?

    let fetchModelsUseCase: FetchModelsUseCaseProtocol
    let prepareImageAttachmentUseCase: PrepareImageAttachmentUseCaseProtocol
    let attachmentRepository: AttachmentRepositoryProtocol
    let streamMessageUseCase: StreamMessageUseCaseProtocol?
    let generateImageUseCase: GenerateImageUseCaseProtocol?
    let imageToolChatRepository: ChatRepositoryProtocol?
    let imageToolGenerationUseCase: GenerateImageUseCaseProtocol?
    let agentStreamUseCase: AgentStreamUseCaseProtocol?
    let webSearchUseCase: WebSearchUseCaseProtocol?
    let saveConversationUseCase: SaveConversationUseCaseProtocol
    let synthesizeSpeechUseCase: SynthesizeSpeechUseCaseProtocol?
    let transcribeAudioUseCase: TranscribeAudioUseCaseProtocol?
    let exportConversationUseCase: ExportConversationUseCaseProtocol
    let branchConversationUseCase: BranchConversationUseCaseProtocol
    let getChatPreferencesUseCase: GetChatPreferencesUseCaseProtocol
    private let saveSelectedModelUseCase: SaveSelectedModelUseCaseProtocol
    let setWebSearchEnabledUseCase: SetWebSearchEnabledUseCaseProtocol
    let fetchMCPToolsUseCase: FetchMCPToolsUseCaseProtocol
    let settingsManager: SettingsManagerProtocol
    let mcpAuthorizationCoordinator: MCPToolAuthorizationCoordinator
    let userQuestionCoordinator = UserQuestionCoordinator()
    /// Which saved A2A agent runs each task this chat's tool calls started.
    @ObservationIgnored let a2aTaskLedger = A2AToolTaskLedger()
    /// Builds the chat API clients and repositories this chat's flows run through. It is a
    /// stateless factory rebuilt per access.
    var repositoryFactory: ChatRepositoryFactory {
        ChatRepositoryFactory(settingsManager: settingsManager, attachmentRepository: attachmentRepository)
    }
    /// The engine driving this chat's turns: the chat-completions engine built from the chat's
    /// collaborators, or the engine injected for an agent chat. It is held as stored state, so a
    /// stateful engine — one that keeps the task of the turn under way, its generation, and its
    /// stream watch — is the same instance every turn call reaches.
    @ObservationIgnored
    let turnEngine: any ChatTurnEngine
    let resolveAudioModelIdsUseCase: ResolveAudioModelIdsUseCaseProtocol
    let getUserProfileContextUseCase: GetUserProfileContextUseCaseProtocol?
    let getMemoryContextUseCase: GetMemoryContextUseCaseProtocol?
    let conversationHistoryUseCase: ConversationHistoryUseCaseProtocol?
    let memoryManager: MemoryManagerProtocol?
    let getConversationStartersUseCase: GetConversationStartersUseCaseProtocol
    let playAudioUseCase: any PlayAudioUseCaseProtocol
    let recordAudioUseCase: any RecordAudioUseCaseProtocol
    let triggerHapticFeedbackUseCase: TriggerHapticFeedbackUseCaseProtocol
    let streamingBackgroundUseCase: StreamingBackgroundUseCaseProtocol
    let notifyStreamingCompletedUseCase: NotifyStreamingCompletedUseCaseProtocol
    let updateConversationMetadataUseCase: UpdateConversationMetadataProtocol
    let compactConversationUseCase: CompactConversationUseCaseProtocol?
    let reminderScheduler: any ReminderScheduling
    var streamTask: Task<Void, Never>?
    @ObservationIgnored var streamingUpdateBuffer = StreamingUpdateBuffer()
    @ObservationIgnored var backgroundPersistenceObserver: NSObjectProtocol?
    var pendingPreflightCompaction: PendingPreflightCompaction?
    var persistenceTask: Task<PersistenceResult, Never>?
    var persistenceBase: Conversation?
    var queuedPersistenceConversation: Conversation?
    @ObservationIgnored var waitingPersistence: WaitingPersistence?
    var persistenceGeneration = 0
    var persistenceResetGeneration = 0
    var loadTask: Task<Void, Never>?
    var activeAssistantMessageId: UUID? { didSet { settlePresentation() } }
    var activeModelConfiguration: ChatModelConfiguration?
    var modelConfigurationObservationTask: Task<Void, Never>?
    @ObservationIgnored var appDataResetObservationTask: Task<Void, Never>?
    var backgroundPersistenceCheckpointTask: Task<Void, Never>?
    var backgroundPersistenceFingerprint: Int?
    var errorDismissTask: Task<Void, Never>?
    var durationTrackingTask: Task<Void, Never>?
    var recordingStartTask: Task<Void, Never>?
    var transcriptionTask: Task<Void, Never>?
    @ObservationIgnored var speechTask: Task<Void, Never>?
    @ObservationIgnored var speechOperation: SpeechOperation?
    @ObservationIgnored let speechAudioCache = SpeechAudioCache()
    var audioGeneration = 0
    var mcpSettingsObservationTask: Task<Void, Never>?
    var builtInToolSettingsObservationTask: Task<Void, Never>?
    var mcpDiscoveryTask: Task<Void, Never>?
    var mcpDiscoveryGeneration = 0
    var observedMCPAuthorizationScope: String?
    var pendingConversation: Conversation?
    @ObservationIgnored var initialFolderID: UUID?
    var isPreparingAppHandoff = false
    var attachmentPreparationCount = 0
    var attachmentPreparationGeneration = 0
    var attachmentPreparationTask: Task<Void, Never>?

    // MARK: - Init

    init(
        conversation: Conversation? = nil,
        initialFolderID: UUID? = nil,
        isPrivateChat: Bool = false,
        draftStore: ChatDraftStore = .shared,
        workspaceStore: DesktopWorkspaceStore = .shared,
        state: State = .loading,
        fetchModelsUseCase: FetchModelsUseCaseProtocol = FetchModelsUseCase(),
        prepareImageAttachmentUseCase: PrepareImageAttachmentUseCaseProtocol = PrepareImageAttachmentUseCase(),
        attachmentRepository: AttachmentRepositoryProtocol = AttachmentRepository(),
        streamMessageUseCase: StreamMessageUseCaseProtocol? = nil,
        generateImageUseCase: GenerateImageUseCaseProtocol? = nil,
        agentStreamUseCase: AgentStreamUseCaseProtocol? = nil,
        webSearchUseCase: WebSearchUseCaseProtocol? = nil,
        saveConversationUseCase: SaveConversationUseCaseProtocol = SaveConversationUseCase(),
        synthesizeSpeechUseCase: SynthesizeSpeechUseCaseProtocol? = nil,
        transcribeAudioUseCase: TranscribeAudioUseCaseProtocol? = nil,
        exportConversationUseCase: ExportConversationUseCaseProtocol = ExportConversationUseCase(),
        branchConversationUseCase: BranchConversationUseCaseProtocol = BranchConversationUseCase(),
        getChatPreferencesUseCase: GetChatPreferencesUseCaseProtocol = GetChatPreferencesUseCase(),
        saveSelectedModelUseCase: SaveSelectedModelUseCaseProtocol = SaveSelectedModelUseCase(),
        setWebSearchEnabledUseCase: SetWebSearchEnabledUseCaseProtocol = SetWebSearchEnabledUseCase(),
        fetchMCPToolsUseCase: FetchMCPToolsUseCaseProtocol = FetchMCPToolsUseCase(),
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        mcpAuthorizationCoordinator: MCPToolAuthorizationCoordinator? = nil,
        resolveAudioModelIdsUseCase: ResolveAudioModelIdsUseCaseProtocol = ResolveAudioModelIdsUseCase(),
        getUserProfileContextUseCase: GetUserProfileContextUseCaseProtocol? = nil,
        getMemoryContextUseCase: GetMemoryContextUseCaseProtocol? = nil,
        conversationHistoryUseCase: ConversationHistoryUseCaseProtocol? = nil,
        memoryManager: MemoryManagerProtocol? = nil,
        getConversationStartersUseCase: GetConversationStartersUseCaseProtocol = GetConversationStartersUseCase(),
        playAudioUseCase: any PlayAudioUseCaseProtocol = PlayAudioUseCase(),
        recordAudioUseCase: any RecordAudioUseCaseProtocol = RecordAudioUseCase(),
        triggerHapticFeedbackUseCase: TriggerHapticFeedbackUseCaseProtocol = TriggerHapticFeedbackUseCase(),
        streamingBackgroundUseCase: StreamingBackgroundUseCaseProtocol = StreamingBackgroundUseCase(),
        notifyStreamingCompletedUseCase: NotifyStreamingCompletedUseCaseProtocol = NotifyStreamingCompletedUseCase(),
        updateConversationMetadataUseCase: UpdateConversationMetadataProtocol =
            UpdateConversationMetadataUseCase(),
        compactConversationUseCase: CompactConversationUseCaseProtocol? = nil,
        imageToolChatRepository: ChatRepositoryProtocol? = nil,
        imageToolGenerationUseCase: GenerateImageUseCaseProtocol? = nil,
        reminderScheduler: any ReminderScheduling = AppleReminderScheduler(),
        turnEngine: (any ChatTurnEngine)? = nil
    ) {
        self.storedState = state
        self.pendingConversation = conversation
        self.initialFolderID = isPrivateChat ? nil : initialFolderID
        self.persistenceBase = conversation
        if case .loaded(let loaded) = state, let existing = loaded.conversation { self.persistenceBase = existing }
        self.isPrivateChat = isPrivateChat
        self.draftStore = draftStore
        self.workspaceStore = workspaceStore
        self.fetchModelsUseCase = fetchModelsUseCase
        self.prepareImageAttachmentUseCase = prepareImageAttachmentUseCase
        self.attachmentRepository = attachmentRepository
        self.streamMessageUseCase = streamMessageUseCase
        self.generateImageUseCase = generateImageUseCase
        self.imageToolChatRepository = imageToolChatRepository
        self.imageToolGenerationUseCase = imageToolGenerationUseCase
        self.agentStreamUseCase = agentStreamUseCase
        self.webSearchUseCase = webSearchUseCase
        self.saveConversationUseCase = saveConversationUseCase
        self.synthesizeSpeechUseCase = synthesizeSpeechUseCase
        self.transcribeAudioUseCase = transcribeAudioUseCase
        self.exportConversationUseCase = exportConversationUseCase
        self.branchConversationUseCase = branchConversationUseCase
        self.getChatPreferencesUseCase = getChatPreferencesUseCase
        self.saveSelectedModelUseCase = saveSelectedModelUseCase
        self.setWebSearchEnabledUseCase = setWebSearchEnabledUseCase
        self.fetchMCPToolsUseCase = fetchMCPToolsUseCase
        self.settingsManager = settingsManager
        let authorization = mcpAuthorizationCoordinator
            ?? MCPToolAuthorizationCoordinator(settingsManager: settingsManager)
        self.mcpAuthorizationCoordinator = authorization
        self.resolveAudioModelIdsUseCase = resolveAudioModelIdsUseCase
        let profileContext = getUserProfileContextUseCase ?? (isPrivateChat ? nil : GetUserProfileContextUseCase())
        self.getUserProfileContextUseCase = profileContext
        self.conversationHistoryUseCase = conversationHistoryUseCase
        let memoryContext = getMemoryContextUseCase ?? (isPrivateChat ? nil : GetMemoryContextUseCase())
        self.getMemoryContextUseCase = memoryContext
        self.memoryManager = memoryManager ?? (isPrivateChat ? nil : MemoryManager())
        self.getConversationStartersUseCase = getConversationStartersUseCase
        self.playAudioUseCase = playAudioUseCase
        self.recordAudioUseCase = recordAudioUseCase
        self.triggerHapticFeedbackUseCase = triggerHapticFeedbackUseCase
        self.streamingBackgroundUseCase = streamingBackgroundUseCase
        self.notifyStreamingCompletedUseCase = notifyStreamingCompletedUseCase
        self.updateConversationMetadataUseCase = updateConversationMetadataUseCase
        self.compactConversationUseCase = compactConversationUseCase
        self.reminderScheduler = reminderScheduler
        self.turnEngine = turnEngine ?? ChatCompletionsTurnEngine(agentStreamUseCase: agentStreamUseCase,
            streamMessageUseCase: streamMessageUseCase, generateImageUseCase: generateImageUseCase,
            compactConversationUseCase: compactConversationUseCase, settingsManager: settingsManager,
            attachmentRepository: attachmentRepository, getUserProfileContextUseCase: profileContext,
            getMemoryContextUseCase: memoryContext,
            mcpAuthorizationCoordinator: authorization, userQuestionCoordinator: userQuestionCoordinator
        )
        settlePresentation()
        startObservingChanges()
    }

    private func startObservingChanges() {
        observeAppDataReset()
        observeMCPToolSettingsChanges()
        observeBuiltInToolSettingsChanges()
        observeModelConfigurationChanges()
    }

    isolated deinit {
        speechTask?.cancel()
        if speechTask != nil { playAudioUseCase.stop() }
        draftSaveTask?.cancel()
        draftLoadTask?.cancel()
        recordingStartTask?.cancel()
        transcriptionTask?.cancel()
        durationTrackingTask?.cancel()
        recordAudioUseCase.cancelRecording()
        attachmentPreparationTask?.cancel()
        streamingUpdateBuffer.flushTask?.cancel()
        backgroundPersistenceCheckpointTask?.cancel()
        if let backgroundPersistenceObserver {
            NotificationCenter.default.removeObserver(backgroundPersistenceObserver)
        }
        appDataResetObservationTask?.cancel()
        mcpSettingsObservationTask?.cancel()
        builtInToolSettingsObservationTask?.cancel()
        modelConfigurationObservationTask?.cancel()
        loadTask?.cancel()
        mcpDiscoveryTask?.cancel()
    }
}

// MARK: - Input functions

extension ChatViewModel {
    func send(_ event: Event) {
        guard !isPreparingAppHandoff else { return }
        if case .viewDisappeared = event {
            stopSpeaking()
            cancelRecording()
            cancelAttachmentPreparation()
            stopStreaming()
            flushDraft()
            cancelMCPDiscovery()
            loadTask?.cancel()
            loadTask = nil
            return
        }
        sendActiveEvent(event)
    }

    func sendActiveEvent(_ event: Event) {
        switch event {
        case .viewDisappeared:
            return
        case .viewAppeared:
            loadInitialData(restoringCurrentConversation: true)
        case .conversationLoaded(let conversation):
            loadConversation(conversation)
        case .inputChanged(let text):
            updateInput(text)
        case .sendTapped:
            sendMessage()
        case .stopStreamingTapped:
            stopStreaming()
        case .imagesSelected(let images):
            prepareImages(images)
        case .itemsDropped(let inputs), .itemsPasted(let inputs):
            prepareAttachments(inputs)
        case .imageReattached(let messageId, let attachmentId):
            reattachImage(messageId: messageId, attachmentId: attachmentId)
        default:
            sendRoutedEvent(event)
        }
    }

    func sendRoutedEvent(_ event: Event) {
        switch event {
        case .suggestionTapped(let prompt):
            handleSuggestionTapped(prompt)
        case .modelSelected,
             .systemPromptChanged,
             .attachmentAdded,
             .attachmentRemoved,
             .modelParametersChanged,
             .contextWindowChanged,
             .modelConfigurationChanged:
            handleConfigurationEvent(event)
        case .speakMessageTapped, .stopSpeakingTapped, .pauseSpeakingTapped, .resumeSpeakingTapped:
            handleSpeechEvent(event)
        case .startRecordingTapped, .stopRecordingTapped, .cancelRecordingTapped:
            handleRecordingEvent(event)
        case .exportConversation, .exportDataConsumed, .regenerateLastResponse, .retryInterruptedResponse,
             .editMessage, .forkFromMessage, .branchedConversationConsumed, .toggleFavourite:
            handlePhase6Event(event)
        case .webSearchToggled:
            toggleWebSearch()
        case .mcpButtonTapped, .mcpToolsRefreshed, .mcpToolToggled, .mcpToolsToggled,
             .mcpToolPermissionChanged, .mcpToolsPermissionChanged,
             .mcpAuthorizationDecision, .mcpAuthorizationSubmitted, .mcpAuthorizationDismissed:
            handleMCPEvent(event)
        case .userQuestionSubmitted, .userQuestionDismissed:
            handleUserQuestionEvent(event)
        case .regenerateCustomizationTapped:
            regenerateCustomization()
        case .codingFolderAttached(let url):
            attachWorkspace(url)
        case .viewDisappeared, .viewAppeared, .conversationLoaded, .inputChanged, .sendTapped, .stopStreamingTapped,
             .imagesSelected, .itemsDropped, .itemsPasted, .imageReattached:
            return
        }
    }

    private func regenerateCustomization() {
        guard !isRegeneratingCustomization else { return }
        isRegeneratingCustomization = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isRegeneratingCustomization = false }
            if case .loaded(let loadedState) = self.state,
               let conversation = loadedState.conversation,
               !self.isPrivateChat {
                if let updated = try? await self.updateConversationMetadataUseCase.execute(
                    conversationId: conversation.id,
                    isAutomaticRun: false
                ) {
                    self.applyPersistedConversation(updated, submittedConversation: conversation)
                    NotificationCenter.default.postConversationDidUpdate(updated.id)
                    self.onConversationUpdated?()
                }
            }
            if let replacements = try? await self.getConversationStartersUseCase.regenerate(context: .model) {
                if case .loaded(var loadedState) = self.state, loadedState.messages.isEmpty {
                    loadedState.conversationStarters = replacements
                    self.state = .loaded(loadedState)
                }
            }
        }
    }

    func resetAfterAppDataReset() {
        draftSaveTask?.cancel()
        draftLoadTask?.cancel()
        openingDraftID = nil
        pendingDrafts.removeAll()
        editingText = nil
        cancelActiveStreaming(shouldPersist: false)
        persistenceResetGeneration += 1
        persistenceTask?.cancel()
        persistenceTask = nil
        queuedPersistenceConversation = nil
        waitingPersistence = nil
        persistenceBase = nil
        initialFolderID = nil
        pendingConversation = nil
        loadInitialData()
    }

    /// Whether the private state can still change: the chat holds no message yet, so the first
    /// message has not been saved or withheld by it.
    var canTogglePrivateChat: Bool {
        guard case .loaded(let loadedState) = state else { return false }
        return loadedState.messages.isEmpty
    }

    /// Toggles the private state before the first message is sent. Turning it on forgets the
    /// folder the chat would have been filed into, as a chat started private does, and turning it
    /// back off restores that folder.
    func setPrivateChat(_ isPrivate: Bool) {
        guard canTogglePrivateChat, isPrivate != isPrivateChat else { return }
        isPrivateChat = isPrivate
        if isPrivate {
            folderIDBeforePrivateChat = initialFolderID
            initialFolderID = nil
        } else {
            initialFolderID = folderIDBeforePrivateChat
            folderIDBeforePrivateChat = nil
        }
        // A chat turned private forgets its attached folder on disk, and one turned back keeps it again.
        if case .loaded(let loadedState) = state { persistAttachedWorkspaceBinding(for: loadedState) }
    }
}

// MARK: - Private

private extension ChatViewModel {

    func loadInitialData(restoringCurrentConversation: Bool = false) {
        stopSpeaking()
        flushDraft()
        if restoringCurrentConversation, case .loaded(let loadedState) = state {
            pendingConversation = loadedState.conversation
        }
        cancelRecording()
        cancelAttachmentPreparation()
        cancelActiveStreaming()
        cancelMCPDiscovery()
        loadTask?.cancel()
        state = .loading
        publishSavedChat()
        loadTask = Task { await fetchAndBuildInitialState() }
    }

    func fetchAndBuildInitialState() async {
        guard !Task.isCancelled else { return }
        // The reminder tool's cached authorization must not hold up loading; it is read alongside the catalog.
        let scheduler = reminderScheduler
        async let reminderAuthorization: Void = SetReminderTool.refreshAuthorization(scheduler: scheduler)
        await fetchAndBuildServerCatalog()
        _ = await reminderAuthorization
    }

}

extension ChatViewModel {
    func selectModel(_ model: LLMModel) {
        guard case .loaded(var loadedState) = state else { return }
        let wasAwaitingSelection = loadedState.awaitingModelSelection
        if wasAwaitingSelection {
            guard loadedState.availableModels.contains(model) else { return }
            cancelMCPDiscovery()
            loadedState.awaitingModelSelection = false
            loadedState.isLoadingMCPTools = false
            clearMCPTools(scope: "", in: &loadedState)
        }
        LogManager.info("selectModel id=\(model.id)")
        loadedState.selectedModel = model
        refreshContextUsage(in: &loadedState)
        state = .loaded(loadedState)
        saveSelectedModelUseCase.execute(modelId: model.id)
        if loadedState.conversation != nil {
            loadedState.conversation?.modelId = model.id
            state = .loaded(loadedState)
            scheduleConversationPersistence()
        }
        if wasAwaitingSelection { refreshToolsAfterModelChange(in: loadedState) }
        onChatLoaded?()
    }

    func observeAppDataReset() {
        appDataResetObservationTask = Task { [weak self] in
            let notifications = NotificationCenter.default
                .notifications(named: .appDataDidReset)
            for await _ in notifications {
                guard let self else { return }
                await MainActor.run {
                    self.resetAfterAppDataReset()
                }
            }
        }
    }

}
