//
//  ModelChatSessionTests+Regeneration.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension ModelChatSessionTests {
    func test_regenerateStarters_afterLoadingEmptyChat_generatesPool() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "gpt-4")])
        let replacements = [ConversationStarter(icon: "lightbulb", text: "New starter")]
        mockGetConversationStarters.regeneratedStarters = replacements

        // When
        let sut = try makeSession()
        sut.screenAppeared()

        // Then
        await waitUntil {
            guard mockGetConversationStarters.regenerateIfNeededCallCount == 1 else { return false }
            guard case .loaded(let state) = sut.viewModel.state else { return false }
            return state.conversationStarters.map(\.text) == ["New starter"]
        }
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 1)
        XCTAssertEqual(mockGetConversationStarters.lastRegenerationContext, .model)
    }

    func test_reevaluateStarters_withFreshPool_makesNoCall() throws {
        // Given
        mockGetConversationStarters.staleOrMissing = false
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))

        // When
        sut.reevaluateStarters()

        // Then
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 0)
        XCTAssertEqual(mockGetConversationStarters.regenerateCallCount, 0)
    }

    func test_reevaluateStarters_duringGeneration_coalescesTriggers() async throws {
        // Given
        let gate = TestAsyncGate()
        mockGetConversationStarters.regenerationGate = gate
        mockGetConversationStarters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let sut = try makeSession(state: .loaded(ChatViewModel.LoadedState()))

        // When
        sut.reevaluateStarters()
        await waitUntil { mockGetConversationStarters.regenerateIfNeededCallCount == 1 }
        sut.reevaluateStarters()
        await Task.yield()

        // Then
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 1)
        await gate.open()
        await waitUntil {
            guard case .loaded(let state) = sut.viewModel.state else { return false }
            return state.conversationStarters.map(\.text) == ["New starter"]
        }
        XCTAssertEqual(mockGetConversationStarters.regenerateIfNeededCallCount, 1)
    }

    func test_targetSwitch_reevaluatesStarters() async throws {
        // Given
        let first = LLMModel(id: "first")
        let second = LLMModel(id: "second")
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = first
        loadedState.availableModels = [first, second]
        mockGetConversationStarters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let sut = try makeSession(state: .loaded(loadedState))

        // When
        _ = ChatTargetSwitch.selectModel(from: .model(sut), second)

        // Then
        await waitUntil { mockGetConversationStarters.regenerateIfNeededCallCount == 1 }
        XCTAssertEqual(mockGetConversationStarters.lastRegenerationContext, .model)
    }

    func test_customizationModelChange_reevaluatesStarters() async throws {
        // Given
        let settings = MockSettingsManager()
        settings.selectedCustomizationModelId = "old-model"
        mockGetConversationStarters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let sut = try makeSession(
            state: .loaded(ChatViewModel.LoadedState()),
            settingsManager: settings
        )
        await Task.yield()

        // When
        settings.setSelectedCustomizationModelId("new-model")
        NotificationCenter.default.post(name: .customizationModelDidChange, object: nil)

        // Then
        await waitUntil { mockGetConversationStarters.regenerateIfNeededCallCount == 1 }
        XCTAssertEqual(mockGetConversationStarters.lastRegenerationContext, .model)
    }
}
