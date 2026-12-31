//
//  ConversationListViewModel.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

@Observable
@MainActor
final class ConversationListViewModel {
    // MARK: - Properties

    enum Event {
        case viewAppeared
        case newConversationTapped
        case newPrivateConversationTapped
        case refreshTapped
        case conversation(ConversationEvent)
        case filter(FilterEvent)
        case backup(BackupEvent)

        static func conversationTapped(_ conversation: Conversation) -> Self { .conversation(.tapped(conversation)) }
        static func deleteConversation(_ id: UUID) -> Self { .conversation(.deleted(id)) }
        static func pinToggled(_ id: UUID) -> Self { .conversation(.pinToggled(id)) }
        static func tagsUpdated(_ id: UUID, _ tags: [ConversationTag]) -> Self { .conversation(.tagsUpdated(id, tags)) }
        static func titleEdited(_ id: UUID, _ title: String) -> Self { .conversation(.titleEdited(id, title)) }
        static func searchChanged(_ query: String) -> Self { .filter(.searchChanged(query)) }
        static func tagFilterChanged(_ tag: String?) -> Self { .filter(.tagChanged(tag)) }
        static var exportBackupTapped: Self { .backup(.exportTapped) }
        static var backupFileConsumed: Self { .backup(.fileConsumed) }
        static func importBackup(_ file: URL) -> Self { .backup(.imported(file)) }
        static var backupCancelled: Self { .backup(.cancelled) }
        static var importResultConsumed: Self { .backup(.resultConsumed) }
        static var errorMessageConsumed: Self { .backup(.errorConsumed) }
        static var backupImportReadFailed: Self { .backup(.readFailed) }
        static var backupExportWriteFailed: Self { .backup(.exportWriteFailed) }
    }

    enum ConversationEvent {
        case tapped(Conversation)
        case deleted(UUID)
        case pinToggled(UUID)
        case tagsUpdated(UUID, [ConversationTag])
        case titleEdited(UUID, String)
    }

    enum BackupEvent {
        case exportTapped
        case fileConsumed
        case imported(URL)
        case cancelled
        case resultConsumed
        case errorConsumed
        case readFailed
        case exportWriteFailed
    }

    /// Whether the history was read. This and the parts below are observed one by one, so a change
    /// to one runs only the views that read it: a search leaves the readers of `conversations`
    /// alone, and nothing after the load reaches the root, which waits only for this.
    var isLoaded = false
    var conversations: [Conversation] = []
    var selectedConversation: Conversation?
    var availableModels: [LLMModel] = []
    var errorMessage: String?
    /// The search the list shows the results of. What the field holds by now is `requestedQuery`.
    var searchQuery = ""
    var filteredConversations: [Conversation] = []
    var activeTagFilter: String?
    var projectScope: ConversationProjectScope = .none
    var folders: [ConversationFolder] = []
    var folderIDs: [UUID: UUID] = [:]
    var hasLoadedFolders = false
    /// The exported backup waiting to be saved, a temporary file until it is consumed.
    var backupFile: URL?
    var importResult: ImportConversationsResult?

    /// The export or import under way. Its progress is `nil` while it has no measure.
    var backupActivity: BackupActivity?
    var backupProgress: Double?
    var isCancellingBackup = false
    @ObservationIgnored var backupTask: Task<Void, Never>?

    private(set) var isRefreshingManually = false
    let folderRepository: any ConversationFolderRepositoryProtocol
    var requestedScope: ConversationProjectScope = .none
    @ObservationIgnored var requestedQuery = ""
    @ObservationIgnored var searchMatches: Set<UUID>?
    @ObservationIgnored var searchTask: Task<Void, Never>?
    let searchDelay: Duration
    let findMatches: FindMatches
    var folderLoadID = UUID()
    var folderIssue: FolderIssue?
    var isSavingFolderChange = false
    var moveSelection: Set<UUID>?
    var onNewConversation: ((Conversation) -> Void)?

    private let loadConversationsUseCase: LoadConversationsUseCaseProtocol
    private let deleteConversationUseCase: DeleteConversationUseCaseProtocol
    /// Forgets the folder a deleted chat attached for coding tools, which lives only on this Mac.
    private let workspaceStore: DesktopWorkspaceStore
    private let pinConversationUseCase: PinConversationUseCaseProtocol
    private let updateConversationTagsUseCase: UpdateConversationTagsUseCaseProtocol
    private let renameConversationUseCase: RenameConversationUseCaseProtocol
    private let fetchModelsUseCase: FetchModelsUseCaseProtocol
    private let syncConversationsUseCase: SyncConversationsUseCaseProtocol
    private let exportBackupUseCase: ExportBackupUseCaseProtocol
    private let importConversationsUseCase: ImportConversationsUseCaseProtocol
    let settingsManager: SettingsManagerProtocol
    private let cloudRetryDelays: [Duration]
    var errorDismissTask: Task<Void, Never>?
    @ObservationIgnored var appDataResetObservationTask: Task<Void, Never>?
    @ObservationIgnored var conversationUpdateObservationTask: Task<Void, Never>?
    var hasStartedInitialLoad = false

