//
//  ChatRepository.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol ChatRepositoryProtocol: Sendable {
    var checksTokenizedPrompt: Bool { get }

    func sendMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) async throws -> (String, TokenUsage?)
    func streamMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) -> AsyncThrowingStream<StreamChunk, Error>
    func agentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) async throws -> ChatCompletionResponse
    func streamAgentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) -> AsyncThrowingStream<AgentCompletionEvent, Error>
}

extension ChatRepositoryProtocol {
    var checksTokenizedPrompt: Bool { false }
}

nonisolated enum StreamChunk: Sendable {
    case token(String)
    case reasoning(String)
    case usage(TokenUsage)
    case image(Data)
    case generatedFiles([SkillGeneratedFile])
}

struct ChatRepository: ChatRepositoryProtocol {
    // MARK: - Properties

    let apiClient: APIClientProtocol
    private let attachmentRepository: AttachmentRepositoryProtocol
    private let attachmentParts: AttachmentPartCache?
    let responseModalities: [String]?
    let enabledSkillIds: [String]
    private let requestTimeoutInterval: TimeInterval
    let skillCatalogCache = SkillCatalogCache()

    // MARK: - Init

    init(
        apiClient: APIClientProtocol = APIClient(),
        attachmentRepository: AttachmentRepositoryProtocol = AttachmentRepository(),
        attachmentParts: AttachmentPartCache? = nil,
        responseModalities: [String]? = nil,
        enabledSkillIds: [String] = [],
        requestTimeoutInterval: TimeInterval = 60
    ) {
        self.apiClient = apiClient
        self.attachmentRepository = attachmentRepository
        self.attachmentParts = attachmentParts
        self.responseModalities = responseModalities
        self.enabledSkillIds = enabledSkillIds
        self.requestTimeoutInterval = requestTimeoutInterval
    }

    // MARK: - Public

