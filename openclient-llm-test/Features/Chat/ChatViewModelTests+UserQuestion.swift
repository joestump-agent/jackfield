//
//  ChatViewModelTests+UserQuestion.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
extension ChatViewModelTests {
    func test_send_stopStreamingTapped_withPendingQuestion_cancelsQuestion() async {
        // Given
        sut.state = .loaded(ChatViewModel.LoadedState(isStreaming: true))
        let question = makeQuestion()
        let coordinator = sut.userQuestionCoordinator
        let task = Task { try await coordinator.answer(question) }
        for _ in 0..<100 {
            if coordinator.pendingQuestion != nil { break }
            await Task.yield()
        }
        guard coordinator.pendingQuestion != nil else {
            task.cancel()
            coordinator.cancelPending()
            _ = try? await task.value
            XCTFail("Expected a pending user question")
            return
        }

        // When
        sut.send(.stopStreamingTapped)

        // Then
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertNil(coordinator.pendingQuestion)
    }

    func test_send_userQuestionSubmitted_answersPendingQuestion() async throws {
        // Given
        let coordinator = sut.userQuestionCoordinator
        let question = makeQuestion()
        let task = Task { try await coordinator.answer(question) }
        for _ in 0..<100 {
            if coordinator.pendingQuestion != nil { break }
            await Task.yield()
        }
        guard coordinator.pendingQuestion != nil else {
            task.cancel()
            coordinator.cancelPending()
            _ = try? await task.value
            XCTFail("Expected a pending user question")
            return
        }

        // When
        sut.send(.userQuestionSubmitted(questionId: question.id, text: "Paris"))

        // Then
        let reply = try await task.value
        XCTAssertEqual(reply, .answered("Paris"))
        XCTAssertNil(coordinator.pendingQuestion)
    }

    func test_send_userQuestionDismissed_declinesPendingQuestion() async throws {
        // Given
        let coordinator = sut.userQuestionCoordinator
        let question = makeQuestion()
        let task = Task { try await coordinator.answer(question) }
        for _ in 0..<100 {
            if coordinator.pendingQuestion != nil { break }
            await Task.yield()
        }
        guard coordinator.pendingQuestion != nil else {
            task.cancel()
            coordinator.cancelPending()
            _ = try? await task.value
            XCTFail("Expected a pending user question")
            return
        }

        // When
        sut.send(.userQuestionDismissed(questionId: question.id))

        // Then
        let reply = try await task.value
        XCTAssertEqual(reply, .declined)
    }

    func test_requestSystemPrompt_askUserDisabled_omitsItsGuidance() {
        // Given
        let settings = MockSettingsManager()
        settings.setIsBuiltInToolEnabled(false, for: .askUser)
        let viewModel = ChatViewModel(settingsManager: settings)

        // When
        let current = ChatViewModel.LoadedState(
            selectedModel: LLMModel(id: "tool-model", capabilities: [.functionCalling]), modelCatalogScope: nil
        )
        let definitions = viewModel.agentToolDefinitions(for: current)
        let prompt = viewModel.requestSystemPrompt(
            "",
            modelCapabilities: [.functionCalling],
            advertisedTools: definitions,
            usesDeviceGuidance: false
        )

        // Then
        XCTAssertFalse(definitions.contains { $0.function.name == AskUserTool.name })
        XCTAssertFalse(prompt.contains("ask_user"))
    }
}

private extension ChatViewModelTests {
    func makeQuestion() -> UserQuestion {
        UserQuestion(
            id: UUID(),
            toolCallId: "call-1",
            toolName: AskUserTool.name,
            content: UserQuestionContent(prompt: "Which city?", choices: [], allowsFreeText: true)
        )
    }
}
