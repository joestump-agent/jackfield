//
//  ConversationExportFileTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import CoreTransferable
import UniformTypeIdentifiers
import XCTest
@testable import openclient_llm

@MainActor
final class ConversationExportFileTests: XCTestCase {
    // MARK: - Properties

    private var directory: URL!
    private var suiteName: String!
    private var sut: ConversationExportFileRepository!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appending(path: "ConversationExportFileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "ConversationExportFileTests-\(UUID().uuidString)"
        sut = ConversationExportFileRepository(
            temporaryDirectory: directory,
            attachmentRepository: MockAttachmentRepository(),
            defaultsSuiteName: suiteName
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        directory = nil
        suiteName = nil
        sut = nil
        try await super.tearDown()
    }

    // MARK: - File name

    func test_fileName_replacesCharactersAPathCannotHold_andStaysShort() {
        XCTAssertEqual(makeFile(title: "a/b: \"c\"?").fileName, "a_b_ _c__.json")
        XCTAssertEqual(makeFile(title: String(repeating: "x", count: 80)).fileName.count, 55)
    }

    // MARK: - Sharing

    func test_share_handsOverTheChatAsNamedJSON() async throws {
        // Given
        let file = makeFile(title: "Shared chat")
        let provider = NSItemProvider()
        provider.register(file)

        // When
        let received: (name: String, data: Data?) = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(for: .json) { url, _, _ in
                let data = url.flatMap { try? Data(contentsOf: $0) }
                continuation.resume(returning: (url?.lastPathComponent ?? "", data))
            }
        }

        // Then
        XCTAssertEqual(received.name, "Shared chat.json")
        let document = try decode(XCTUnwrap(received.data))
        XCTAssertEqual(document.conversations.map(\.conversation.id), [file.conversation.id])
    }

    // MARK: - write

    func test_write_carriesTheAgentBinding() async throws {
        // Given
        let chat = Conversation(title: "Agent", modelId: Conversation.agentModelID(for: "agent-1"))
        let binding = ConversationAgentBinding(
            conversationId: chat.id, agentID: "agent-1", sessionID: nil, contextID: "ctx-1"
        )

        // When
        let url = try await sut.write(.init(conversation: chat, agentBindings: [binding], title: "Agent"))

        // Then
        XCTAssertEqual(try decode(Data(contentsOf: url)).agentBindings?.map(\.contextID), ["ctx-1"])
    }

    func test_write_twoChatsWithOneTitle_keepsBothFiles() async throws {
        // Given
        let first = makeFile(title: "Same")
        let second = makeFile(title: "Same")

        // When
        let firstURL = try await sut.write(first)
        let secondURL = try await sut.write(second)

        // Then
        XCTAssertNotEqual(firstURL, secondURL)
        XCTAssertEqual(
            try decode(Data(contentsOf: firstURL)).conversations.map(\.conversation.id), [first.conversation.id]
        )
        XCTAssertEqual(
            try decode(Data(contentsOf: secondURL)).conversations.map(\.conversation.id), [second.conversation.id]
        )
    }

    func test_write_removesOnlyExportsOlderThanAnHour() async throws {
        // Given
        let expired = try await sut.write(makeFile(title: "Expired"))
        let recent = try await sut.write(makeFile(title: "Recent"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-2 * 60 * 60)],
            ofItemAtPath: expired.deletingLastPathComponent().path
        )

        // When
        _ = try await sut.write(makeFile(title: "New"))

        // Then
        XCTAssertFalse(FileManager.default.fileExists(atPath: expired.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path))
    }

    // MARK: - removeLeftovers

    func test_removeLeftovers_removesEarlierExports_andNothingElse() async throws {
        // Given: an export of this version, two as earlier versions left them, and files of other apps.
        let current = try await sut.write(makeFile(title: "Current"))
        let legacy = directory.appending(path: "Private plans.json")
        try ExportConversationUseCase().execute(makeFile(title: "Private plans").conversation).write(to: legacy)
        let legacyAgent = directory.appending(path: "Agent.json")
        let chat = Conversation(title: "Agent", modelId: Conversation.agentModelID(for: "agent-1"))
        try ExportConversationUseCase().execute(chat, agentBindings: [
            .init(conversationId: chat.id, agentID: "agent-1", sessionID: nil, contextID: "ctx-1")
        ]).write(to: legacyAgent)
        let foreignJSON = directory.appending(path: "other-app.json")
        try Data(#"{"format": "something-else"}"#.utf8).write(to: foreignJSON)
        let emptyJSON = directory.appending(path: "empty.json")
        try Data().write(to: emptyJSON)

        // When
        await sut.removeLeftovers(from: Date())

        // Then
        for removed in [current, legacy, legacyAgent] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: removed.path), removed.lastPathComponent)
        }
        for kept in [foreignJSON, emptyJSON] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path), kept.lastPathComponent)
        }
    }

    func test_removeLeftovers_keepsAnExportMadeSinceLaunch() async throws {
        // Given: the cleanup was asked for at launch and only runs after a chat was shared.
        let launch = Date().addingTimeInterval(-5)
        let shared = try await sut.write(makeFile(title: "Shared"))

        // When
        await sut.removeLeftovers(from: launch)

        // Then
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.path))
    }

    func test_removeLeftovers_scansTheSharedDirectoryOnlyOnce() async throws {
        // Given
        await sut.removeLeftovers(from: Date())
        let later = directory.appending(path: "Later.json")
        try ExportConversationUseCase().execute(makeFile(title: "Later").conversation).write(to: later)

        // When
        await sut.removeLeftovers(from: Date())

        // Then
        XCTAssertTrue(FileManager.default.fileExists(atPath: later.path))
    }
}

// MARK: - Private

private extension ConversationExportFileTests {
    func makeFile(title: String) -> ConversationExportFile {
        ConversationExportFile(
            conversation: Conversation(
                title: title, modelId: "gpt-5", messages: [ChatMessage(role: .user, content: "Hello")]
            ),
            agentBindings: [],
            title: title
        )
    }

    func decode(_ data: Data) throws -> ConversationExportDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ConversationExportDocument.self, from: data)
    }
}
