//
//  ChatRepositoryAttachmentTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/31/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Synchronization
import XCTest
@testable import openclient_llm

@MainActor
final class ChatRepositoryAttachmentTests: XCTestCase {
    // MARK: - Tests — Isolation

    func test_requests_storedAttachments_readOffTheMainThreadOnEveryTransport() async throws {
        for transport in Transport.allCases {
            // Given
            let files = FileLog(contents: ["photo.png": Data([1]), "notes.txt": Data("Notes".utf8)])
            let api = MockAPIClient()
            api.requestResult = try MockChatRepository().agentCompletionResult.get()
            api.streamChunks = [try AgentStreamingFixture.chunk(content: "Done", finish: "stop")]
            let sut = ChatRepository(
                apiClient: api, attachmentRepository: FileLogRepository(log: files),
                responseModalities: transport == .nativeAgentStream ? ["image", "text"] : nil
            )

            // When
            try await perform(transport, on: sut, messages: [message("photo.png", "notes.txt")])

            // Then
            XCTAssertEqual(files.reads.map(\.name), ["photo.png", "notes.txt"], "\(transport)")
            XCTAssertFalse(files.reads.contains(where: \.onMainThread), "\(transport)")
            XCTAssertEqual(try parts(of: api).count, 3, "\(transport)")
        }
    }

    func test_bytes_storedAttachment_readsOffTheMainThreadAndPrefersMemory() async throws {
        // Given
        let files = FileLog(contents: ["photo.png": Data([1])])
        let repository = FileLogRepository(log: files)

        // When
        let stored = try await repository.bytes(of: attachment("photo.png"))
        let inMemory = try await repository.bytes(of: attachment("photo.png", transientData: Data([2])))

        // Then
        XCTAssertEqual(stored, Data([1]))
        XCTAssertEqual(inMemory, Data([2]))
        XCTAssertEqual(files.reads.map(\.onMainThread), [false])
    }

    func test_compaction_oversizedTurnWithDocument_readsItOffTheMainThread() async throws {
        // Given
        let files = FileLog(contents: ["notes.txt": Data("Quarterly notes".utf8)])
        let repository = MockChatRepository()
        let sut = CompactConversationUseCase(
            repository: repository, attachmentRepository: FileLogRepository(log: files)
        )
        let oversized = ChatMessage(
            role: .user, content: String(repeating: "a", count: 5_000), attachments: [attachment("notes.txt")]
        )

        // When
        _ = try await sut.execute(messages: [oversized], configuration: CompactionConfiguration(
            existingSummary: nil, summaryCursorMessageId: nil, model: "test", contextWindowTokens: 1_024,
            maxOutputTokens: nil, systemPrompt: "", tools: []
        ))

        // Then
        XCTAssertEqual(files.reads.map(\.onMainThread), [false])
        XCTAssertTrue(repository.lastSendMessageMessages.last?.content.contains("Quarterly notes") == true)
    }

    // MARK: - Tests — One read a turn

    func test_agentTurn_tenRounds_readsEachAttachmentOnceAndSendsItEveryRound() async throws {
        // Given
        let files = FileLog(contents: ["photo.png": Data([1]), "notes.txt": Data("Notes".utf8)])
        let api = MockAPIClient()
        let toolRounds = try (1...9).map { round in
            [try AgentStreamingFixture.chunk(
                calls: [AgentStreamingFixture.call(id: "call-\(round)", name: "lookup", arguments: "{}")],
                finish: "tool_calls"
            )]
        }
        api.streamResponses = toolRounds + [[try AgentStreamingFixture.chunk(content: "Done", finish: "stop")]]
        let repository = ChatRepository(
            apiClient: api, attachmentRepository: FileLogRepository(log: files),
            attachmentParts: AttachmentPartCache()
        )

        // When
        for try await _ in AgentStreamUseCase(repository: repository, chunkDelay: .zero).execute(
            messages: [message("photo.png", "notes.txt")], model: "vision", parameters: .default,
            toolRegistry: ToolRegistry(tools: [LookupTool()])
        ) {}

        // Then
        XCTAssertEqual(api.streamRequestCount, 10)
        XCTAssertEqual(files.reads.map(\.name), ["photo.png", "notes.txt"])
        XCTAssertEqual(try parts(of: api).map(\.type), ["text", "image_url", "text"])
    }

