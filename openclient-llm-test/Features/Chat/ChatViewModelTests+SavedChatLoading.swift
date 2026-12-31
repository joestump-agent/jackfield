//
//  ChatViewModelTests+SavedChatLoading.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - Tests — A saved chat does not wait for the model catalog

@MainActor
extension ChatViewModelTests {
    func test_send_viewAppeared_catalogNeverReturns_showsTheSavedChatAndSaysWhyItCannotSend() async throws {
        // Given
        let gate = TestAsyncGate()
        mockFetchModels.gate = gate
        sut.send(.conversationLoaded(savedChat(modelId: "gpt-4")))

        // When
        sut.send(.viewAppeared)

        // Then: nothing was awaited, so the transcript is there before the first frame.
        let opened = try requireLoadedState(of: sut)
        XCTAssertEqual(opened.messages.map(\.content), ["Saved question"])
        XCTAssertNil(opened.selectedModel)
        XCTAssertNotNil(opened.modelUnavailableReason)

        // When
        sut.send(.inputChanged("Hello"))
        sut.send(.sendTapped)

        // Then
        XCTAssertFalse(ModelChatSession(sut).canSend)
        XCTAssertNil(sut.streamTask)
        XCTAssertEqual(try requireLoadedState(of: sut).inputText, "Hello")
        XCTAssertEqual(try requireLoadedState(of: sut).messages.count, 1)
        sut.send(.viewDisappeared)
        await gate.open()
    }

    func test_send_viewAppeared_catalogArrives_resolvesTheSavedModelAndAllowsSending() async throws {
        // Given
        let gate = TestAsyncGate()
        mockFetchModels.gate = gate
        mockFetchModels.result = .success([LLMModel(id: "first"), LLMModel(id: "gpt-4")])
        sut.send(.conversationLoaded(savedChat(modelId: "gpt-4")))
        sut.send(.viewAppeared)
        sut.send(.inputChanged("Draft"))

        // When
        await gate.open()
        await sut.loadTask?.value

        // Then
        let loaded = try requireLoadedState(of: sut)
        XCTAssertEqual(loaded.selectedModel?.id, "gpt-4")
        XCTAssertNil(loaded.modelUnavailableReason)
        XCTAssertEqual(loaded.inputText, "Draft", "What was typed while waiting stays.")
        XCTAssertTrue(ModelChatSession(sut).canSend)
    }

    func test_session_catalogArrivesLate_firstFrameShowsTheChatAndThePickerFollows() async throws {
        // Given
        let gate = TestAsyncGate()
        mockFetchModels.gate = gate
        mockFetchModels.result = .success([LLMModel(id: "first"), LLMModel(id: "gpt-4")])
        let session = ModelChatSession(sut)
        sut.send(.conversationLoaded(savedChat(modelId: "gpt-4")))
        XCTAssertTrue(session.isScreenLoading)

        // When
        session.screenAppeared()

        // Then: what the screen draws from is settled before anything is awaited.
        XCTAssertFalse(session.isScreenLoading)
        XCTAssertEqual(session.navigationTitle, "Saved question")
        XCTAssertEqual(session.transcriptValue.messages.map(\.content), ["Saved question"])
        XCTAssertTrue(session.availableModels.isEmpty)
        XCTAssertNil(session.selectedModel)
        let question = try XCTUnwrap(session.transcriptValue.messages.first)
        XCTAssertFalse(session.row(for: question, in: session.transcriptValue, showsTip: false).content.canEdit)

        // When
        await gate.open()
        await sut.loadTask?.value

        // Then
        XCTAssertEqual(session.availableModels.map(\.id), ["first", "gpt-4"])
        XCTAssertEqual(session.selectedModel?.id, "gpt-4")
        XCTAssertTrue(session.row(for: question, in: session.transcriptValue, showsTip: false).content.canEdit)
    }

    func test_send_viewAppeared_knownCatalog_isReadyToSendWithoutWaiting() async throws {
        // Given
        let gate = TestAsyncGate()
        mockFetchModels.gate = gate
        mockFetchModels.lastKnownModels = [LLMModel(id: "first"), LLMModel(id: "gpt-4")]
        mockFetchModels.result = .success([LLMModel(id: "first"), LLMModel(id: "gpt-4", capabilities: [.vision])])
        sut.send(.conversationLoaded(savedChat(modelId: "gpt-4")))

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertFalse(ModelChatSession(sut).isScreenLoading)
        XCTAssertEqual(try requireLoadedState(of: sut).selectedModel?.id, "gpt-4")
        XCTAssertNil(try requireLoadedState(of: sut).modelUnavailableReason)

        // When
        await gate.open()
        await sut.loadTask?.value

        // Then
        XCTAssertEqual(try requireLoadedState(of: sut).selectedModel?.capabilities, [.vision])
    }

    func test_send_viewAppeared_knownCatalogLacksTheSavedModel_waitsInsteadOfPickingAnother() async throws {
        // Given
        let gate = TestAsyncGate()
        mockFetchModels.gate = gate
        mockFetchModels.lastKnownModels = [LLMModel(id: "first")]
        mockFetchModels.result = .success([LLMModel(id: "first"), LLMModel(id: "new")])
        sut.send(.conversationLoaded(savedChat(modelId: "new")))

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertNil(try requireLoadedState(of: sut).selectedModel)

        // When
        await gate.open()
        await sut.loadTask?.value

        // Then
        XCTAssertEqual(try requireLoadedState(of: sut).selectedModel?.id, "new")
    }

