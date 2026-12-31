//
//  ChatViewModel+Helpers.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 01/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Internal helpers

extension ChatViewModel {
    func updateInput(_ text: String) {
        guard case .loaded(var loadedState) = state else { return }
        editingText = nil
        loadedState.inputText = text
        loadedState.inputRevision += 1
        state = .loaded(loadedState)
        scheduleDraftSave(text, for: loadedState)
    }

    func handleSuggestionTapped(_ prompt: String) {
        updateInput(prompt)
        sendMessage()
    }

    func updateContextWindow(_ tokens: Int?) {
        guard case .loaded(let loadedState) = state else { return }
        updateModelConfiguration(ChatModelConfiguration(
            parameters: loadedState.modelParameters,
            contextWindowTokens: tokens
        ))
    }

    func isActiveStream(_ assistantMessageId: UUID) -> Bool {
        activeAssistantMessageId == assistantMessageId
    }

    func completeActiveStream(_ assistantMessageId: UUID) {
        guard isActiveStream(assistantMessageId) else { return }
        PerformanceSignpost.cancel(.firstToken)
        stopBackgroundPersistenceCheckpoints()
        resetStreamingTextUpdates()
        activeAssistantMessageId = nil
        streamTask = nil
        finishModelConfiguration()
    }

    func buildEffectiveSystemPrompt(
        profileContext: String,
        memoryContext: String,
        conversationSystemPrompt: String
    ) -> String {
        ChatRequestPreparation.effectiveSystemPrompt(
            profileContext: profileContext,
            memoryContext: memoryContext,
            conversationSystemPrompt: conversationSystemPrompt
        )
    }

    func refreshContextUsage(in loadedState: inout LoadedState, calibratedPromptTokens: Int? = nil) {
        let tools = contextTools(for: loadedState)
        loadedState.isBuiltInWebSearchEnabled = settingsManager.getIsBuiltInToolEnabled(.webSearch)
        let profileContext = isPrivateChat ? "" : getUserProfileContextUseCase?.execute() ?? ""
        let memoryContext = isPrivateChat ? "" : getMemoryContextUseCase?.execute() ?? ""
        let requestPrompt = requestSystemPrompt(
            loadedState.systemPrompt,
            modelCapabilities: loadedState.selectedModel?.capabilities ?? [],
            advertisedTools: tools
        )
        let systemPrompt = ChatRequestPreparation.effectiveSystemPrompt(
            profileContext: profileContext,
            memoryContext: memoryContext,
            workspaceContext: workspaceContextPrompt(for: loadedState),
            conversationSystemPrompt: requestPrompt
        )
        let partition = ChatRequestPreparation.partition(
            messages: loadedState.messages,
            summary: loadedState.conversation?.contextSummary,
            cursorMessageId: loadedState.conversation?.contextSummaryCursorMessageId
        )
        let messages = loadedState.selectedModel.map {
            ImageAttachmentContext.messagesForModel(partition.messages, model: $0)
        } ?? partition.messages
        let configuration = activeModelConfiguration ?? effectiveModelConfiguration(for: loadedState)
        loadedState.contextUsage = ContextWindowBuilder().usage(
            messages: messages,
            systemPrompt: systemPrompt,
            summary: loadedState.conversation?.contextSummary,
            model: ChatRequestPreparation.applyingContextWindow(
                configuration.contextWindowTokens,
                to: loadedState.selectedModel
            ),
            tools: tools,
            compactedMessageCount: partition.compactedCount,
            calibratedPromptTokens: calibratedPromptTokens
        )
    }

    func contextTokensAfterResponse(
        promptTokens: Int?,
        assistantMessageId: UUID,
        state: LoadedState
    ) -> Int? {
        guard let promptTokens else { return nil }
        guard let assistant = state.messages.first(where: { $0.id == assistantMessageId }) else { return promptTokens }
        let messages = state.selectedModel.map {
            ImageAttachmentContext.messagesForModel([assistant], model: $0)
        } ?? [assistant]
        let responseTokens = ContextWindowBuilder().estimatedInputTokens(messages: messages, systemPrompt: "")
        return promptTokens + responseTokens
    }

