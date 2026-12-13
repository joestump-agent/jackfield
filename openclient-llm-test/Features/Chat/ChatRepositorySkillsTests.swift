//
//  ChatRepositorySkillsTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatRepositorySkillsTests: XCTestCase {
    func test_sendMessage_withEnabledSkills_encodesContainer() async throws {
        // Given
        let apiClient = MockAPIClient()
        apiClient.requestResult = try MockChatRepository().agentCompletionResult.get()
        let sut = ChatRepository(
            apiClient: apiClient,
            attachmentRepository: MockAttachmentRepository(),
            enabledSkillIds: ["litellm_skill_a", "litellm_skill_b"]
        )

        // When
        _ = try await sut.sendMessage(
            messages: [ChatMessage(role: .user, content: "Hello")], model: "chat-model", parameters: .default
        )

        // Then
        let payload = try encodedPayload(apiClient.lastRequestBody)
        XCTAssertEqual(apiClient.lastRequestEndpoint, "chat/completions")
        let container = try XCTUnwrap(payload["container"] as? [String: Any])
        let skills = try XCTUnwrap(container["skills"] as? [[String: String]])
        XCTAssertEqual(skills.map { $0["skill_id"] }, ["litellm_skill_a", "litellm_skill_b"])
    }

    func test_streamMessage_withoutEnabledSkills_omitsContainer() async throws {
        // Given
        let apiClient = MockAPIClient()
        apiClient.streamChunks = [
            Data("""
            {"id":"resp-1","choices":[{"index":0,"delta":{"content":"Done"},"finish_reason":"stop"}],"usage":null}
            """.utf8)
        ]
        let sut = ChatRepository(apiClient: apiClient, attachmentRepository: MockAttachmentRepository())

        // When
        for try await _ in sut.streamMessage(
            messages: [ChatMessage(role: .user, content: "Hello")], model: "chat-model", parameters: .default
        ) {}

        // Then
        XCTAssertEqual(apiClient.streamRequestCount, 1)
        let payload = try encodedPayload(apiClient.lastStreamBody)
        XCTAssertEqual(payload["stream"] as? Bool, true)
        XCTAssertNil(payload["container"])
    }

    func test_agentCompletion_withEnabledSkills_encodesContainer() async throws {
        // Given
        let apiClient = MockAPIClient()
        apiClient.requestResult = try MockChatRepository().agentCompletionResult.get()
        let sut = ChatRepository(
            apiClient: apiClient,
            attachmentRepository: MockAttachmentRepository(),
            enabledSkillIds: ["litellm_skill_a"]
        )

        // When
        _ = try await sut.agentCompletion(
            messages: [ChatMessage(role: .user, content: "Hello")],
            model: "chat-model", parameters: .default, tools: nil
        )

        // Then
        let payload = try encodedPayload(apiClient.lastRequestBody)
        let container = try XCTUnwrap(payload["container"] as? [String: Any])
        let skills = try XCTUnwrap(container["skills"] as? [[String: String]])
        XCTAssertEqual(skills.map { $0["skill_id"] }, ["litellm_skill_a"])
    }

    func test_streamAgentCompletion_withEnabledSkills_encodesContainer() async throws {
        // Given
        let apiClient = MockAPIClient()
        apiClient.requestResult = try MockChatRepository().agentCompletionResult.get()
        let sut = ChatRepository(
            apiClient: apiClient,
            attachmentRepository: MockAttachmentRepository(),
            enabledSkillIds: ["litellm_skill_a"]
        )

        // When
        for try await _ in sut.streamAgentCompletion(
            messages: [ChatMessage(role: .user, content: "Hello")],
            model: "chat-model", parameters: .default, tools: nil
        ) {}

        // Then
        // Skill-enabled rounds buffer one complete response, so the request goes through
        // the non-streaming path with stream: false.
        XCTAssertEqual(apiClient.streamRequestCount, 0)
        let payload = try encodedPayload(apiClient.lastRequestBody)
        XCTAssertEqual(payload["stream"] as? Bool, false)
        let container = try XCTUnwrap(payload["container"] as? [String: Any])
        let skills = try XCTUnwrap(container["skills"] as? [[String: String]])
        XCTAssertEqual(skills.map { $0["skill_id"] }, ["litellm_skill_a"])
    }

    func test_streamMessage_withEnabledSkills_buffersNonStreamingRequest() async throws {
        // Given
        let apiClient = MockAPIClient()
        apiClient.requestResult = ChatCompletionResponse(
            id: "resp-1",
            choices: [.init(
                message: .init(
                    role: "assistant",
                    content: "Done",
                    reasoningContent: nil,
                    images: nil,
                    toolCalls: nil
                ),
                finishReason: "stop"
            )],
            usage: nil,
            litellmGeneratedFiles: [
                SkillGeneratedFile(name: "chart.png", mimeType: "image/png", contentBase64: "AAEC")
            ]
        )
        let sut = ChatRepository(
            apiClient: apiClient,
            attachmentRepository: MockAttachmentRepository(),
            enabledSkillIds: ["litellm_skill_a"]
        )

        // When
        var chunks: [StreamChunk] = []
        for try await chunk in sut.streamMessage(
            messages: [ChatMessage(role: .user, content: "Hello")], model: "chat-model", parameters: .default
        ) {
            chunks.append(chunk)
        }

        // Then
        XCTAssertEqual(apiClient.streamRequestCount, 0)
        let payload = try encodedPayload(apiClient.lastRequestBody)
        XCTAssertEqual(payload["stream"] as? Bool, false)
        let container = try XCTUnwrap(payload["container"] as? [String: Any])
        let skills = try XCTUnwrap(container["skills"] as? [[String: String]])
        XCTAssertEqual(skills.map { $0["skill_id"] }, ["litellm_skill_a"])
        guard case .token(let content) = chunks.first else {
            return XCTFail("Expected a token chunk first, got \(chunks.count) chunks")
        }
        XCTAssertEqual(content, "Done")
        guard case .generatedFiles(let files) = chunks.last else {
            return XCTFail("Expected a generatedFiles chunk, got \(chunks.count) chunks")
        }
        XCTAssertEqual(files.first?.name, "chart.png")
    }

    func test_streamMessage_chunkWithGeneratedFiles_yieldsGeneratedFilesChunk() async throws {
        // Given
        let apiClient = MockAPIClient()
        apiClient.streamChunks = [
            Data("""
            {
            "id":"resp-1",
            "choices":[{"index":0,"delta":{"content":"Done"},"finish_reason":"stop"}],
            "usage":null,
            "_litellm_generated_files":[{"name":"chart.png","mime_type":"image/png","content_base64":"AAEC"}]
            }
            """.utf8)
        ]
        let sut = ChatRepository(apiClient: apiClient, attachmentRepository: MockAttachmentRepository())

        // When
        var chunks: [StreamChunk] = []
        for try await chunk in sut.streamMessage(
            messages: [ChatMessage(role: .user, content: "Hello")], model: "chat-model", parameters: .default
        ) {
            chunks.append(chunk)
        }

        // Then
        guard case .generatedFiles(let files) = try XCTUnwrap(chunks.last) else {
            return XCTFail("Expected a generatedFiles chunk, got \(chunks.count) chunks")
        }
        XCTAssertEqual(files.first?.name, "chart.png")
        XCTAssertEqual(files.first?.mimeType, "image/png")
    }

    // MARK: - Private

    private func encodedPayload(_ body: (any Encodable & Sendable)?) throws -> [String: Any] {
        let body = try XCTUnwrap(body)
        let data = try JSONEncoder().encode(body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