    func test_factory_makesRepositoriesThatRememberAttachmentsForOneTurnOnly() async throws {
        // Given
        let files = FileLog(contents: ["photo.png": Data([1])])
        let factory = ChatRepositoryFactory(
            settingsManager: MockSettingsManager(), attachmentRepository: FileLogRepository(log: files)
        )
        let messages = [message("photo.png")]

        // When / Then: rounds of one turn share the read.
        let turn = factory.makeChatRepository(chatID: UUID())
        _ = try await turn.makeCompletionMessages(from: messages)
        _ = try await turn.makeCompletionMessages(from: messages)
        XCTAssertEqual(files.reads.count, 1)

        // When / Then: the next turn reads again.
        _ = try await factory.makeChatRepository(chatID: UUID()).makeCompletionMessages(from: messages)
        XCTAssertEqual(files.reads.count, 2)
    }

    func test_request_fileChangesOrDisappearsBetweenRounds_keepsWhatTheTurnFirstSent() async throws {
        for later in [Data([9, 9]), nil] {
            // Given
            let files = FileLog(contents: ["photo.png": Data([1])])
            let sut = makeRepository(files, cache: AttachmentPartCache())
            let messages = [message("photo.png")]
            let first = try await sut.makeCompletionMessages(from: messages)

            // When
            files.set(later, for: "photo.png")
            let second = try await sut.makeCompletionMessages(from: messages)

            // Then
            XCTAssertEqual(imageURLs(first), ["data:image/png;base64,AQ=="])
            XCTAssertEqual(imageURLs(second), imageURLs(first))
        }
    }

    func test_request_unreadableFile_isSkippedAndTriedAgainNextRound() async throws {
        // Given
        let files = FileLog(contents: [:])
        let sut = makeRepository(files, cache: AttachmentPartCache())
        let messages = [message("photo.png")]

        // When
        let missing = try await sut.makeCompletionMessages(from: messages)
        files.set(Data([1]), for: "photo.png")
        let available = try await sut.makeCompletionMessages(from: messages)

        // Then
        XCTAssertEqual(imageURLs(missing), [])
        XCTAssertEqual(imageURLs(available), ["data:image/png;base64,AQ=="])
    }

    func test_request_oversizedImage_isReadOnceAndNeverSent() async throws {
        // Given
        let oversized = Data(count: ImageAttachmentConstraints.maximumBytes + 1)
        let files = FileLog(contents: ["large.png": oversized, "photo.png": Data([1])])
        let sut = makeRepository(files, cache: AttachmentPartCache())
        let messages = [message("large.png", "photo.png")]

        // When
        _ = try await sut.makeCompletionMessages(from: messages)
        let result = try await sut.makeCompletionMessages(from: messages)

        // Then
        XCTAssertEqual(imageURLs(result), ["data:image/png;base64,AQ=="])
        XCTAssertEqual(files.reads.map(\.name), ["large.png", "photo.png"])
    }

    func test_request_cacheIsFull_readsTheRestAgainAndKeepsTheOrder() async throws {
        // Given: room for the first image only.
        let files = FileLog(contents: ["one.png": Data([1]), "two.png": Data([2])])
        let sut = makeRepository(files, cache: AttachmentPartCache(maximumBytes: 30))
        let messages = [message("one.png", "two.png")]

        // When
        let first = try await sut.makeCompletionMessages(from: messages)
        let second = try await sut.makeCompletionMessages(from: messages)

        // Then
        XCTAssertEqual(imageURLs(first), ["data:image/png;base64,AQ==", "data:image/png;base64,Ag=="])
        XCTAssertEqual(imageURLs(second), imageURLs(first))
        XCTAssertEqual(files.reads.map(\.name), ["one.png", "two.png", "two.png"])
    }