    func sendMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) async throws -> (String, TokenUsage?) {
        LogManager.info("sendMessage model=\(model) messages=\(messages.count)")
        let completionMessages = try await makeCompletionMessages(from: messages)
        let request = ChatCompletionRequest(
            model: LLMModel.serverWireID(for: model),
            messages: completionMessages,
            stream: false,
            temperature: parameters.temperature,
            maxTokens: parameters.maxTokens,
            topP: parameters.topP,
            streamOptions: nil,
            modalities: nil,
            tools: nil,
            toolChoice: nil,
            container: skillContainer
        )

        var generationTimer = GenerationTimer()
        generationTimer.start()
        let response: ChatCompletionResponse = try await apiClient.request(
            endpoint: "chat/completions",
            method: .post,
            body: request
        )

        guard let content = response.choices.first?.message.content else {
            LogManager.error("sendMessage: no content in response")
            throw APIError.invalidResponse
        }

        let generationSeconds = generationTimer.elapsedSeconds()
        let tokenUsage = response.usage.map { makeTokenUsage($0, generationSeconds: generationSeconds) }
        LogManager.success("sendMessage done \(content.count) chars tokens=\(tokenUsage?.totalTokens ?? 0)")
        return (content, tokenUsage)
    }

    func streamMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) -> AsyncThrowingStream<StreamChunk, Error> {
        LogManager.info("streamMessage model=\(model) messages=\(messages.count)")
        if skillContainer?.hasServerSideSandboxSkills == true {
            // LiteLLM only runs the skills sandbox loop on complete responses, so skill-enabled
            // chats buffer one completion and re-emit it as stream chunks.
            return bufferedStreamMessage(
                messages: messages, model: model, parameters: parameters
            )
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let completionMessages = try await makeCompletionMessages(from: messages)
                    let request = ChatCompletionRequest(
                        model: LLMModel.serverWireID(for: model),
                        messages: completionMessages,
                        stream: true,
                        temperature: parameters.temperature,
                        maxTokens: parameters.maxTokens,
                        topP: parameters.topP,
                        streamOptions: ChatStreamOptions(includeUsage: true),
                        modalities: responseModalities,
                        tools: nil,
                        toolChoice: nil,
                        container: skillContainer
                    )
                    let dataStream = apiClient.streamRequest(endpoint: "chat/completions", body: request)
                    await runStream(dataStream: dataStream, continuation: continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func agentCompletion(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters,
        tools: [ToolDefinition]?
    ) async throws -> ChatCompletionResponse {
        LogManager.info("agentCompletion model=\(model) messages=\(messages.count) tools=\(tools?.count ?? 0)")
        let completionMessages = try await makeCompletionMessages(from: messages, advertising: tools)
        let request = ChatCompletionRequest(
            model: LLMModel.serverWireID(for: model),
            messages: completionMessages,
            stream: false,
            temperature: parameters.temperature,
            maxTokens: parameters.maxTokens,
            topP: parameters.topP,
            streamOptions: nil,
            modalities: responseModalities,
            tools: tools,
            toolChoice: tools != nil ? "auto" : nil,
            container: skillContainer(advertising: tools)
        )
        let response: ChatCompletionResponse = try await apiClient.request(
            endpoint: "chat/completions",
            method: .post,
            body: request,
            timeoutInterval: requestTimeoutInterval
        )
        LogManager.success("agentCompletion done finishReason=\(response.choices.first?.finishReason ?? "nil")")
        return response
    }
}

// MARK: - Private

extension ChatRepository {
    /// Every enabled skill, for a request that offers no tools: the model has no other way to read one.
    var skillContainer: SkillContainer? {
        enabledSkillIds.isEmpty ? nil : SkillContainer(skillIds: enabledSkillIds)
    }

    func makeTokenUsage(_ usage: ChatCompletionResponse.Usage, generationSeconds: Double?) -> TokenUsage {
        makeTokenUsage(
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            totalTokens: usage.totalTokens,
            generationSeconds: generationSeconds
        )
    }

    nonisolated func makeTokenUsage(
        _ usage: ChatCompletionStreamResponse.Usage,
        generationSeconds: Double?
    ) -> TokenUsage {
        makeTokenUsage(
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            totalTokens: usage.totalTokens,
            generationSeconds: generationSeconds
        )
    }

    private nonisolated func makeTokenUsage(
        promptTokens: Int?,
        completionTokens: Int?,
        totalTokens: Int?,
        generationSeconds: Double?
    ) -> TokenUsage {
        TokenUsage(
            promptTokens: promptTokens ?? 0,
            completionTokens: completionTokens ?? 0,
            totalTokens: totalTokens ?? 0,
            generationSeconds: generationSeconds
        )
    }

    private func bufferedStreamMessage(
        messages: [ChatMessage],
        model: String,
        parameters: ModelParameters
    ) -> AsyncThrowingStream<StreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    var generationTimer = GenerationTimer()
                    generationTimer.start()
                    let completionMessages = try await makeCompletionMessages(from: messages)
                    let request = ChatCompletionRequest(
                        model: LLMModel.serverWireID(for: model),
                        messages: completionMessages,
                        stream: false,
                        temperature: parameters.temperature,
                        maxTokens: parameters.maxTokens,
                        topP: parameters.topP,
                        streamOptions: nil,
                        modalities: responseModalities,
                        tools: nil,
                        toolChoice: nil,
                        container: skillContainer
                    )
                    let response: ChatCompletionResponse = try await apiClient.request(
                        endpoint: "chat/completions",
                        method: .post,
                        body: request,
                        timeoutInterval: requestTimeoutInterval
                    )
                    try Task.checkCancellation()
                    await yieldBufferedStreamChunks(
                        response,
                        generationSeconds: generationTimer.elapsedSeconds(),
                        continuation: continuation
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func yieldBufferedStreamChunks(
        _ response: ChatCompletionResponse,
        generationSeconds: Double?,
        continuation: AsyncThrowingStream<StreamChunk, Error>.Continuation
    ) async {
        let choice = response.choices.first
        if let reasoning = choice?.message.reasoningContent, !reasoning.isEmpty {
            continuation.yield(.reasoning(reasoning))
        }
        if let content = choice?.message.content, !content.isEmpty {
            continuation.yield(.token(content))
        }
        for item in choice?.message.images ?? [] {
            guard let image = try? await GeneratedImageDecoder.decodeInBackground(dataURL: item.imageUrl.url) else {
                continue
            }
            continuation.yield(.image(image.data))
        }
        if let usage = response.usage {
            continuation.yield(.usage(makeTokenUsage(usage, generationSeconds: generationSeconds)))
        }
        if let files = response.litellmGeneratedFiles, !files.isEmpty {
            continuation.yield(.generatedFiles(files))
        }
    }

    /// Decodes the reply, images included, away from the main actor.
    @concurrent
    private func runStream(
        dataStream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<StreamChunk, Error>.Continuation
    ) async {
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            var totalChars = 0
            var imageChunks = 0
            var generationTimer = GenerationTimer()
            for try await data in dataStream {
                guard !Task.isCancelled else { break }
                let chunk: ChatCompletionStreamResponse
                do {
                    chunk = try decoder.decode(ChatCompletionStreamResponse.self, from: data)
                } catch {
                    LogManager.warning("streamMessage skipping undecodable chunk (\(data.count) bytes)")
                    continue
                }
                if let content = chunk.choices.first?.delta.content {
                    totalChars += content.count
                    generationTimer.start()
                    continuation.yield(.token(content))
                }
                if let reasoning = chunk.choices.first?.delta.reasoningContent {
                    generationTimer.start()
                    continuation.yield(.reasoning(reasoning))
                }
                if let images = chunk.choices.first?.delta.images {
                    for item in images {
                        let image = try GeneratedImageDecoder.decode(dataURL: item.imageUrl.url)
                        imageChunks += 1
                        LogManager.debug("streamMessage image chunk \(imageChunks) \(image.data.count) bytes")
                        continuation.yield(.image(image.data))
                    }
                }
                if let usage = chunk.usage {
                    let tokenUsage = makeTokenUsage(usage, generationSeconds: generationTimer.elapsedSeconds())
                    let usageLog = "prompt=\(tokenUsage.promptTokens) completion=\(tokenUsage.completionTokens)"
                    LogManager.debug("streamMessage usage \(usageLog) total=\(tokenUsage.totalTokens)")
                    continuation.yield(.usage(tokenUsage))
                }
                if let files = chunk.litellmGeneratedFiles, !files.isEmpty {
                    continuation.yield(.generatedFiles(files))
                }
            }
            LogManager.success("streamMessage finished totalChars=\(totalChars) imageChunks=\(imageChunks)")
            continuation.finish()
        } catch {
            LogManager.error("streamMessage decoding/stream error: \(error)")
            continuation.finish(throwing: error)
        }
    }

    nonisolated func buildCompletionMessage(_ message: ChatMessage) -> ChatCompletionMessage {
        // Tool result message: role "tool" with tool_call_id and name
        if message.role == .tool {
            return ChatCompletionMessage(
                role: "tool",
                content: .text(message.content),
                toolCallId: message.toolCallId,
                name: message.toolName
            )
        }

        // Assistant message with tool_calls: content is null
        if message.role == .assistant, let toolCalls = message.toolCalls, !toolCalls.isEmpty {
            return ChatCompletionMessage(
                role: "assistant",
                content: .none,
                toolCallId: nil,
                toolCalls: toolCalls
            )
        }

        if message.attachments.isEmpty {
            return ChatCompletionMessage(
                role: message.role.rawValue,
                content: .text(message.content)
            )
        }

        var parts: [ContentPart] = []

        if !message.content.isEmpty {
            parts.append(.text(message.content))
        }

        for attachment in message.attachments {
            if case .part(let part)? = contentPart(for: attachment) { parts.append(part) }
        }

        return ChatCompletionMessage(
            role: message.role.rawValue,
            content: .multimodal(parts)
        )
    }

    /// Reads and encodes an attachment unless an earlier round of the turn already did. A file that changes
    /// or disappears after that keeps the content the turn first sent. Nil when it cannot be read now.
    private nonisolated func contentPart(for attachment: ChatMessage.Attachment) -> AttachmentPartCache.Entry? {
        if let entry = attachmentParts?.entry(for: attachment) { return entry }
        guard let data = attachment.transientData ?? (try? attachmentRepository.load(attachment: attachment)) else {
            LogManager.warning("buildCompletionMessage: could not load attachment \(attachment.id) — skipping")
            return nil
        }
        let entry = Self.contentPart(for: attachment, data: data)
        attachmentParts?.store(entry, for: attachment)
        return entry
    }

    private nonisolated static func contentPart(
        for attachment: ChatMessage.Attachment, data: Data
    ) -> AttachmentPartCache.Entry {
        switch attachment.type {
        case .image:
            guard data.count <= ImageAttachmentConstraints.maximumBytes else {
                LogManager.warning("buildCompletionMessage: image exceeds size limit — skipping")
                return .omitted
            }
            return .part(.imageBase64(data.base64EncodedString(), mimeType: attachment.mimeType))
        case .pdf:
            let pdfText = PDFTextExtractor.extract(from: data)
            return pdfText.isEmpty ? .omitted : .part(.text("[Document: \(attachment.fileName)]\n\(pdfText)"))
        }
    }
}
