//
//  ChatViewModelTests+AwaitingSelection.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// A chat waits for a selection when the user cleared the default model. It has no model, and server tools stay
// off until they choose one.
@MainActor
extension ChatViewModelTests {
    func test_send_awaitingSelection_keepsServerToolsOffUntilModelSelected() async throws {
        // Given
        let model = LLMModel(id: "server", capabilities: [.functionCalling])
        setAwaitingState(models: [model], webSearchConfigured: true)

        // When
        sut.send(.mcpButtonTapped)
        sut.send(.webSearchToggled)

        // Then
        XCTAssertNil(sut.mcpDiscoveryTask)
        XCTAssertFalse(try currentState().isWebSearchEnabled)
        var gated = try currentState()
        gated.selectedModel = model
        gated.isWebSearchEnabled = true
        XCTAssertFalse(advertisesWebSearch(gated))
        gated.awaitingModelSelection = false
        XCTAssertTrue(advertisesWebSearch(gated))

        // When
        sut.send(.modelSelected(model))
        await sut.mcpDiscoveryTask?.value

        // Then
        XCTAssertFalse(try currentState().awaitingModelSelection)
        XCTAssertEqual(try currentState().selectedModel, model)
        XCTAssertEqual(mockFetchMCPTools.executeCallCount, 1)
    }

    func test_send_awaitingSelectionWithUnlistedModel_keepsWaiting() throws {
        setAwaitingState(models: [LLMModel(id: "server")])

        sut.send(.modelSelected(LLMModel(id: "removed")))

        XCTAssertTrue(try currentState().awaitingModelSelection)
        XCTAssertNil(try currentState().selectedModel)
        XCTAssertNil(mockSaveSelectedModel.savedModelId)
    }

    func test_conversationLoaded_sameAwaitingChatWithSavedModel_endsWaitAndDiscoversTools() async throws {
        // Given
        let first = LLMModel(id: "first")
        let chosen = LLMModel(id: "chosen")
        var conversation = Conversation(modelId: "")
        setAwaitingState(models: [first, chosen], conversation: conversation)

        // When
        conversation.modelId = chosen.id
        sut.send(.conversationLoaded(conversation))
        await sut.mcpDiscoveryTask?.value

        // Then
        XCTAssertEqual(try currentState().selectedModel, chosen)
        XCTAssertFalse(try currentState().awaitingModelSelection)
        XCTAssertEqual(mockFetchMCPTools.executeCallCount, 1)
    }

    func test_observeMCPToolSettingsChanges_awaitingSelection_reloadsCatalogWithoutDiscovery() async throws {
        // Given
        let replacement = LLMModel(id: "replacement")
        mockFetchModels.result = .success([replacement])
        setAwaitingState(models: [LLMModel(id: "original")])

        // When
        sut.settingsManager.setServerBaseURL("https://second.test")
        for _ in 0..<100 where sut.loadTask == nil {
            NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
            await Task.yield()
        }
        await sut.loadTask?.value

        // Then
        XCTAssertEqual(try currentState().availableModels, [replacement])
        XCTAssertTrue(try currentState().awaitingModelSelection)
        XCTAssertNil(try currentState().selectedModel)
        XCTAssertEqual(mockFetchMCPTools.executeCallCount, 0)
    }

    func test_prepareSharedAttachments_awaitingSelection_keepsImageWithoutSending() async throws {
        // Given
        let model = LLMModel(id: "vision", capabilities: [.vision])
        setAwaitingState(models: [model], inputText: "Describe")
        let image = ShareExtensionItem.Attachment(
            fileName: "photo.jpg", mimeType: "image/jpeg", relativePath: "SharePending/photo.jpg"
        )
        let bytes = Data([1, 2, 3])
        defer { sut.errorDismissTask?.cancel() }

        // When
        sut.prepareSharedAttachments([image]) { _ in bytes }
        await waitForAttachmentTask(try XCTUnwrap(sut.attachmentPreparationTask))
        sut.send(.sendTapped)

        // Then
        XCTAssertNil(sut.streamTask)
        XCTAssertNotNil(try currentState().errorMessage)
        XCTAssertFalse(try currentState().canAttachImages)
        XCTAssertEqual(try currentState().pendingAttachments.compactMap(\.transientData), [bytes])

        // When
        sut.send(.modelSelected(model))

        // Then
        XCTAssertTrue(try currentState().canAttachImages)
        XCTAssertEqual(try currentState().pendingAttachments.compactMap(\.transientData), [bytes])
        XCTAssertEqual(try currentState().inputText, "Describe")
    }

    func test_send_droppedImageWhileAwaitingSelection_doesNotStageImage() async throws {
        setAwaitingState(models: [LLMModel(id: "server")], inputText: "Draft")
        defer { sut.errorDismissTask?.cancel() }

        sut.send(.itemsDropped([.init { .file(Data([1]), "drop.jpg", .image) }]))
        await waitForAttachmentTask(try XCTUnwrap(sut.attachmentPreparationTask))

        XCTAssertTrue(try currentState().pendingAttachments.isEmpty)
        XCTAssertEqual(try currentState().inputText, "Draft")
        XCTAssertNotNil(try currentState().errorMessage)
    }

    func test_send_awaitingSelection_doesNotSpeakOrRecord() throws {
        // Given
        let message = ChatMessage(role: .assistant, content: "Private answer")
        let synthesis = configureSpeech(messages: [message])
        var current = try currentState()
        current.selectedModel = nil
        current.awaitingModelSelection = true
        current.transcriptionModelId = LLMModel.appleSpeechRecognition.id
        XCTAssertNotNil(current.ttsModelId)
        sut.state = .loaded(current)

        // When
        sut.send(.speakMessageTapped(message))
        sut.send(.startRecordingTapped)

        // Then
        XCTAssertNil(sut.speechTask)
        XCTAssertTrue(synthesis.texts.isEmpty)
        XCTAssertNil(sut.recordingStartTask)
        XCTAssertTrue(ChatMessageListState(loadedState: current).blocksRemoteImages)
    }

    // MARK: - Helpers

    private func setAwaitingState(
        models: [LLMModel],
        conversation: Conversation? = nil,
        inputText: String = "",
        webSearchConfigured: Bool = false
    ) {
        sut.settingsManager.setServerBaseURL("https://example.test")
        sut.settingsManager.setSelectedModelId(nil)
        var current = ChatViewModel.LoadedState(
            conversation: conversation,
            inputText: inputText,
            availableModels: models,
            modelCatalogScope: sut.settingsManager.getMCPAuthorizationScope(),
            isWebSearchToolConfigured: webSearchConfigured
        )
        current.awaitingModelSelection = true
        sut.state = .loaded(current)
    }

    private func advertisesWebSearch(_ state: ChatViewModel.LoadedState) -> Bool {
        sut.agentToolDefinitions(for: state).contains { $0.function.name == BuiltInTool.webSearch.rawValue }
    }

    private func currentState() throws -> ChatViewModel.LoadedState {
        try XCTUnwrap({
            if case .loaded(let current) = sut.state { return current }
            return nil
        }(), "Expected loaded state")
    }
}
