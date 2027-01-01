//
//  ChatRepository+AgentStreaming.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 01/10/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ChatRepository {
    func streamAgentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) -> AsyncThrowingStream<AgentCompletionEvent, Error> {
        // Native image rounds retain their image-first completion and request timeout policy.
        // Only server-side sandbox skills buffer: LiteLLM runs their sandbox loop and attaches
        // `_litellm_generated_files` on complete responses. Prompt-only skills stay on SSE.
        if responseModalities?.contains("image") == true || skillContainer?.hasServerSideSandboxSkills == true {
            return bufferedAgentCompletion(messages: messages, model: model, parameters: parameters, tools: tools)
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let completionMessages = try await makeCompletionMessages(from: messages, advertising: tools)
                    try Task.checkCancellation()
                    let request = ChatCompletionRequest(
                        model: LLMModel.serverWireID(for: model),
                        messages: completionMessages,
                        stream: true,
                        temperature: parameters.temperature,
                        maxTokens: parameters.maxTokens,
                        topP: parameters.topP,
                        streamOptions: ChatStreamOptions(includeUsage: true),
                        modalities: responseModalities,
                        tools: tools,
                        toolChoice: tools != nil ? "auto" : nil,
                        container: skillContainer(advertising: tools)
                    )
                    let dataStream = apiClient.streamRequest(endpoint: "chat/completions", body: request)
                    await receiveAgentStream(dataStream, continuation: continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Decodes and assembles the round away from the main actor.
    @concurrent
    private func receiveAgentStream(
        _ dataStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<AgentCompletionEvent, Error>.Continuation
    ) async {
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            var accumulator = AgentCompletionAccumulator()
            var hasToolCalls = false
            for try await data in dataStream {
                try Task.checkCancellation()
                let chunk: ChatCompletionStreamResponse
                do {
                    chunk = try decoder.decode(ChatCompletionStreamResponse.self, from: data)
                } catch {
                    throw APIError.decodingError
                }
                if !hasToolCalls,
                   chunk.choices.first(where: { ($0.index ?? 0) == 0 })?.delta.toolCalls?.isEmpty == false {
                    hasToolCalls = true
                    continuation.yield(.toolCallsDetected)
                }
                let delta = try accumulator.append(chunk)
                guard !hasToolCalls else { continue }
                if let reasoning = delta?.reasoningContent, !reasoning.isEmpty {
                    continuation.yield(.reasoning(reasoning))
                }
                if let content = delta?.content, !content.isEmpty {
                    continuation.yield(.token(content))
                }
            }
            try Task.checkCancellation()
            continuation.yield(.completed(try accumulator.completedResponse()))
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }
}

extension ChatRepositoryProtocol {
    func streamAgentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) -> AsyncThrowingStream<AgentCompletionEvent, Error> {
        bufferedAgentCompletion(messages: messages, model: model, parameters: parameters, tools: tools)
    }

    func bufferedAgentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) -> AsyncThrowingStream<AgentCompletionEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    let response = try await agentCompletion(
                        messages: messages, model: model, parameters: parameters, tools: tools
                    )
                    try Task.checkCancellation()
                    continuation.yield(.completed(response))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