    func test_send_viewAppeared_catalogFails_keepsTheChatAndTheReason() async throws {
        // Given
        mockFetchModels.result = .failure(APIError.serverUnreachable)
        sut.send(.conversationLoaded(savedChat(modelId: "gpt-4")))

        // When
        sut.send(.viewAppeared)
        await sut.loadTask?.value

        // Then: the banner goes away after a few seconds, the reason does not.
        var loaded = try requireLoadedState(of: sut)
        XCTAssertNotNil(loaded.errorMessage)
        loaded.errorMessage = nil
        XCTAssertNotNil(loaded.modelUnavailableReason)
        XCTAssertFalse(loaded.isModelCatalogPending)
        XCTAssertEqual(loaded.messages.map(\.content), ["Saved question"])
        sut.errorDismissTask?.cancel()
    }

    func test_send_viewAppeared_refreshFailsWithAKnownCatalog_keepsTheModel() async throws {
        // Given
        mockFetchModels.lastKnownModels = [LLMModel(id: "gpt-4")]
        mockFetchModels.result = .failure(APIError.serverUnreachable)
        sut.send(.conversationLoaded(savedChat(modelId: "gpt-4")))

        // When
        sut.send(.viewAppeared)
        await sut.loadTask?.value

        // Then
        XCTAssertEqual(try requireLoadedState(of: sut).selectedModel?.id, "gpt-4")
        XCTAssertEqual(try requireLoadedState(of: sut).availableModels.map(\.id), ["gpt-4"])
    }

    func test_send_viewAppeared_usableCatalog_allowsSendingBeforeTheSlowLookupEnds() async throws {
        // Given
        let gate = TestAsyncGate()
        mockFetchModels.gate = gate
        mockFetchModels.usableModels = [LLMModel(id: "gpt-4")]
        mockFetchModels.result = .success([LLMModel(id: "gpt-4", capabilities: [.functionCalling])])
        sut.send(.conversationLoaded(savedChat(modelId: "gpt-4")))

        // When
        sut.send(.viewAppeared)
        await waitUntil { (try? self.requireLoadedState(of: self.sut))?.selectedModel != nil }
        await gate.open()
        await sut.loadTask?.value
        await sut.mcpDiscoveryTask?.value

        // Then
        XCTAssertEqual(try requireLoadedState(of: sut).selectedModel?.capabilities, [.functionCalling])
        XCTAssertEqual(mockFetchMCPTools.executeCallCount, 1)
    }

    func test_send_viewAppeared_defaultModelCleared_keepsWaitingForAChoice() async throws {
        // Given
        sut.settingsManager.setSelectedModelId(nil)
        mockFetchModels.lastKnownModels = [LLMModel(id: "server")]
        mockFetchModels.result = .success([LLMModel(id: "server")])

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertTrue(try requireLoadedState(of: sut).awaitingModelSelection)
        await sut.loadTask?.value
        XCTAssertTrue(try requireLoadedState(of: sut).awaitingModelSelection)
        XCTAssertNil(try requireLoadedState(of: sut).selectedModel)
    }

    func test_observeMCPToolSettingsChanges_serverChangedWhileLoading_dropsTheOldServersModels() async throws {
        // Given
        let gate = TestAsyncGate()
        mockFetchModels.gate = gate
        mockFetchModels.lastKnownModels = [LLMModel(id: "old")]
        mockFetchModels.result = .success([LLMModel(id: "old")])
        sut.send(.conversationLoaded(savedChat(modelId: "old")))
        sut.send(.viewAppeared)
        await waitUntil { self.mockFetchModels.executeCallCount == 1 }
        XCTAssertEqual(try requireLoadedState(of: sut).selectedModel?.id, "old")

        // When
        mockFetchModels.gate = nil
        mockFetchModels.lastKnownModels = nil
        mockFetchModels.result = .success([LLMModel(id: "replacement")])
        sut.settingsManager.setServerBaseURL("https://second.test")
        await waitUntil {
            NotificationCenter.default.post(name: .mcpToolSettingsDidChange, object: nil)
            return self.mockFetchModels.executeCallCount == 2
        }
        await waitUntil { (try? self.requireLoadedState(of: self.sut))?.selectedModel?.id == "replacement" }
        await gate.open()
        await yieldRepeatedly()

        // Then: the old server's answer arrives last, and changes nothing.
        XCTAssertEqual(try requireLoadedState(of: sut).availableModels.map(\.id), ["replacement"])
        XCTAssertEqual(try requireLoadedState(of: sut).messages.map(\.content), ["Saved question"])
    }

    // MARK: - Helpers

    private func savedChat(modelId: String) -> Conversation {
        Conversation(modelId: modelId, messages: [ChatMessage(role: .user, content: "Saved question")])
    }

    private func yieldRepeatedly() async {
        for _ in 0..<50 { await Task.yield() }
    }
}
