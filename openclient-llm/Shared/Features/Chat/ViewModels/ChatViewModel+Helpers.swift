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
        let didPersist: Bool
        let durableConversation: Conversation?
    }

    private struct PersistenceSnapshot {
        let conversation: Conversation
        let expectedBase: Conversation?
        let initialFolderID: UUID?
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
        let previousTask = persistenceTask
        persistenceGeneration += 1
        let generation = persistenceGeneration
        let resetGeneration = persistenceResetGeneration
        queuedPersistenceConversation = snapshot.conversation
        // Holds the chat until its save has run: switching chats releases it right after its last edit.
        let task = Task {
            let previousResult = await withTaskCancellationHandler {
                await previousTask?.value
            } onCancel: {
                previousTask?.cancel()
            }
            guard !Task.isCancelled, resetGeneration == persistenceResetGeneration else {
                return PersistenceResult(didPersist: false, durableConversation: nil)
            }
            return await persistSnapshot(
                snapshot,
                previousResult: previousResult,
                generation: generation,
                resetGeneration: resetGeneration
            )
        }
        persistenceTask = task
        return task
    }

    private func persistSnapshot(
        _ snapshot: PersistenceSnapshot,
        previousResult: PersistenceResult?,
        generation: Int,
        resetGeneration: Int
    ) async -> PersistenceResult {
        do {
            let durableBase = previousResult?.durableConversation?.id == snapshot.conversation.id
                ? previousResult?.durableConversation
                : persistenceBase?.id == snapshot.conversation.id
                    ? persistenceBase
                    : snapshot.expectedBase
            let submittedConversation: Conversation
            if let localBase = snapshot.expectedBase, let durableBase, localBase != durableBase {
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
                creationPlacement: previousResult?.durableConversation?.id == submittedConversation.id
                    ? nil : snapshot.initialFolderID.map(ConversationCreationPlacement.folder)
            )
            guard !Task.isCancelled, resetGeneration == persistenceResetGeneration else {
                return PersistenceResult(didPersist: false, durableConversation: nil)
            }
            applyPersistedConversation(persisted, submittedConversation: submittedConversation)
            NotificationCenter.default.post(name: .conversationDidUpdate, object: nil)
            onConversationUpdated?()
            finishPersistenceIfCurrent(generation)
            return PersistenceResult(didPersist: true, durableConversation: persisted)
        } catch {
            LogManager.error("persistConversation failed: \(error)")
            finishPersistenceIfCurrent(generation)
            return PersistenceResult(didPersist: false, durableConversation: nil)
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
        for baseIndex in normalizedBase.messages.indices {
            let baseMessage = normalizedBase.messages[baseIndex]
            guard let incomingIndex = normalizedIncoming.messages.firstIndex(where: { $0.id == baseMessage.id }),
                  let currentIndex = normalizedCurrent.messages.firstIndex(where: { $0.id == baseMessage.id }) else {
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
