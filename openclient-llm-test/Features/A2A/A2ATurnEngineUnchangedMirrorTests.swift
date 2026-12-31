//
//  A2ATurnEngineUnchangedMirrorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Opening an agent chat whose server holds nothing new: the local copy stays as it is, so no file
/// is written, nobody is told, and no metadata run starts. The chats here use the real store in a
/// temporary directory, because the times a transcript is compared by go through its file format.
@MainActor
final class A2ATurnEngineUnchangedMirrorTests: XCTestCase {
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = A2AContextSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )

    // MARK: - Tests

    func test_load_unchangedTranscript_writesNoFileAndPostsNothing() async throws {
        // Given: a chat mirrored by a turn, with times to the millisecond as an agent sends them.
        let directory = try makeDirectory()
        let conversationID = try await mirror(entries(), into: directory)
        let metadata = MockUpdateConversationMetadataUseCase()
        let reopened = try await reopen(conversationID, in: directory, metadata: metadata)
        let filesBefore = try files(in: directory)
        let updates = UpdateCounter()

        // When
        reopened.load(entries())
        await reopened.mirrorTask?.value

        // Then
        XCTAssertFalse(filesBefore.isEmpty)
        XCTAssertEqual(try files(in: directory), filesBefore)
        XCTAssertEqual(updates.count, 0)
        XCTAssertEqual(metadata.executeCallCount, 0)
    }

    func test_load_unchangedTranscriptWithoutTimes_writesNoFile() async throws {
        // Given: an agent that says when nothing was sent.
        let directory = try makeDirectory()
        let undated = entries(dated: false)
        let conversationID = try await mirror(undated, into: directory)
        let reopened = try await reopen(conversationID, in: directory)
        let filesBefore = try files(in: directory)

        // When
        reopened.load(undated)
        await reopened.mirrorTask?.value

        // Then
        XCTAssertEqual(try files(in: directory), filesBefore)
    }

    func test_load_unchangedTranscript_keepsTheTaskTheBindingNames() async throws {
        // Given
        let directory = try makeDirectory()
        let conversationID = try await mirror(entries(), into: directory)
        let reopened = try await reopen(conversationID, in: directory)

        // When
        reopened.load(entries())
        await reopened.mirrorTask?.value

        // Then
        let binding = try await makeStore(directory).loadAgentBindings().first
        XCTAssertEqual(binding?.contextID, session.id)
        XCTAssertEqual(binding?.lastTaskID, "task-1")
    }

    func test_load_changedTranscript_isWrittenAndPosted() async throws {
        // Given
        let directory = try makeDirectory()
        let conversationID = try await mirror(entries(), into: directory)
        let reopened = try await reopen(conversationID, in: directory)
        let updates = UpdateCounter()

        // When: the server's transcript went on elsewhere.
        reopened.load(entries() + [
            .message(id: "message-2", role: .user, text: "And tomorrow?", sentAt: Date(timeIntervalSince1970: 200))
        ])
        await reopened.mirrorTask?.value

        // Then
        let stored = try await makeStore(directory).loadLocal().first { $0.id == conversationID }
        XCTAssertEqual(stored?.messages.last?.content, "And tomorrow?")
        XCTAssertGreaterThanOrEqual(updates.count, 1)
    }

    func test_persistMirror_changedBinding_isWritten() async throws {
        // Given: the same transcript, seen after another task.
        let directory = try makeDirectory()
        let conversationID = try await mirror(entries(), into: directory)
        let reopened = try await reopen(conversationID, in: directory)
        reopened.settledTaskID = "task-2"

        // When
        reopened.load(entries())
        await reopened.mirrorTask?.value

        // Then
        let binding = try await makeStore(directory).loadAgentBindings().first
        XCTAssertEqual(binding?.lastTaskID, "task-2")
    }

    // MARK: - Helpers

    /// A transcript of enough rows to meet the times that do not survive the store's format to
    /// the last digit, which is about half of them.
    private func entries(dated: Bool = true) -> [AgentTranscriptEntry] {
        (0..<20).flatMap { index -> [AgentTranscriptEntry] in
            let time = 1_798_625_472 + Double(index) + Double(index * 37 % 1_000) / 1_000
            return [
                .message(
                    id: "message-\(index)-user", role: .user, text: "Question \(index)",
                    sentAt: dated ? Date(timeIntervalSince1970: time) : nil
                ),
                .tool(AgentToolActivity(
                    id: "task-\(index)/artifact-1/0", callID: "call-\(index)", name: "get_weather",
                    arguments: "{}", response: "18"
                )),
                .thought(id: "task-\(index)/artifact-1/thought", text: "Thinking \(index)"),
                .message(
                    id: "task-\(index)/artifact-1", role: .agent, text: "Answer \(index)",
                    sentAt: dated ? Date(timeIntervalSince1970: time + 0.123) : nil,
                    usage: TokenUsage(promptTokens: 3, completionTokens: 4, totalTokens: 7)
                )
            ]
        }
    }

    /// Writes a transcript the way the chat that ran its last turn does.
    private func mirror(_ entries: [AgentTranscriptEntry], into directory: URL) async throws -> UUID {
        let writer = makeSUT(store: makeStore(directory))
        writer.settledTaskID = "task-1"
        writer.load(entries)
        await writer.mirrorTask?.value
        return writer.conversationID
    }

    private func reopen(
        _ conversationID: UUID, in directory: URL,
        metadata: MockUpdateConversationMetadataUseCase = MockUpdateConversationMetadataUseCase()
    ) async throws -> A2ATurnEngine {
        let store = makeStore(directory)
        let stored = try await store.loadLocal().first { $0.id == conversationID }
        return makeSUT(conversation: try XCTUnwrap(stored), store: store, metadata: metadata)
    }

    private func makeSUT(
        conversation: Conversation? = nil, store: ConversationRepository,
        metadata: MockUpdateConversationMetadataUseCase = MockUpdateConversationMetadataUseCase()
    ) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent,
            session: session,
            conversation: conversation,
            a2aRepository: ScriptedA2ARepository(),
            settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: store,
            updateConversationMetadataUseCase: metadata
        )
    }

    private func makeStore(_ directory: URL) -> ConversationRepository {
        ConversationRepository(
            settingsManager: MockSettingsManager(),
            cloudSyncManager: MockCloudSyncManager(),
            baseDirectory: directory
        )
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("unchanged-mirror-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    /// Every file under the directory by the number the file system gave it and when it was last
    /// written. A write replaces the file, so even one that puts the same bytes back shows here.
    private func files(in directory: URL) throws -> [String: String] {
        var files: [String: String] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: directory.path) {
            let attributes = try FileManager.default.attributesOfItem(
                atPath: directory.appendingPathComponent(path).path
            )
            guard attributes[.type] as? FileAttributeType == .typeRegular else { continue }
            let written = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
            files[path] = "\(attributes[.systemFileNumber] ?? 0) \(written)"
        }
        return files
    }
}

/// Counts the posts that tell the app a conversation changed.
@MainActor
private final class UpdateCounter {
    private(set) var count = 0
    private var observer: (any NSObjectProtocol)?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .conversationDidUpdate, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.count += 1 }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
