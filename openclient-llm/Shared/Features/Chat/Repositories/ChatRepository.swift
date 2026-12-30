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

enum StreamChunk: Sendable {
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
    let responseModalities: [String]?
    let enabledSkillIds: [String]
    private let requestTimeoutInterval: TimeInterval
    private let skillCatalogCache = SkillCatalogCache()

    // MARK: - Init

    init(
        apiClient: APIClientProtocol = APIClient(),
        attachmentRepository: AttachmentRepositoryProtocol = AttachmentRepository(),
        responseModalities: [String]? = nil,
        enabledSkillIds: [String] = [],
        requestTimeoutInterval: TimeInterval = 60
    ) {
        self.apiClient = apiClient
        self.attachmentRepository = attachmentRepository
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
        let completionMessages = await buildCompletionMessagesWithSkills(messages)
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
        if skillContainer != nil {
            // LiteLLM only runs the skills sandbox loop on complete responses, so skill-enabled
            // chats buffer one completion and re-emit it as stream chunks.
            return bufferedStreamMessage(
                messages: messages, model: model, parameters: parameters
            )
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let completionMessages = await buildCompletionMessagesWithSkills(messages)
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
                    await runStream(dataStream: dataStream, decoder: decoder, continuation: continuation)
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
        let completionMessages = await buildCompletionMessagesWithSkills(messages)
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
            container: skillContainer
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
    /// Only LiteLLM server-side sandbox skills ride on the container; prompt-only skills are
    /// announced through the system-prompt section instead.
    var skillContainer: SkillContainer? {
        let sandboxSkillIds = enabledSkillIds.filter { $0.hasPrefix(SkillContainer.serverSideSandboxPrefix) }
        return sandboxSkillIds.isEmpty ? nil : SkillContainer(skillIds: sandboxSkillIds)
    }

    /// Builds the completion messages and appends the compact prompt-only skill section to the
    /// system prompt, so enabled skills travel as name and description lines only and the base
    /// prompt never carries SKILL.md body text.
    func buildCompletionMessagesWithSkills(_ messages: [ChatMessage]) async -> [ChatCompletionMessage] {
        var completionMessages = buildCompletionMessages(messages)
        guard let section = await promptSkillSection() else { return completionMessages }
        if let index = completionMessages.lastIndex(where: { $0.role == "system" }) {
            completionMessages[index] = appendingSkillSection(section, to: completionMessages[index])
        } else {
            completionMessages.insert(ChatCompletionMessage(role: "system", content: .text(section)), at: 0)
        }
        return completionMessages
    }

    /// The compact system-prompt section for the enabled prompt-only skills: one line per skill
    /// with its name, description, and how to read its body. Returns nil when no prompt-only
    /// skill is enabled. Names and descriptions come from the server skill catalog through the
    /// existing `GET /v1/skills` path; ids missing from the catalog fall back to their id.
    private func promptSkillSection() async -> String? {
        let promptOnlyIds = enabledSkillIds.filter { !$0.hasPrefix(SkillContainer.serverSideSandboxPrefix) }
        guard !promptOnlyIds.isEmpty else { return nil }
        let catalog: [SkillInfo]
        if let cached = await skillCatalogCache.cached(for: promptOnlyIds) {
            catalog = cached
        } else {
            catalog = await fetchSkillCatalog()
            await skillCatalogCache.store(catalog, for: promptOnlyIds)
        }
        let skills = promptOnlyIds.map { id in
            catalog.first { $0.id == id } ?? SkillInfo(
                id: id, displayTitle: nil, description: nil, latestVersion: nil, source: nil,
                type: nil, createdAt: nil, updatedAt: nil, searchScore: nil
            )
        }
        return SkillPromptSection.make(skills: skills)
    }

    /// Resolves the server skill catalog with the same pagination the skills discovery uses:
    /// pages of 100, cursor-based, bounded, stopping as soon as a page stops reporting more.
    private func fetchSkillCatalog() async -> [SkillInfo] {
        var skills: [SkillInfo] = []
        var seenIds = Set<String>()
        var afterId: String?
        for _ in 0..<10 {
            guard let response = try? await apiClient.listSkills(limit: 100, afterId: afterId, beforeId: nil) else {
                break
            }
            for skill in response.data where seenIds.insert(skill.id).inserted {
                skills.append(skill)
            }
            guard response.hasMore, let lastId = response.lastId, lastId != afterId else { break }
            afterId = lastId
        }
        return skills
    }

    /// Appends the skill section to a system message, preserving everything else in it.
    private func appendingSkillSection(_ section: String, to message: ChatCompletionMessage) -> ChatCompletionMessage {
        switch message.content {
        case .text(let text):
            return ChatCompletionMessage(
                role: message.role,
                content: .text(text.isEmpty ? section : text + "\n\n" + section),
                toolCallId: message.toolCallId,
                toolCalls: message.toolCalls,
                name: message.name
            )
        case .multimodal(let parts):
            return ChatCompletionMessage(
                role: message.role,
                content: .multimodal(parts + [.text(section)]),
                toolCallId: message.toolCallId,
                toolCalls: message.toolCalls,
                name: message.name
            )
        case .none:
            return ChatCompletionMessage(
                role: message.role,
                content: .text(section),
                toolCallId: message.toolCallId,
                toolCalls: message.toolCalls,
                name: message.name
            )
        }
    }

    func makeTokenUsage(_ usage: ChatCompletionResponse.Usage, generationSeconds: Double?) -> TokenUsage {
        makeTokenUsage(
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            totalTokens: usage.totalTokens,
            generationSeconds: generationSeconds
        )
    }

    func makeTokenUsage(_ usage: ChatCompletionStreamResponse.Usage, generationSeconds: Double?) -> TokenUsage {
        makeTokenUsage(
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            totalTokens: usage.totalTokens,
            generationSeconds: generationSeconds
        )
    }

    private func makeTokenUsage(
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
                    let completionMessages = await buildCompletionMessagesWithSkills(messages)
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
            guard let image = try? GeneratedImageDecoder.decode(dataURL: item.imageUrl.url) else { continue }
            continuation.yield(.image(image.data))
        }
        if let usage = response.usage {
            continuation.yield(.usage(makeTokenUsage(usage, generationSeconds: generationSeconds)))
        }
        if let files = response.litellmGeneratedFiles, !files.isEmpty {
            continuation.yield(.generatedFiles(files))
        }
    }

    private func runStream(
        dataStream: AsyncThrowingStream<Data, Error>,
        decoder: JSONDecoder,
        continuation: AsyncThrowingStream<StreamChunk, Error>.Continuation
    ) async {
        do {
            var totalChars = 0
            var imageChunks = 0
            var generationTimer = GenerationTimer()
            for try await data in dataStream {
                guard !Task.isCancelled else { break }
                let chunk: ChatCompletionStreamResponse
                do {
                    chunk = try decoder.decode(ChatCompletionStreamResponse.self, from: data)
                } catch {
                    let preview = String(data: data, encoding: .utf8)?.prefix(200) ?? "<non-utf8>"
                    LogManager.warning("streamMessage skipping undecodable chunk: \(error) — \(preview)")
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

    func buildCompletionMessage(_ message: ChatMessage) -> ChatCompletionMessage {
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
            guard let data = attachment.transientData ?? (try? attachmentRepository.load(attachment: attachment)) else {
                LogManager.warning("buildCompletionMessage: could not load attachment \(attachment.id) — skipping")
                continue
            }
            switch attachment.type {
            case .image:
                guard data.count <= ImageAttachmentConstraints.maximumBytes else {
                    LogManager.warning("buildCompletionMessage: image exceeds size limit — skipping")
                    continue
                }
                let base64 = data.base64EncodedString()
                parts.append(.imageBase64(base64, mimeType: attachment.mimeType))
            case .pdf:
                let pdfText = PDFTextExtractor.extract(from: data)
                if !pdfText.isEmpty {
                    parts.append(.text("[Document: \(attachment.fileName)]\n\(pdfText)"))
                }
            }
        }

        return ChatCompletionMessage(
            role: message.role.rawValue,
            content: .multimodal(parts)
        )
    }
}