    func test_streamAgentCompletion_cancelledWhileReading_sendsNoRequest() async throws {
        // Given
        let files = FileLog(contents: ["photo.png": Data([1])])
        let api = MockAPIClient()
        let sut = ChatRepository(apiClient: api, attachmentRepository: FileLogRepository(log: files))
        files.onRead = { withUnsafeCurrentTask { $0?.cancel() } }

        // When
        do {
            for try await _ in sut.streamAgentCompletion(
                messages: [message("photo.png")], model: "vision", parameters: .default, tools: nil
            ) { XCTFail("A cancelled request must not produce events") }
            XCTFail("Expected cancellation")
        } catch {
            // Then
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(files.reads.count, 1)
        XCTAssertEqual(api.streamRequestCount, 0)
    }

    // MARK: - Private

    private enum Transport: CaseIterable {
        case message, messageStream, agent, agentStream, nativeAgentStream
    }

    private func perform(_ transport: Transport, on sut: ChatRepository, messages: [ChatMessage]) async throws {
        switch transport {
        case .message:
            _ = try await sut.sendMessage(messages: messages, model: "vision", parameters: .default)
        case .messageStream:
            for try await _ in sut.streamMessage(messages: messages, model: "vision", parameters: .default) {}
        case .agent:
            _ = try await sut.agentCompletion(messages: messages, model: "vision", parameters: .default, tools: nil)
        case .agentStream, .nativeAgentStream:
            for try await _ in sut.streamAgentCompletion(
                messages: messages, model: "vision", parameters: .default, tools: nil
            ) {}
        }
    }

    private func makeRepository(_ files: FileLog, cache: AttachmentPartCache) -> ChatRepository {
        ChatRepository(
            apiClient: MockAPIClient(), attachmentRepository: FileLogRepository(log: files), attachmentParts: cache
        )
    }

    private func message(_ fileNames: String...) -> ChatMessage {
        ChatMessage(role: .user, content: "Look", attachments: fileNames.map { attachment($0) })
    }

    private func attachment(_ fileName: String, transientData: Data? = nil) -> ChatMessage.Attachment {
        let isImage = fileName.hasSuffix(".png")
        return ChatMessage.Attachment(
            type: isImage ? .image : .pdf, fileName: fileName, mimeType: isImage ? "image/png" : "text/plain",
            fileRelativePath: fileName, transientData: transientData
        )
    }

    private func parts(of api: MockAPIClient) throws -> [ContentPart] {
        let request = try XCTUnwrap((api.lastStreamBody ?? api.lastRequestBody) as? ChatCompletionRequest)
        return parts(request.messages)
    }

    private func parts(_ messages: [ChatCompletionMessage]) -> [ContentPart] {
        messages.flatMap { message -> [ContentPart] in
            if case .multimodal(let parts) = message.content { parts } else { [] }
        }
    }

    private func imageURLs(_ messages: [ChatCompletionMessage]) -> [String] {
        parts(messages).compactMap { $0.imageUrl?.url }
    }
}

// MARK: - Test doubles

/// Files a test can change, and which of them were read from which kind of thread.
nonisolated private final class FileLog: Sendable {
    struct Read {
        let name: String
        let onMainThread: Bool
    }

    private struct State {
        var contents: [String: Data]
        var reads: [Read] = []
        var onRead: (@Sendable () -> Void)?
    }

    private let state: Mutex<State>

    init(contents: [String: Data]) {
        state = Mutex(State(contents: contents))
    }

    var reads: [Read] { state.withLock { $0.reads } }

    var onRead: (@Sendable () -> Void)? {
        get { state.withLock { $0.onRead } }
        set { state.withLock { $0.onRead = newValue } }
    }

    func set(_ data: Data?, for name: String) {
        state.withLock { $0.contents[name] = data }
    }

    func read(_ name: String) throws -> Data {
        onRead?()
        return try state.withLock { state in
            state.reads.append(Read(name: name, onMainThread: Thread.isMainThread))
            guard let data = state.contents[name] else { throw AttachmentRepositoryError.fileNotFound }
            return data
        }
    }
}

nonisolated private struct FileLogRepository: AttachmentRepositoryProtocol {
    let log: FileLog

    func load(attachment: ChatMessage.Attachment) throws -> Data {
        try log.read(attachment.fileName)
    }

    func save(data: Data, for attachment: ChatMessage.Attachment, conversationId: UUID) throws -> String {
        throw AttachmentRepositoryError.invalidPath
    }

    func delete(attachment: ChatMessage.Attachment) throws {
        throw AttachmentRepositoryError.invalidPath
    }

    func deleteAll(forConversationId conversationId: UUID) throws {
        throw AttachmentRepositoryError.invalidPath
    }

    func deleteAll() throws {
        throw AttachmentRepositoryError.invalidPath
    }
}

@MainActor
private final class LookupTool: ChatToolProtocol {
    let name = "lookup"

    var definition: ToolDefinition {
        ToolDefinition(type: "function", function: .init(
            name: name, description: "Test tool", parameters: .init(type: "object", properties: [:], required: [])
        ))
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        ToolExecutionResult(text: "Result")
    }
}