    @discardableResult
    func persistConversation() async -> Bool {
        guard let snapshot = conversationForPersistence() else { return false }
        return await enqueuePersistence(of: snapshot).value.didPersist
    }

    @discardableResult
    func scheduleConversationPersistence() -> Task<PersistenceResult, Never>? {
        // A favourite or settings change must not persist a provisional edit or truncated transcript.
        guard let snapshot = conversationForPersistence() else { return nil }
        return enqueuePersistence(of: snapshot)
    }

    struct PersistenceResult {
        /// Whether the newest snapshot of the save was stored, and with it every one it replaced.
        let didPersist: Bool
        let durableConversation: Conversation?
        let conversationID: UUID
        /// What the next snapshot in the queue changed: the stored one, or after a failure the one it started from.
        let base: Conversation?
    }

    struct PersistenceSnapshot {
        let conversation: Conversation
        let expectedBase: Conversation?
        let initialFolderID: UUID?
    }

    /// A save that waits for its turn. Until it starts, it takes in newer snapshots of its chat, so a burst of
    /// changes is written once and everyone who asked gets the answer of that one save.
    final class WaitingPersistence {
        /// Oldest first. An older snapshot is stored only when every newer one fails.
        private(set) var snapshots: [PersistenceSnapshot]

        init(_ snapshot: PersistenceSnapshot) {
            snapshots = [snapshot]
        }

        func replace(with snapshot: PersistenceSnapshot) -> Bool {
            guard let first = snapshots.first, first.conversation.id == snapshot.conversation.id else { return false }
            snapshots.append(PersistenceSnapshot(
                conversation: snapshot.conversation,
                expectedBase: first.expectedBase,
                initialFolderID: first.initialFolderID
            ))
            return true
        }
    }

    private func conversationForPersistence() -> PersistenceSnapshot? {
        guard !isPrivateChat else { return nil }
        guard case .loaded(var loadedState) = state,
              var conversation = loadedState.conversation else { return nil }
        let expectedBase = queuedPersistenceConversation?.id == conversation.id
            ? queuedPersistenceConversation
            : persistenceBase

        conversation.messages = ChatMessage.maskingEphemeralResults(in: loadedState.messages)
        conversation.systemPrompt = loadedState.systemPrompt
        conversation.modelParameters = loadedState.modelParameters
        conversation.contextWindowTokens = loadedState.contextWindowTokens
        conversation.updatedAt = Date()
        if LLMModel.isDeviceID(conversation.modelId), loadedState.selectedModel?.id != conversation.modelId {
            reconcilePersistedModel(in: &loadedState)
        } else if let model = loadedState.selectedModel {
            conversation.modelId = model.id
        }
        loadedState.conversation = conversation
        state = .loaded(loadedState)
        return PersistenceSnapshot(
            conversation: conversation,
            expectedBase: expectedBase,
            initialFolderID: initialFolderID
        )
    }

    @discardableResult
    private func enqueuePersistence(
        of snapshot: PersistenceSnapshot
    ) -> Task<PersistenceResult, Never> {
        queuedPersistenceConversation = snapshot.conversation
        if let persistenceTask, waitingPersistence?.replace(with: snapshot) == true { return persistenceTask }
        let previousTask = persistenceTask
        persistenceGeneration += 1
        let generation = persistenceGeneration
        let resetGeneration = persistenceResetGeneration
        let waiting = WaitingPersistence(snapshot)
        waitingPersistence = waiting
        // Holds the chat until its save has run: switching chats releases it right after its last edit.
        let task = Task {
            let previousResult = await withTaskCancellationHandler {
                await previousTask?.value
            } onCancel: {
                previousTask?.cancel()
            }
            if waitingPersistence === waiting { waitingPersistence = nil }
            let result = await persistNewest(
                of: waiting.snapshots,
                conversationID: snapshot.conversation.id,
                previousResult: previousResult,
                resetGeneration: resetGeneration
            )
            finishPersistenceIfCurrent(generation)
            return result
        }
        persistenceTask = task
        return task
    }

