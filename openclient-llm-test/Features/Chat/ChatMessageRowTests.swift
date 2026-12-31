//
//  ChatMessageRowTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A row is drawn again only when it is no longer equal to the one on screen, so every change it shows has to make it
/// unequal, including the ones that arrive after the message settled.
@MainActor
final class ChatMessageRowTests: XCTestCase {
    // MARK: - Tests

    func test_unchangedChat_makesEqualRows() {
        // Given
        let sut = makeSession()

        // When
        let first = makeRow(sut)
        update(sut) { $0.recordingDuration = 1 }

        // Then
        XCTAssertEqual(first, makeRow(sut))
    }

    func test_messageChange_afterItSettled_makesTheRowUnequal() {
        let changes: [(String, (inout ChatMessage) -> Void)] = [
            ("content", { $0.content = "Edited" }),
            ("reasoning", { $0.reasoningContent = "Hmm" }),
            ("interruption", { $0.responseInterruption = .unknown }),
            ("favourite", { $0.isFavourite = true }),
            ("attachments", { $0.attachments = [
                ChatMessage.Attachment(
                    type: .image, fileName: "a.png", mimeType: "image/png", fileRelativePath: "a.png"
                )
            ] }),
            ("token usage", { $0.tokenUsage = TokenUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3) }),
            ("search results", { $0.webSearchResults = [
                LiteLLMSearchResult(title: "Title", url: "https://example.com", snippet: "Text", date: nil)
            ] })
        ]
        for (name, change) in changes {
            // Given
            let sut = makeSession()
            let settled = makeRow(sut)

            // When
            update(sut) { change(&$0.messages[1]) }

            // Then
            XCTAssertNotEqual(settled, makeRow(sut), name)
        }
    }

    func test_chatChange_theRowShows_makesTheRowUnequal() {
        let changes: [(String, (inout ChatViewModel.LoadedState) -> Void)] = [
            ("speech", { $0.speechPlayback = .playing($0.messages[1].id) }),
            ("speech availability", { $0.ttsModelId = "tts-1" }),
            ("token usage setting", { $0.showTokenUsage.toggle() }),
            ("no longer the last message", { $0.messages.append(ChatMessage(role: .user, content: "More")) }),
            ("streaming", { $0.isStreaming = true }),
            ("running tool", { $0.activeToolCallIds = ["call"] }),
            ("model", { $0.selectedModel = nil }),
            ("fork", { $0.conversation = Conversation(modelId: "gpt-4") }),
            ("remote images", { $0.awaitingModelSelection = true })
        ]
        for (name, change) in changes {
            // Given
            let sut = makeSession()
            let settled = makeRow(sut)

            // When
            update(sut, change)

            // Then
            XCTAssertNotEqual(settled, makeRow(sut), name)
        }
    }

    func test_anotherMessagesSpeech_leavesTheRowEqual() {
        // Given
        let sut = makeSession()
        let settled = makeRow(sut)

        // When
        update(sut) { $0.speechPlayback = .playing($0.messages[0].id) }

        // Then
        XCTAssertEqual(settled, makeRow(sut))
    }

    func test_anotherChatsActions_makeTheRowUnequal() {
        // Given
        let message = ChatMessage(role: .user, content: "Hi")
        let content = ChatMessageRow.Content(message: message)

        // Then
        XCTAssertNotEqual(
            ChatMessageRow(content: content, actions: makeSession()),
            ChatMessageRow(content: content, actions: makeSession())
        )
    }

    // MARK: - Private

    private func makeSession() -> ModelChatSession {
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = LLMModel(id: "gpt-4")
        loadedState.messages = [
            ChatMessage(role: .user, content: "Question"),
            ChatMessage(role: .assistant, content: "Answer")
        ]
        return ModelChatSession(ChatViewModel(state: .loaded(loadedState), settingsManager: MockSettingsManager()))
    }

    private func makeRow(_ session: ModelChatSession) -> ChatMessageRow {
        let value = session.transcriptValue
        return session.row(for: value.messages[1], in: value, showsTip: false)
    }

    private func update(_ session: ModelChatSession, _ change: (inout ChatViewModel.LoadedState) -> Void) {
        guard case .loaded(var loadedState) = session.viewModel.state else { return XCTFail("Expected loaded state") }
        change(&loadedState)
        session.viewModel.state = .loaded(loadedState)
    }
}
