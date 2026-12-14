//
//  AgentStreamUseCaseTranscriptTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class AgentStreamUseCaseTranscriptTests: XCTestCase {
    func test_execute_toolRoundWithReasoning_appendsReasoningToTranscriptMessage() async throws {
        // Given
        let call = makeCall()
        let repository = SequentialMockRepo(responses: [
            makeResponse(id: "resp-tool", content: nil, reasoning: "I should check that first.", toolCalls: [call]),
            makeResponse(id: "resp-stop", content: "Answer", reasoning: "Final reasoning", toolCalls: nil)
        ])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)

        // When
        var transcripts: [[ChatMessage]] = []
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Question")],
            model: "gpt-4",
            parameters: .default,
            toolRegistry: ToolRegistry(tools: [])
        ) {
            if case .transcriptAppended(let messages) = event { transcripts.append(messages) }
        }

        // Then
        XCTAssertEqual(transcripts.count, 1)
        let transcript = try XCTUnwrap(transcripts.first)
        XCTAssertEqual(transcript.map(\.role), [.assistant, .tool])
        XCTAssertEqual(transcript.first?.reasoningContent, "I should check that first.")
        XCTAssertNil(transcript.first?.tokenUsage)
        XCTAssertEqual(repository.callIndex, 2)
    }

    func test_execute_toolRoundWithoutReasoning_omitsReasoningOnTranscriptMessage() async throws {
        // Given
        let call = makeCall()
        let repository = SequentialMockRepo(responses: [
            makeResponse(id: "resp-tool", content: nil, reasoning: "", toolCalls: [call]),
            makeResponse(id: "resp-stop", content: "Answer", reasoning: nil, toolCalls: nil)
        ])
        let sut = AgentStreamUseCase(repository: repository, chunkDelay: .zero)

        // When
        var transcript: [ChatMessage]?
        for try await event in sut.execute(
            messages: [ChatMessage(role: .user, content: "Question")],
            model: "gpt-4",
            parameters: .default,
            toolRegistry: ToolRegistry(tools: [])
        ) {
            if case .transcriptAppended(let messages) = event { transcript = messages }
        }

        // Then
        XCTAssertNil(try XCTUnwrap(transcript).first?.reasoningContent)
    }

    // MARK: - Private

    private func makeCall() -> ToolCall {
        ToolCall(id: "call_1", type: "function", function: ToolCallFunction(name: "unknown_tool", arguments: "{}"))
    }

    private func makeResponse(
        id: String,
        content: String?,
        reasoning: String?,
        toolCalls: [ToolCall]?
    ) -> ChatCompletionResponse {
        let finishReason = toolCalls == nil ? "stop" : "tool_calls"
        return ChatCompletionResponse(
            id: id,
            choices: [ChatCompletionResponse.Choice(
                message: ChatCompletionResponse.Message(
                    role: "assistant", content: content, reasoningContent: reasoning, images: nil, toolCalls: toolCalls
                ),
                finishReason: finishReason
            )],
            usage: nil
        )
    }
}