    private func persistNewest(
        of snapshots: [PersistenceSnapshot],
        conversationID: UUID,
        previousResult: PersistenceResult?,
        resetGeneration: Int
    ) async -> PersistenceResult {
        let previous = previousResult?.conversationID == conversationID ? previousResult : nil
        let localBase = if let previous { previous.base } else { snapshots.first?.expectedBase }
        let durableBase = previous?.durableConversation
            ?? (persistenceBase?.id == conversationID ? persistenceBase : localBase)
        for (index, snapshot) in snapshots.enumerated().reversed() {
            guard !Task.isCancelled, resetGeneration == persistenceResetGeneration else { break }
            guard let durable = await persistSnapshot(
                snapshot,
                localBase: localBase,
                durableBase: durableBase,
                isFirstSave: previous?.durableConversation == nil,
                resetGeneration: resetGeneration
            ) else { continue }
            return PersistenceResult(
                didPersist: index == snapshots.count - 1,
                durableConversation: durable,
                conversationID: conversationID,
                base: snapshot.conversation
            )
        }
        return PersistenceResult(
            didPersist: false, durableConversation: nil, conversationID: conversationID, base: localBase
        )
    }

    private func persistSnapshot(
        _ snapshot: PersistenceSnapshot,
        localBase: Conversation?,
        durableBase: Conversation?,
        isFirstSave: Bool,
        resetGeneration: Int
    ) async -> Conversation? {
        do {
            let submittedConversation: Conversation
            if let localBase, let durableBase, localBase != durableBase {
                submittedConversation = try rebasePersistenceConversation(
                    snapshot.conversation,
                    base: localBase,
                    onto: durableBase
                )
            } else {
                submittedConversation = snapshot.conversation
            }
            let persisted = try await saveConversationUseCase.execute(
                submittedConversation,
                expectedBase: durableBase,
                creationPlacement: isFirstSave
                    ? snapshot.initialFolderID.map(ConversationCreationPlacement.folder) : nil
            )
            guard !Task.isCancelled, resetGeneration == persistenceResetGeneration else { return nil }
            applyPersistedConversation(persisted, submittedConversation: submittedConversation)
            NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
            onConversationUpdated?()
            return persisted
        } catch {
            LogManager.error("persistConversation failed: \(error)")
            return nil
        }
    }

    private func finishPersistenceIfCurrent(_ generation: Int) {
        guard generation == persistenceGeneration else { return }
        queuedPersistenceConversation = nil
        persistenceTask = nil
    }

    func applyPersistedConversation(
        _ persistedConversation: Conversation,
        submittedConversation: Conversation
    ) {
        guard case .loaded(var loadedState) = state,
              loadedState.conversation?.id == persistedConversation.id else { return }
        initialFolderID = nil
        persistenceBase = persistedConversation
        var desiredConversation = loadedState.conversation ?? submittedConversation
        desiredConversation.messages = loadedState.messages
        desiredConversation.systemPrompt = loadedState.systemPrompt
        desiredConversation.modelParameters = loadedState.modelParameters
        desiredConversation.contextWindowTokens = loadedState.contextWindowTokens
        if let selectedModel = loadedState.selectedModel, !LLMModel.isDeviceID(desiredConversation.modelId) {
            desiredConversation.modelId = selectedModel.id
        }
        guard var mergedConversation = try? rebasePersistenceConversation(
            desiredConversation,
            base: submittedConversation,
            onto: persistedConversation
        ) else {
            return
        }
        mergedConversation.updatedAt = max(desiredConversation.updatedAt, persistedConversation.updatedAt)
        let hasSameRequestMessages = mergedConversation.messages.elementsEqual(loadedState.messages) {
            $0.hasSameRequestContent(as: $1)
        }
        let retainsContextUsage = hasSameRequestMessages
            && mergedConversation.systemPrompt == loadedState.systemPrompt
            && mergedConversation.contextWindowTokens == loadedState.contextWindowTokens
            && mergedConversation.modelParameters == loadedState.modelParameters
            && mergedConversation.modelId == loadedState.selectedModel?.id
            && mergedConversation.contextSummary == loadedState.conversation?.contextSummary
            && mergedConversation.contextSummaryCursorMessageId
                == loadedState.conversation?.contextSummaryCursorMessageId
        let contextUsage = loadedState.contextUsage
        loadedState.conversation = mergedConversation
        loadedState.messages = mergedConversation.messages
        cancelSpeechIfSourceChanged(in: &loadedState)
        loadedState.systemPrompt = mergedConversation.systemPrompt
        loadedState.modelParameters = mergedConversation.modelParameters
        loadedState.contextWindowTokens = mergedConversation.contextWindowTokens
        reconcilePersistedModel(in: &loadedState)
        if retainsContextUsage {
            loadedState.contextUsage = contextUsage
        } else {
            refreshContextUsage(in: &loadedState)
        }
        state = .loaded(loadedState)
    }

