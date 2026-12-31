//
//  ConversationTransactionRecoveryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Stops a transaction at each step, as a crash would, and checks what the next launch makes of it.
@MainActor
final class ConversationTransactionRecoveryTests: XCTestCase {
    // MARK: - Properties

    private var documentsURL: URL!
    private let chatId = UUID()
    private let otherId = UUID()

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        documentsURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try resetStore()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: documentsURL)
        documentsURL = nil
        try await super.tearDown()
    }

    // MARK: - Scope

    func test_begin_copiesOnlyTheNamedFiles() throws {
        _ = try begin()

        let filesURL = try XCTUnwrap(pendingBackups().first).appendingPathComponent("Files", isDirectory: true)
        XCTAssertEqual(try Set(tree(at: filesURL).keys), [
            "Conversations/\(chatId.uuidString).json",
            ConversationAgentBinding.fileName,
            "Attachments/\(chatId.uuidString)/old.png"
        ])
    }

    // MARK: - Interruptions

    func test_begin_interruptedAtEachStep_leavesTheStoreUnchanged() throws {
        let before = try tree(at: documentsURL)
        try forEachInterruption { fileManager in
            let started = (try? ConversationLocalTransaction(
                fileManager: fileManager, documentsURL: documentsURL, changing: changedPaths
            )) != nil
            try recover()
            XCTAssertEqual(try tree(at: documentsURL), before)
            XCTAssertTrue(try pendingBackups().isEmpty)
            return started
        }
    }

    func test_changes_interruptedAfterEachWrite_areRolledBackInBothFormats() throws {
        let before = try tree(at: documentsURL)
        for format in Format.allCases {
            for count in 0...changes.count {
                try begin(format)
                try applyChanges(count)
                try recover()
                XCTAssertEqual(try tree(at: documentsURL), before, "\(format) after \(count) writes")
                XCTAssertTrue(try pendingBackups().isEmpty)
            }
        }
    }

    func test_recovery_interruptedAtEachStep_finishesOnTheNextLaunchInBothFormats() throws {
        let before = try tree(at: documentsURL)
        for format in Format.allCases {
            try forEachInterruption { fileManager in
                try begin(format)
                try applyChanges(changes.count)
                let finished = (try? ConversationLocalTransaction.recoverPendingTransactions(
                    fileManager: fileManager, documentsURL: documentsURL
                )) != nil && fileManager.didFinish
                try recover()
                XCTAssertEqual(try tree(at: documentsURL), before, "\(format)")
                XCTAssertTrue(try pendingBackups().isEmpty)
                return finished
            }
        }
    }

    func test_commit_interruptedAtEachStep_keepsEitherTheOldOrTheNewStore() throws {
        let before = try tree(at: documentsURL)
        var after: [String: Data] = [:]
        try forEachInterruption { fileManager in
            let step = fileManager.step
            fileManager.arm(step: .max)
            try resetStore()
            let transaction = try ConversationLocalTransaction(
                fileManager: fileManager, documentsURL: documentsURL, changing: changedPaths
            )
            try applyChanges(changes.count)
            after = try tree(at: documentsURL)
            fileManager.arm(step: step)
            let committed = (try? transaction.commit(verifying: .init())) != nil
            try recover()
            XCTAssertEqual(try tree(at: documentsURL), committed ? after : before)
            return fileManager.didFinish
        }
        XCTAssertNotEqual(after, before)
    }

    /// The released app moves a live folder aside before it puts the copy back.
    func test_recovery_releasedAppStoppedWhileRestoring_finishesTheRestore() throws {
        let before = try tree(at: documentsURL)
        try begin(.released)
        try applyChanges(changes.count)
        let backupURL = try XCTUnwrap(pendingBackups().first)
        for folder in ["Restore", "Displaced"] {
            try FileManager.default.createDirectory(
                at: backupURL.appendingPathComponent(folder), withIntermediateDirectories: true
            )
        }
        try FileManager.default.copyItem(
            at: backupURL.appendingPathComponent("Conversations"),
            to: backupURL.appendingPathComponent("Restore/Conversations")
        )
        try FileManager.default.moveItem(
            at: documentsURL.appendingPathComponent("Conversations"),
            to: backupURL.appendingPathComponent("Displaced/Conversations")
        )

        try recover()

        XCTAssertEqual(try tree(at: documentsURL), before)
    }

    /// Deleting a chat names its attachment folder, which can hold files the chat does not list.
    func test_recovery_removedFolder_restoresEveryFileInIt() throws {
        let folder = ConversationLocalTransaction.attachmentFolderPath(chatId)
        try write(["\(folder)/unlisted.png": Data("unlisted".utf8)], under: documentsURL)
        let before = try tree(at: documentsURL)
        _ = try ConversationLocalTransaction(fileManager: .default, documentsURL: documentsURL, changing: [folder])
        try FileManager.default.removeItem(at: documentsURL.appendingPathComponent(folder))

        try recover()

        XCTAssertEqual(try tree(at: documentsURL), before)
    }

    // MARK: - Unreadable Backups

    func test_recovery_missingCopyOfASavedFile_throwsAndKeepsTheLiveFiles() throws {
        try begin()
        try applyChanges(changes.count)
        let live = try tree(at: documentsURL)
        let copyURL = try XCTUnwrap(pendingBackups().first)
            .appendingPathComponent("Files/Conversations/\(chatId.uuidString).json")
        try FileManager.default.removeItem(at: copyURL)

        XCTAssertThrowsError(try recover())

        XCTAssertEqual(try tree(at: documentsURL), live)
        XCTAssertEqual(try pendingBackups().count, 1)
    }

    func test_recovery_manifestFromALaterVersion_throwsAndKeepsTheLiveFiles() throws {
        try begin()
        try applyChanges(changes.count)
        let live = try tree(at: documentsURL)
        let manifestURL = try XCTUnwrap(pendingBackups().first).appendingPathComponent("Manifest.json")
        try Data(#"{"version":3,"savedPaths":[],"absentPaths":["Conversations"]}"#.utf8).write(to: manifestURL)

        XCTAssertThrowsError(try recover())

        XCTAssertEqual(try tree(at: documentsURL), live)
        XCTAssertEqual(try pendingBackups().count, 1)
    }

    /// Apps from before versioned manifests read the manifest before they touch anything, and stop
    /// when a key is missing.
    func test_manifest_isRefusedByTheReleasedReader() throws {
        struct ReleasedManifest: Decodable {
            let itemNames: [String]
            let attachmentPaths: [String]
        }
        try begin()
        let manifestURL = try XCTUnwrap(pendingBackups().first).appendingPathComponent("Manifest.json")

        XCTAssertThrowsError(
            try JSONDecoder().decode(ReleasedManifest.self, from: Data(contentsOf: manifestURL))
        )
    }
}