    var cloudRetryTask: Task<Void, Never>?
    var onConversationSelected: ((Conversation?) -> Void)?
    var onPrivateChatSelected: (() -> Void)?

    /// The session each agent chat in the list is bound to, by conversation id.
    var agentBindings: [UUID: ConversationAgentBinding] = [:]
    /// The A2A contexts the list's agent chats match with, by session id.
    var agentSessions: [String: A2AContextSummary] = [:]
    /// What the kagent server says is running or waiting, by agent, for the agents the list holds
    /// chats with.
    var agentActivity: [String: [A2AActiveContext]] = [:]
    /// The running and waiting state of each A2A context the list holds chats with, derived from
    /// the contexts' tasks, by context id.
    var a2aContextActivity: [String: A2AContextActivity] = [:]
    /// The A2A contexts each agent's chats group into, by agent id. Every task the agent holds is
    /// grouped by its context, and each group is one chat the list can name.
    var agentContextChats: [String: [A2AContextChat]] = [:]
    /// Coalesces the agent-chats read, so a fast refresh does not read twice at once.
    var agentReconcileTask: Task<Void, Never>?
    let a2aAgentStore: any A2AAgentStoreProtocol
    /// Builds the A2A repository one agent's chats are read through, per agent, so each agent is
    /// reached at its own endpoint.
    let makeA2ARepository: @MainActor (String) async throws -> any A2ARepository
    let agentConversationRepository: ConversationRepositoryProtocol

    // MARK: - Init

