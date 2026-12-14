//
//  AgentStreamUseCasePresentationTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 27/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
extension AgentStreamUseCaseTests {
    func test_execute_responseWithReasoning_emitsReasoningBeforeContentWithoutLosingText() async throws {
        // Given
        mockRepository.agentCompletionResult = .success(
            makePresentationResponse(content: "Final answer", reasoning: "Think first")
        )

        // When
        var reasoning = ""
        var content = ""
        var didReceiveContent = false
        var reasoningArrivedAfterContent = false
        let stream = sut.execute(
            messages: [ChatMessage(role: .user, content: "Hi")],
            model: "gpt-4",
            parameters: .default,
            toolRegistry: toolRegistry
        )
        for try await event in stream {
            switch event {
            case .reasoning(let text):
                reasoning += text
                reasoningArrivedAfterContent = reasoningArrivedAfterContent || didReceiveContent
            case .token(let text):
                content += text
                didReceiveContent = true
            default:
                break
            }
        }

        // Then
        XCTAssertEqual(reasoning, "Think first")
        XCTAssertEqual(content, "Final answer")
        XCTAssertFalse(reasoningArrivedAfterContent)
    }

    func test_execute_extremelyLongFinalResponse_limitsPresentationUpdates() async throws {
        // Given
        let content = String(repeating: "a", count: 100_000)
        mockRepository.agentCompletionResult = .success(makePresentationResponse(content: content))

        // When
        var tokens: [String] = []
        let stream = sut.execute(
            messages: [ChatMessage(role: .user, content: "Hi")],
            model: "gpt-4",
            parameters: .default,
            toolRegistry: toolRegistry
        )
        for try await event in stream {
            if case .token(let text) = event { tokens.append(text) }
        }

        // Then
        XCTAssertEqual(tokens.joined(), content)
        XCTAssertLessThanOrEqual(tokens.count, 300)
    }

    func test_execute_whitespaceOnlyResponse_retriesWithoutEmittingBlankContent() async throws {
        // Given
        let repository = RecordingAgentRepository(responses: [
            makePresentationResponse(content: " \n\t "),
            makePresentationResponse(content: "Final answer")
        ])
        let whitespaceSUT = AgentStreamUseCase(repository: repository, chunkDelay: .zero)

        // When
        var tokens: [String] = []
        let stream = whitespaceSUT.execute(
            messages: [ChatMessage(role: .user, content: "Hi")],
            model: "gpt-4",
            parameters: .default,
            toolRegistry: ToolRegistry(tools: [GetCurrentDatetimeTool()])
        )
        for try await event in stream {
            if case .token(let text) = event { tokens.append(text) }
        }

        // Then
        XCTAssertEqual(tokens.joined(), "Final answer")
        XCTAssertEqual(repository.requests.count, 2)
        XCTAssertFalse(repository.toolRequests[0]?.isEmpty ?? true)
        XCTAssertNil(repository.toolRequests[1])
    }

    func test_execute_filesOnlyFinalResponse_completesWithoutExtraRound() async throws {
        // Given
        let pngData = Data([0x89, 0x50, 0x4E, 0x47])
        mockRepository.agentCompletionResult = .success(ChatCompletionResponse(
            id: "resp-files",
            choices: [.init(
                message: .init(
                    role: "assistant", content: nil, reasoningContent: nil, images: nil, toolCalls: nil
                ),
                finishReason: "stop"
            )],
            usage: nil,
            litellmGeneratedFiles: [
                SkillGeneratedFile(
                    name: "chart.png", mimeType: "image/png", contentBase64: pngData.base64EncodedString()
                )
            ]
        ))

        // When
        var events: [AgentEvent] = []
        let stream = sut.execute(
            messages: [ChatMessage(role: .user, content: "Hi")],
            model: "gpt-4",
            parameters: .default,
            toolRegistry: toolRegistry
        )
        for try await event in stream {
            events.append(event)
        }

        // Then
        // The generated files count as final content, so no extra tools-less round is forced.
        XCTAssertEqual(mockRepository.agentCompletionCallCount, 1)
        let filesEvent = events.first { if case .skillGeneratedFiles = $0 { return true }; return false }
        guard case .skillGeneratedFiles(let files)? = filesEvent else {
            return XCTFail("Expected a skillGeneratedFiles event, got \(events.count) events")
        }
        XCTAssertEqual(files.first?.name, "chart.png")
        XCTAssertTrue(events.contains { if case .completed = $0 { return true }; return false })
    }
}

private extension AgentStreamUseCaseTests {
    func makePresentationResponse(content: String, reasoning: String? = nil) -> ChatCompletionResponse {
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: content, reasoningContent: reasoning, images: nil, toolCalls: nil
        )
        return ChatCompletionResponse(
            id: "presentation-response",
            choices: [ChatCompletionResponse.Choice(message: message, finishReason: "stop")],
            usage: nil
        )
    }
}
