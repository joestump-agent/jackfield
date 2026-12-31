//
//  ConversationBackupFileTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A backup written piece by piece and read back from its file: the same document as before, nothing left behind when
/// it is cancelled, and never more than one attachment read ahead.
@MainActor
final class ConversationBackupFileTests: XCTestCase {
    // MARK: - Properties

    private var directory: URL!
    private var loader: MockLoadConversationsUseCase!
    private var saver: MockSaveConversationUseCase!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appending(path: "ConversationBackupFileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loader = MockLoadConversationsUseCase()
        saver = MockSaveConversationUseCase()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        loader = nil
        saver = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Same document

    func test_write_everyKindOfContent_matchesTheEncodedDocument() throws {
        // Given: more than one piece of one attachment, an empty one, and one that cannot be read in each position.
        let large = Data((0..<1_700_001).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 7)) })
        let unreadable = attachment(nil)
        let agentChat = Conversation(modelId: Conversation.agentModelID(for: "agent"), messages: [
            ChatMessage(role: .user, content: "Quotes \" slashes / \\ breaks \n\n and é 🧪 \u{2028}")
        ])
        let conversations = [
            chat([
                [unreadable, attachment(large), attachment(Data())], [], [attachment(Data([0xFB, 0xFF])), unreadable]
            ]),
            agentChat,
            chat([[unreadable]]),
            Conversation(modelId: "empty")
        ]
        let folder = ConversationFolder(id: UUID(), name: "Trips / 2026", updatedAt: .now)
        let organization = ConversationFolderSnapshot(
            folders: [folder],
            memberships: [.init(conversationId: agentChat.id, folderId: folder.id, updatedAt: .now)]
        )
        let binding = ConversationAgentBinding(
            conversationId: agentChat.id, agentID: "agent", contextID: "context", signInID: "https://example.com|user"
        )

        // Then
        try assertWritesTheEncodedDocument(conversations, organization: organization, agentBindings: [binding])
        try assertWritesTheEncodedDocument(conversations)
        try assertWritesTheEncodedDocument([], organization: organization)
        try assertWritesTheEncodedDocument([])
    }

    func test_exportAndImport_seededLibrary_matchTheEncodedDocumentAndRestoreIt() async throws {
        // Given
        var content = SeededLibraryContent()
        content.photoWidth = 400
        content.photoHeight = 300
        let library = directory.appending(path: "Library", directoryHint: .isDirectory)
        try content.write(to: library)
        let source = repository(at: library)
        let attachments = AttachmentRepository(baseURL: library)

        // When
        let file = try await ExportBackupUseCase(
            loadConversationsUseCase: LoadConversationsUseCase(repository: source),
            attachmentRepository: attachments,
            exportFileRepository: exportFiles
        ).execute(onProgress: { _ in })
        let target = repository(at: directory.appending(path: "Restored", directoryHint: .isDirectory))
        let result = try await ImportConversationsUseCase(
            saveConversationUseCase: SaveConversationUseCase(repository: target),
            loadConversationsUseCase: LoadConversationsUseCase(repository: target)
        ).execute(contentsOf: file, onProgress: { _ in })

        // Then
        let written = try Data(contentsOf: file)
        let originals = try await source.loadLocal()
        let encoded = try encodedDocument(
            originals, organization: .init(folders: [], memberships: []), agentBindings: [], like: written,
            attachments: attachments
        )
        XCTAssertTrue(written == encoded, "The backup of the seeded library is not the document it was before.")
        XCTAssertEqual(result.importedConversationCount, 300)
        XCTAssertEqual(result.restoredAttachmentCount, content.photoCount)
        XCTAssertEqual(result.skippedAttachmentCount, 0)
        let restored = try await target.loadLocal()
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: restored.map { ($0.title, $0.messages.map(\.content)) }),
            Dictionary(uniqueKeysWithValues: originals.map { ($0.title, $0.messages.map(\.content)) })
        )
        let restoredFiles = AttachmentRepository(
            baseURL: directory.appending(path: "Restored", directoryHint: .isDirectory)
        )
        XCTAssertEqual(
            try restored.flatMap(\.messages).flatMap(\.attachments).map { try restoredFiles.load(attachment: $0) },
            try originals.flatMap(\.messages).flatMap(\.attachments).map { try attachments.load(attachment: $0) }
        )
    }

    // MARK: - Tests — One attachment at a time

    func test_write_readsAnAttachmentOnlyAfterTheOneBeforeIsInTheFile() throws {
        // Given
        let file = directory.appending(path: "backup.json")
        let size = 100_000
        let sizes = LockedBox([Int]())
        let attachments = AttachmentSource { _ in
            let written = (try? Data(contentsOf: file).count) ?? 0
            sizes.withValue { $0.append(written) }
            return Data(repeating: 7, count: size)
        }

        // When
        try ConversationBackupWriter(attachmentRepository: attachments).write(
            [chat([[stored(), stored()], [stored()]]), chat([[stored()]])],
            organization: .init(folders: [], memberships: []), agentBindings: [], to: file, onProgress: { _ in }
        )

        // Then
        let written = sizes.withValue { $0 }
        XCTAssertEqual(written.count, 4)
        for index in written.indices { XCTAssertGreaterThanOrEqual(written[index], index * size * 4 / 3) }
    }

    func test_export_reportsProgressUpToTheEnd() async throws {
        // Given
        loader.result = .success((0..<8).map { _ in chat([[stored()]]) })
        let reported = LockedBox([Double]())

        // When
        let isOffMain = LockedBox(true)
        _ = try await exporter(AttachmentSource { _ in
            if Thread.isMainThread { isOffMain.withValue { $0 = false } }
            return Data([1])
        }).execute(onProgress: { fraction in reported.withValue { $0.append(fraction) } })

        // Then
        let fractions = reported.withValue { $0 }
        XCTAssertEqual(fractions.count, 16)
        XCTAssertEqual(fractions, fractions.sorted())
        XCTAssertEqual(fractions.last, 1)
        XCTAssertTrue(isOffMain.withValue { $0 })
    }

    // MARK: - Tests — Cancelling and failing

    func test_export_cancelledHalfway_stopsAndLeavesNoFile() async throws {
        // Given
        loader.result = .success((0..<5).map { _ in chat([[stored()]]) })
        let reads = LockedBox(0)
        let sut = exporter(AttachmentSource { _ in
            let count = reads.withValue { count -> Int in
                count += 1
                return count
            }
            if count == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            return Data(repeating: 1, count: 2_000_000)
        })

        // When
        let export = Task { try await sut.execute(onProgress: { _ in }) }
        let result = await export.result

        // Then
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(reads.withValue { $0 }, 2)
        XCTAssertEqual(try exportedFolders(), [])
    }

    func test_export_invalidChat_leavesNoFile() async throws {
        // Given
        loader.result = .success([Conversation(modelId: "gpt-4", contextSummary: "Summary without a cursor")])

        // When
        do {
            _ = try await exporter(AttachmentSource { _ in Data() }).execute(onProgress: { _ in })
            XCTFail("Expected the export to throw")
        } catch {
            // Then
            XCTAssertEqual(try exportedFolders(), [])
        }
    }

    func test_discard_removesTheFileAndItsFolder() async throws {
        // Given
        let sut = exporter(AttachmentSource { _ in Data() })
        let file = try await sut.execute(onProgress: { _ in })
        XCTAssertEqual(try exportedFolders().count, 1)
        let wrapper = try FileWrapper(url: file)
        XCTAssertEqual(wrapper.regularFileContents, try Data(contentsOf: file))

        // When
        sut.discard(file)
        sut.discard(directory)

        // Then
        XCTAssertEqual(try exportedFolders(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }

    func test_import_cancelledWhileReading_storesNothing() async throws {
        // Given
        let file = directory.appending(path: "backup.json")
        try ConversationBackupWriter(attachmentRepository: AttachmentSource { _ in Data(count: 50_000) }).write(
            (0..<6).map { _ in chat([[stored()]]) },
            organization: .init(folders: [], memberships: []), agentBindings: [], to: file, onProgress: { _ in }
        )
        let reported = LockedBox([Double]())
        let sut = importer

        // When
        let task = Task {
            try await sut.execute(contentsOf: file) { fraction in
                reported.withValue { $0.append(fraction) }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        let result = await task.result

        // Then
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(reported.withValue { $0.count }, 1, "Reading went on after it was cancelled.")
        XCTAssertTrue(saver.importBatches.isEmpty)
    }

    func test_import_unreadableFile_saysSoAndStoresNothing() async {
        do {
            _ = try await importer.execute(
                contentsOf: directory.appending(path: "missing.json"), onProgress: { _ in }
            )
            XCTFail("Expected the import to throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, String(localized: "Unable to read the backup file."))
            XCTAssertTrue(saver.importBatches.isEmpty)
        }
    }

    /// The chats are written one after the other inside the store's actor, so the cancellation comes from outside, once
    /// the first of many is there.
    func test_importBatch_cancelledWhileWriting_restoresTheLibrary() async throws {
        // Given
        let storage = ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        let original = Conversation(modelId: "existing")
        try await storage.save(original)
        let imported = (0..<400).map { _ in chat([[attachment(Data(count: 20_000))]]) }
        let folder = ConversationFolder(id: UUID(), name: "New", updatedAt: .now)
        let first = directory.appending(path: "Conversations/\(imported[0].id.uuidString).json").path

        // When
        let task = Task {
            try await storage.importBatch(imported, organization: .init(folders: [folder], memberships: []))
        }
        Thread.detachNewThread {
            while !task.isCancelled {
                if FileManager.default.fileExists(atPath: first) { task.cancel() }
            }
        }
        let result = await task.result
        task.cancel()

        // Then
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        let snapshot = try await storage.loadBackupSnapshot()
        XCTAssertEqual(snapshot.conversations.map(\.id), [original.id])
        XCTAssertTrue(snapshot.organization.folders.isEmpty)
        let leftovers = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.path.contains("/Attachments/") && !$0.hasDirectoryPath } ?? []
        XCTAssertEqual(leftovers, [])
    }

    // MARK: - Helpers

    private var exportFiles: ConversationExportFileRepository {
        ConversationExportFileRepository(temporaryDirectory: directory)
    }

    private var importer: ImportConversationsUseCase {
        ImportConversationsUseCase(saveConversationUseCase: saver, loadConversationsUseCase: loader)
    }

    private func exporter(_ attachments: AttachmentSource) -> ExportBackupUseCase {
        ExportBackupUseCase(
            loadConversationsUseCase: loader, attachmentRepository: attachments, exportFileRepository: exportFiles
        )
    }

    private func exportedFolders() throws -> [String] {
        let exports = directory.appending(path: ConversationExportFileRepository.directoryName)
        guard FileManager.default.fileExists(atPath: exports.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: exports.path)
    }

    private func repository(at directory: URL) -> ConversationRepository {
        ConversationRepository(
            settingsManager: MockSettingsManager(),
            storage: ConversationStorage(cloudSyncManager: MockCloudSyncManager(), baseDirectory: directory)
        )
    }

    private func chat(_ attachments: [[ChatMessage.Attachment]]) -> Conversation {
        Conversation(modelId: "gpt-4", messages: attachments.map {
            ChatMessage(role: .user, content: "Look", attachments: $0)
        })
    }

    /// An attachment with its bytes, or one whose file is missing.
    private func attachment(_ data: Data?) -> ChatMessage.Attachment {
        ChatMessage.Attachment(
            type: .image, fileName: "photo.png", mimeType: "image/png",
            fileRelativePath: data == nil ? "Attachments/missing.png" : "", transientData: data
        )
    }

    private func stored() -> ChatMessage.Attachment {
        ChatMessage.Attachment(
            type: .image, fileName: "photo.png", mimeType: "image/png", fileRelativePath: "Attachments/photo.png"
        )
    }

    private func assertWritesTheEncodedDocument(
        _ conversations: [Conversation],
        organization: ConversationFolderSnapshot = .init(folders: [], memberships: []),
        agentBindings: [ConversationAgentBinding] = [],
        line: UInt = #line
    ) throws {
        let file = directory.appending(path: "\(UUID().uuidString).json")
        let attachments = AttachmentSource { _ in throw AttachmentRepositoryError.fileNotFound }
        try ConversationBackupWriter(attachmentRepository: attachments).write(
            conversations, organization: organization, agentBindings: agentBindings, to: file, onProgress: { _ in }
        )
        let written = try Data(contentsOf: file)
        let encoded = try encodedDocument(
            conversations, organization: organization, agentBindings: agentBindings, like: written,
            attachments: attachments
        )
        XCTAssertTrue(written == encoded, "The file is not the encoded document.", line: line)
    }

    /// The document as it is encoded in one piece, with the date `written` has.
    private func encodedDocument(
        _ conversations: [Conversation],
        organization: ConversationFolderSnapshot,
        agentBindings: [ConversationAgentBinding],
        like written: Data,
        attachments: AttachmentRepositoryProtocol
    ) throws -> Data {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let exportedAt = try decoder.decode(ConversationExportDocument.self, from: written).exportedAt
        let encoded = try ExportConversationsUseCase(attachmentRepository: attachments).execute(
            conversations, organization: organization, agentBindings: agentBindings
        )
        let document = try decoder.decode(ConversationExportDocument.self, from: encoded)
        let format = ISO8601DateFormatter()
        let text = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        return Data(text.replacingOccurrences(
            of: "\"exportedAt\" : \"\(format.string(from: document.exportedAt))\"",
            with: "\"exportedAt\" : \"\(format.string(from: exportedAt))\""
        ).utf8)
    }
}

// MARK: - AttachmentSource

/// Gives the bytes of every attachment from a closure, on whichever thread it is asked.
private nonisolated struct AttachmentSource: AttachmentRepositoryProtocol {
    let bytes: @Sendable (ChatMessage.Attachment) throws -> Data

    func save(data: Data, for attachment: ChatMessage.Attachment, conversationId: UUID) throws -> String { "" }
    func load(attachment: ChatMessage.Attachment) throws -> Data { try bytes(attachment) }
    func delete(attachment: ChatMessage.Attachment) throws {}
    func deleteAll(forConversationId conversationId: UUID) throws {}
    func deleteAll() throws {}
}