    init(
        state: State = .loading,
        loadConversationsUseCase: LoadConversationsUseCaseProtocol = LoadConversationsUseCase(),
        deleteConversationUseCase: DeleteConversationUseCaseProtocol = DeleteConversationUseCase(),
        pinConversationUseCase: PinConversationUseCaseProtocol = PinConversationUseCase(),
        updateConversationTagsUseCase: UpdateConversationTagsUseCaseProtocol = UpdateConversationTagsUseCase(),
        renameConversationUseCase: RenameConversationUseCaseProtocol = RenameConversationUseCase(),
        fetchModelsUseCase: FetchModelsUseCaseProtocol = FetchModelsUseCase(),
        syncConversationsUseCase: SyncConversationsUseCaseProtocol = SyncConversationsUseCase(),
        exportBackupUseCase: ExportBackupUseCaseProtocol = ExportBackupUseCase(),
        importConversationsUseCase: ImportConversationsUseCaseProtocol = ImportConversationsUseCase(),
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        folderRepository: any ConversationFolderRepositoryProtocol = ConversationFolderRepository(),
        a2aAgentStore: any A2AAgentStoreProtocol = A2AAgentStore.shared,
        makeA2ARepository: @escaping @MainActor (String) async throws -> any A2ARepository = { agentID in
            try await ConversationListViewModel.liveA2ARepository(for: agentID)
        },
        agentConversationRepository: ConversationRepositoryProtocol = ConversationRepository(),
        workspaceStore: DesktopWorkspaceStore = .shared,
        searchDelay: Duration = .milliseconds(150),
        findMatches: @escaping FindMatches = { query, conversations in
            try await query.matchingIDs(in: conversations)
        },
        cloudRetryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8)]
    ) {
        self.loadConversationsUseCase = loadConversationsUseCase
        self.deleteConversationUseCase = deleteConversationUseCase
        self.pinConversationUseCase = pinConversationUseCase
        self.updateConversationTagsUseCase = updateConversationTagsUseCase
        self.renameConversationUseCase = renameConversationUseCase
        self.fetchModelsUseCase = fetchModelsUseCase
        self.syncConversationsUseCase = syncConversationsUseCase
        self.exportBackupUseCase = exportBackupUseCase
        self.importConversationsUseCase = importConversationsUseCase
        self.settingsManager = settingsManager
        self.folderRepository = folderRepository
        self.a2aAgentStore = a2aAgentStore
        self.makeA2ARepository = makeA2ARepository
        self.agentConversationRepository = agentConversationRepository
        self.workspaceStore = workspaceStore
        self.searchDelay = searchDelay
        self.findMatches = findMatches
        self.cloudRetryDelays = cloudRetryDelays
        if case .loaded(let loaded) = state {
            requestedQuery = loaded.searchQuery
            updateLoadedState(loaded)
        }
        observeAppDataReset()
        observeConversationUpdated()
    }

    isolated deinit {
        appDataResetObservationTask?.cancel()
        conversationUpdateObservationTask?.cancel()
        errorDismissTask?.cancel()
        searchTask?.cancel()
    }

    /// The A2A repository one agent's chats are read through, built from its saved card record.
    @MainActor static func liveA2ARepository(
        for agentID: String, settingsManager: SettingsManagerProtocol = SettingsManager()
    ) async throws -> any A2ARepository {
        guard let agent = A2AAgentStore.shared.listAgents().record(named: agentID) else {
            throw A2AError.agentCardNotFound
        }
        return A2AAgentStore.shared.repository(for: agent)
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            loadData()
        case .newConversationTapped:
            createNewConversation()
        case .newPrivateConversationTapped:
            onPrivateChatSelected?()
        case .refreshTapped:
            guard !isRefreshingManually else { return }
            isRefreshingManually = true
            Task {
                defer { isRefreshingManually = false }
                await refreshAsync()
            }
        case .conversation(let event):
            handleConversationEvent(event)
        case .filter(let event):
            handleFilterEvent(event)
        case .backup(let event):
            handleBackupEvent(event)
        }
    }

    func refresh() { Task { await refreshAsync() } }

    func refreshAsync() async { await synchronizeAndReloadConversations() }

    func loadData() {
        guard !hasStartedInitialLoad else { return }
        hasStartedInitialLoad = true
        clearLoadedState()

        Task {
            do {
                let conversations = try await loadConversationsUseCase.executeLocally()
                updateLoadedState(LoadedState(conversations: conversations, projectScope: requestedScope))
                runSearch()
                await reloadFolders()
                reloadAgentChatsState()

                // Let SwiftUI render local data before starting iCloud work.
                await Task.yield()
                await synchronizeAndReloadConversations()
            } catch {
                updateLoadedState(
                    LoadedState(errorMessage: error.localizedDescription, projectScope: requestedScope)
                )
                scheduleErrorDismiss()
                // Folder metadata has its own store and retry state, even when the history cannot be read.
                await reloadFolders()
                return
            }

            var models: [LLMModel] = []
            do {
                models = fetchModelsUseCase.isConfigured ? try await fetchModelsUseCase.execute() : []
            } catch {
                // Continue with empty models — user can still view conversations
            }

            guard isLoaded else { return }
            availableModels = models
        }
    }

    func reloadConversations() async {
        guard isLoaded else { return }
        let span = PerformanceSignpost.start(.historyReload)
        defer { span.end() }
        do {
            let conversations = try await loadConversationsUseCase.executeLocally()
            guard isLoaded else { return }
            self.conversations = conversations
            errorMessage = nil
            runSearch()
        } catch {
            showError(error.localizedDescription)
        }
        await reloadFolders()
        reloadAgentChatsState()
    }

    func synchronizeAndReloadConversations(retryAttempt: Int = 0) async {
        let result = await syncConversationsUseCase.execute()
        await reloadConversations()

        guard result == .pendingDownload, retryAttempt < cloudRetryDelays.count else {
            if result != .pendingDownload {
                cloudRetryTask?.cancel()
                cloudRetryTask = nil
            }
            return
        }
        cloudRetryTask?.cancel()
        cloudRetryTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.cloudRetryDelays[retryAttempt])
            guard !Task.isCancelled,
                  self.settingsManager.getIsCloudSyncEnabled() else { return }
            await self.synchronizeAndReloadConversations(retryAttempt: retryAttempt + 1)
        }
    }
}

// MARK: - Private

private extension ConversationListViewModel {
    func handleConversationEvent(_ event: ConversationEvent) {
        switch event {
        case .tapped(let conversation):
            selectConversation(conversation)
        case .deleted(let id):
            Task { await deleteConversation(id) }
        case .pinToggled(let id):
            Task { await togglePin(id) }
        case .tagsUpdated(let id, let tags):
            Task { await updateTags(id, tags: tags) }
        case .titleEdited(let id, let title):
            Task { await renameConversation(id, newTitle: title) }
        }
    }

    func handleFilterEvent(_ event: FilterEvent) {
        switch event {
        case .searchChanged(let query):
            updateSearch(query)
        case .tagChanged(let tag):
            updateTagFilter(tag)
        case .scopeChanged(let scope):
            setProjectScope(scope)
        }
    }