// MARK: - Private

private extension ConversationTransactionRecoveryTests {
    enum Format: CaseIterable {
        case current
        case released
    }

    /// A changed chat and binding, a new pending base and attachment, and a removed attachment.
    var changes: [(path: String, data: Data?)] {
        [
            ("Attachments/\(chatId.uuidString)/new.png", Data("new image".utf8)),
            (ConversationAgentBinding.fileName, Data("new bindings".utf8)),
            ("ConversationPendingMutations/\(chatId.uuidString).json", Data("new base".utf8)),
            ("Conversations/\(chatId.uuidString).json", Data("new chat".utf8)),
            ("Attachments/\(chatId.uuidString)/old.png", nil)
        ]
    }

    var changedPaths: Set<String> { Set(changes.map(\.path)) }

    func resetStore() throws {
        try? FileManager.default.removeItem(at: documentsURL)
        try write([
            "Conversations/\(chatId.uuidString).json": Data("chat".utf8),
            "Conversations/\(otherId.uuidString).json": Data("other chat".utf8),
            ConversationAgentBinding.fileName: Data("bindings".utf8),
            "ConversationTombstones.json": Data("tombstones".utf8),
            "Attachments/\(chatId.uuidString)/old.png": Data("old image".utf8),
            "Attachments/\(otherId.uuidString)/other.png": Data("other image".utf8)
        ], under: documentsURL)
    }