    func rebasePersistenceConversation(
        _ incoming: Conversation,
        base: Conversation,
        onto current: Conversation
    ) throws -> Conversation {
        var normalizedIncoming = incoming
        var normalizedBase = base
        var normalizedCurrent = current
        let incomingIndices = messageIndices(incoming.messages)
        let currentIndices = messageIndices(current.messages)
        for baseIndex in normalizedBase.messages.indices {
            let baseMessage = normalizedBase.messages[baseIndex]
            guard let incomingIndex = incomingIndices[baseMessage.id],
                  let currentIndex = currentIndices[baseMessage.id] else {
                continue
            }
            let incomingMessage = normalizedIncoming.messages[incomingIndex]
            let currentMessage = normalizedCurrent.messages[currentIndex]
            if incomingMessage != baseMessage {
                normalizedCurrent.messages[currentIndex] = incomingMessage
                normalizedBase.messages[baseIndex] = incomingMessage
            } else if currentMessage != baseMessage {
                normalizedBase.messages[baseIndex] = currentMessage
                normalizedIncoming.messages[incomingIndex] = currentMessage
            }
        }
        var rebased = try ConversationRebaser.rebase(
            normalizedIncoming,
            base: normalizedBase,
            onto: normalizedCurrent
        )
        rebased.updatedAt = max(incoming.updatedAt, current.updatedAt)
        return rebased
    }

    private func messageIndices(_ messages: [ChatMessage]) -> [UUID: Int] {
        Dictionary(messages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func contextTools(for loadedState: LoadedState) -> [ToolDefinition] {
        agentToolDefinitions(for: loadedState)
    }

    func generatedImageAttachment(
        data: Data,
        mimeType: String? = nil,
        state _: LoadedState
    ) -> ChatMessage.Attachment? {
        ChatMessage.Attachment(
            type: .image,
            fileName: String(localized: "Generated Image"),
            mimeType: mimeType ?? (try? GeneratedImageDecoder.decode(data: data).mimeType) ?? "image/png",
            fileRelativePath: "",
            transientData: data
        )
    }

    func skillGeneratedFileAttachment(
        _ file: SkillGeneratedFile,
        state _: LoadedState
    ) -> ChatMessage.Attachment? {
        guard let data = file.data, !data.isEmpty else { return nil }
        guard data.count <= SkillGeneratedFile.maximumBytes else {
            LogManager.warning(
                "skillGeneratedFileAttachment: \(file.name) is \(data.count) bytes, over the "
                    + "\(SkillGeneratedFile.maximumBytes) byte limit — skipping"
            )
            return nil
        }
        let mimeType = SkillGeneratedFileInspector.resolveMimeType(
            data: data, declared: file.mimeType, fileName: file.name
        )
        let type: ChatMessage.AttachmentType = SkillGeneratedFileInspector.isImage(mimeType: mimeType) ? .image : .pdf
        return ChatMessage.Attachment(
            type: type,
            fileName: file.name.isEmpty ? String(localized: "Generated File") : file.name,
            mimeType: mimeType,
            fileRelativePath: "",
            transientData: data
        )
    }

    func scheduleErrorDismiss() {
        errorDismissTask?.cancel()
        errorDismissTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, case .loaded(var currentState) = state else { return }
            currentState.errorMessage = nil
            state = .loaded(currentState)
        }
    }

}