    func handleBackupEvent(_ event: BackupEvent) {
        switch event {
        case .exportTapped:
            runBackup(.exporting) { await self.exportBackup(onProgress: $0) }
        case .fileConsumed:
            discardBackupFile()
        case .imported(let file):
            runBackup(.importing) { await self.importBackup(file, onProgress: $0) }
        case .cancelled:
            cancelBackup()
        case .resultConsumed:
            importResult = nil
        case .errorConsumed:
            errorMessage = nil
        case .readFailed:
            showError(String(localized: "Unable to read the backup file."))
        case .exportWriteFailed:
            showError(String(localized: "Unable to save the backup file."))
        }
    }

    func createNewConversation() {
        guard let conversation = newConversation() else { return }
        if let onNewConversation {
            onNewConversation(conversation)
        } else {
            onConversationSelected?(conversation)
        }
    }

    func selectConversation(_ conversation: Conversation) {
        guard isLoaded else { return }
        selectedConversation = conversation
        onConversationSelected?(conversation)
    }

    func deleteConversation(_ id: UUID) async {
        agentReconcileTask?.cancel()
        do {
            // An agent chat's delete is local only: A2A has no call that deletes a context, so the
            // agent's copy of the conversation stays. The binding is cleared with the chat so the
            // row stops carrying its mark. A context the server no longer returns keeps the chat's
            // local place for the same reason: nothing on the server says a context was deleted.
            try await deleteConversationUseCase.execute(id)
            workspaceStore.setWorkspacePath(nil, for: id)
            guard isLoaded else { return }
            conversations.removeAll { $0.id == id }
            if selectedConversation?.id == id {
                selectedConversation = nil
                onConversationSelected?(nil)
            }
            agentBindings[id] = nil
            applySearchFilter()
        } catch {
            showError(error.localizedDescription)
        }
    }

    func togglePin(_ id: UUID) async {
        guard isLoaded, let conversation = conversations.first(where: { $0.id == id }) else { return }
        let newValue = !conversation.isPinned
        do {
            try await pinConversationUseCase.execute(id, isPinned: newValue)
            guard isLoaded, let index = conversations.firstIndex(where: { $0.id == id }) else { return }
            conversations[index].isPinned = newValue
            applySearchFilter()
        } catch {
            showError(error.localizedDescription)
        }
    }

    func updateTags(_ id: UUID, tags: [ConversationTag]) async {
        do {
            let savedTags = try await updateConversationTagsUseCase.execute(id, tags: tags)
            guard isLoaded, let index = conversations.firstIndex(where: { $0.id == id }) else { return }
            conversations[index].tags = savedTags
            runSearch()
        } catch {
            showError(error.localizedDescription)
        }
    }

    func updateTagFilter(_ tag: String?) {
        guard isLoaded else { return }
        activeTagFilter = tag
        applySearchFilter()
    }

    func renameConversation(_ id: UUID, newTitle: String) async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isLoaded, conversations.contains(where: { $0.id == id }) else { return }
        do {
            try await renameConversationUseCase.execute(id, newTitle: trimmed)
            guard isLoaded, let index = conversations.firstIndex(where: { $0.id == id }) else { return }
            conversations[index].title = trimmed
            conversations[index].updatedAt = Date()
            runSearch()
        } catch {
            showError(error.localizedDescription)
        }
    }

    func exportBackup(onProgress: @escaping @Sendable (Double) -> Void) async {
        discardBackupFile()
        do {
            let file = try await exportBackupUseCase.execute(onProgress: onProgress)
            guard isLoaded, !Task.isCancelled else { return exportBackupUseCase.discard(file) }
            backupFile = file
            errorMessage = nil
        } catch is CancellationError where Task.isCancelled {
            return
        } catch {
            showError(error.localizedDescription)
        }
    }

    func discardBackupFile() {
        if let backupFile { exportBackupUseCase.discard(backupFile) }
        backupFile = nil
    }

    func importBackup(_ file: URL, onProgress: @escaping @Sendable (Double) -> Void) async {
        do {
            let result = try await importConversationsUseCase.execute(contentsOf: file, onProgress: onProgress)
            let conversations = try await loadConversationsUseCase.executeLocally()
            await reloadFolders()
            guard isLoaded else { return }
            self.conversations = conversations
            importResult = result
            errorMessage = nil
            runSearch()
            NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
        } catch is CancellationError where Task.isCancelled {
            return
        } catch {
            showError(error.localizedDescription)
        }
    }

    func showError(_ message: String) {
        guard isLoaded else { return }
        errorMessage = message
        scheduleErrorDismiss()
    }

    func scheduleErrorDismiss() {
        errorDismissTask?.cancel()
        errorDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.errorMessage = nil
        }
    }
}