    func write(_ files: [String: Data], under root: URL) throws {
        for (path, data) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: url)
        }
    }

    func begin(_ format: Format = .current) throws {
        switch format {
        case .current:
            _ = try ConversationLocalTransaction(
                fileManager: .default, documentsURL: documentsURL, changing: changedPaths
            )
        case .released:
            try beginInReleasedFormat()
        }
    }

    /// Lays out a pending backup the way released apps do: whole folders beside a manifest without a version.
    func beginInReleasedFormat() throws {
        let backupURL = transactionsURL.appendingPathComponent("\(UUID().uuidString).pending", isDirectory: true)
        try FileManager.default.createDirectory(at: backupURL, withIntermediateDirectories: true)
        let itemNames = [
            "Conversations", "ConversationFolderState.json", ConversationAgentBinding.fileName,
            "ConversationTombstones.json", "ConversationPendingMutations", "ConversationPendingDeletions"
        ]
        let attachmentPaths = changedPaths.filter { $0.hasPrefix("Attachments/") }.sorted()
        for path in itemNames + attachmentPaths {
            let sourceURL = documentsURL.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else { continue }
            let copyURL = backupURL.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: copyURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: sourceURL, to: copyURL)
        }
        let manifest = ["itemNames": itemNames, "attachmentPaths": attachmentPaths]
        try JSONEncoder().encode(manifest).write(to: backupURL.appendingPathComponent("Manifest.json"))
    }

    func applyChanges(_ count: Int) throws {
        for change in changes.prefix(count) {
            if let data = change.data {
                try write([change.path: data], under: documentsURL)
            } else {
                try FileManager.default.removeItem(at: documentsURL.appendingPathComponent(change.path))
            }
        }
    }

    func recover() throws {
        try ConversationLocalTransaction.recoverPendingTransactions(
            fileManager: .default, documentsURL: documentsURL
        )
    }

    /// Runs `body` with a file manager that stops at step 1, then 2, until `body` runs to its end.
    func forEachInterruption(_ body: (InterruptingFileManager) throws -> Bool) throws {
        for step in 1...200 where try body(InterruptingFileManager(step: step)) {
            XCTAssertGreaterThan(step, 1)
            return
        }
        XCTFail("The operation never finished")
    }

    var transactionsURL: URL {
        documentsURL.appendingPathComponent("ConversationRecovery/Transactions", isDirectory: true)
    }

    func pendingBackups() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: transactionsURL.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: transactionsURL, includingPropertiesForKeys: nil)
    }

    func tree(at root: URL) throws -> [String: Data] {
        try ConversationStoreTree.files(at: root)
    }
}

// MARK: - InterruptingFileManager

// Fails every change from the given step on, so cleanup after the failure is lost as well.
// Safety: each instance is used by one synchronous test method.
private final class InterruptingFileManager: FileManager, @unchecked Sendable {
    private(set) var step: Int
    private var changeCount = 0
    private(set) var didFinish = true

    init(step: Int) {
        self.step = step
        super.init()
    }

    /// Counts again from here.
    func arm(step: Int) {
        self.step = step
        changeCount = 0
        didFinish = true
    }

    override func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        try countChange()
        try super.createDirectory(
            at: url, withIntermediateDirectories: createIntermediates, attributes: attributes
        )
    }

    override func copyItem(at srcURL: URL, to dstURL: URL) throws {
        try countChange()
        try super.copyItem(at: srcURL, to: dstURL)
    }

    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        try countChange()
        try super.moveItem(at: srcURL, to: dstURL)
    }

    override func removeItem(at url: URL) throws {
        try countChange()
        try super.removeItem(at: url)
    }

    private func countChange() throws {
        changeCount += 1
        guard changeCount < step else {
            didFinish = false
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
