//
//  ChatViewModelTests+LegacyModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension ChatViewModelTests {
    // MARK: - Tests - legacy on-device model IDs

    func test_loadConversation_legacyDeviceModelID_fallsBackToPreferredServerModel() async {
        let first = LLMModel(id: "gpt-4")
        let second = LLMModel(id: "llama3")
        mockFetchModels.result = .success([first, second])
        mockGetChatPreferences.selectedModelId = second.id
        sut.send(.viewAppeared)
        await sut.loadTask?.value

        sut.loadConversation(Conversation(modelId: LLMModel.deviceID(repoID: "Qwen/Qwen3-1.7B-MLX-4bit")))

        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedModel?.id, second.id)
    }

    func test_loadConversation_legacyDeviceModelID_withoutKnownPreferredModel_fallsBackToFirst() async {
        let first = LLMModel(id: "gpt-4")
        let second = LLMModel(id: "llama3")
        mockFetchModels.result = .success([first, second])
        mockGetChatPreferences.selectedModelId = "removed-model"
        sut.send(.viewAppeared)
        await sut.loadTask?.value

        sut.loadConversation(Conversation(modelId: LLMModel.deviceID(repoID: "Qwen/Qwen3-1.7B-MLX-4bit")))

        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedModel?.id, first.id)
    }
}
