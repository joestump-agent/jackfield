//
//  ConversationLocalTransaction.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 10/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Changes several files of the conversation store together, or none of them.
///
/// The caller names every file it will write or remove before it changes anything. Those files are
/// copied and checked first, and the ones that do not exist yet are recorded, so a rollback puts
/// the store back and removes what was added. A file the caller leaves out is not restored.
nonisolated struct ConversationLocalTransaction {
    struct Verification {
        var conversations: [UUID: Conversation] = [:]
        var pendingMutationBases: [UUID: Conversation] = [:]
        var attachments: [CloudAttachmentKey: Data] = [:]
        var absentConversationIds: Set<UUID> = []
        var absentPendingMutationIds: Set<UUID> = []
        var absentPendingDeletionIds: Set<UUID> = []
        var absentAttachmentKeys: Set<CloudAttachmentKey> = []
        var exactConversationSet = false
        var emptyConversations = false
        var emptyPendingMutations = false
        var emptyAttachments = false
    }

    // MARK: - Properties

    static let tombstonesPath = "ConversationTombstones.json"
    static let deleteAllMarkerPath = "ConversationDeleteAll.json"

    private static let storePaths: Set<String> = [
        "Conversations",
        ConversationFolderState.fileName,
        ConversationAgentBinding.fileName,
        ConversationStorage.agentTargetMigrationFileName,
        ConversationStorage.pendingDraftRemovalFile,
        tombstonesPath,
        deleteAllMarkerPath,
        "ConversationLocalReset.json",
        "ConversationPendingMutations",
        "ConversationPendingDeletions"
    ]

    private static let manifestVersion = 2

    /// Which files a transaction changes. `itemNames` and `attachmentPaths` belong to the
    /// manifest without a version; never use those keys here. An older app must fail to read this
    /// one before it touches the store, because it takes a missing copy for a file to delete.
    private struct Manifest: Codable {
        let version: Int
        let savedPaths: [String]
        let absentPaths: [String]
    }

    /// Written before manifests had a version. A path without a copy did not exist.
    private struct UnversionedManifest: Decodable {
        let itemNames: [String]
        let attachmentPaths: [String]
    }

    private struct ManifestHeader: Decodable {
        let version: Int?
    }

    private struct Backup {
        let filesURL: URL
        let savedPaths: [String]
        let absentPaths: [String]
    }

    private let fileManager: FileManager
    private let documentsURL: URL
    private let backupURL: URL

    // MARK: - Init

    /// Covers the whole store. Use it only for a change that touches most of it.
    init(
        fileManager: FileManager,
        documentsURL: URL,
        attachmentKeys: Set<CloudAttachmentKey> = [],
        backsUpAllAttachments: Bool = false
    ) throws {
        let attachments = backsUpAllAttachments ? ["Attachments"] : Self.attachmentPaths(attachmentKeys)
        try self.init(
            fileManager: fileManager,
            documentsURL: documentsURL,
            changing: Self.storePaths.union(attachments)
        )
    }

    /// Covers only `paths`, which are files or folders relative to the documents folder.
    init(fileManager: FileManager, documentsURL: URL, changing paths: Set<String>) throws {
        self.fileManager = fileManager
        self.documentsURL = documentsURL
        let transactionsURL = Self.transactionsDirectory(documentsURL: documentsURL)
        let identifier = UUID().uuidString
        let stagingURL = transactionsURL.appendingPathComponent("\(identifier).staging", isDirectory: true)
        let backupURL = transactionsURL.appendingPathComponent("\(identifier).pending", isDirectory: true)
        self.backupURL = backupURL

        do {
            let filesURL = Self.filesDirectory(in: stagingURL)
            try fileManager.createDirectory(at: filesURL, withIntermediateDirectories: true)
            var savedPaths: [String] = []
            var absentPaths: [String] = []
            for path in paths.sorted() {
                let sourceURL = try url(for: path, in: documentsURL)
                guard fileManager.fileExists(atPath: sourceURL.path) else {
                    absentPaths.append(path)
                    continue
                }
                try copyVerified(from: sourceURL, to: filesURL.appendingPathComponent(path))
                savedPaths.append(path)
            }
            let manifest = Manifest(
                version: Self.manifestVersion, savedPaths: savedPaths, absentPaths: absentPaths
            )
            try JSONEncoder().encode(manifest).write(
                to: stagingURL.appendingPathComponent("Manifest.json"),
                options: .atomic
            )
            try fileManager.moveItem(at: stagingURL, to: backupURL)
        } catch {
            try? fileManager.removeItem(at: stagingURL)
            try? fileManager.removeItem(at: backupURL)
            throw error
        }
    }

    // MARK: - Paths

    static func conversationPath(_ id: UUID) -> String {
        "Conversations/\(id.uuidString).json"
    }

    static func pendingMutationPath(_ id: UUID) -> String {
        "ConversationPendingMutations/\(id.uuidString).json"
    }

    static func pendingDeletionPath(_ id: UUID) -> String {
        "ConversationPendingDeletions/\(id.uuidString).json"
    }

    static func attachmentFolderPath(_ id: UUID) -> String {
        "Attachments/\(id.uuidString)"
    }

    static func attachmentPaths(_ keys: some Sequence<CloudAttachmentKey>) -> Set<String> {
        Set(keys.map(ConversationAttachmentPath.relativePath))
    }

    // MARK: - Transaction

    static func recoverPendingTransactions(fileManager: FileManager, documentsURL: URL) throws {
        let transactionsURL = transactionsDirectory(documentsURL: documentsURL)
        guard fileManager.fileExists(atPath: transactionsURL.path) else { return }
        let backups = try fileManager.contentsOfDirectory(at: transactionsURL, includingPropertiesForKeys: nil)
        for backupURL in backups {
            let values = try backupURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            switch backupURL.pathExtension {
            case "staging", "committed":
                try fileManager.removeItem(at: backupURL)
                continue
            case "pending":
                break
            default:
                continue
            }
            let transaction = ConversationLocalTransaction(
                fileManager: fileManager,
                documentsURL: documentsURL,
                backupURL: backupURL
            )
            try transaction.rollback()
        }
    }

    func commit(verifying verification: Verification) throws {
        try verify(verification)
        try disposeRecovery()
    }

    func commit() throws {
        try verifyCurrentStore()
        try disposeRecovery()
    }

    /// Renaming the backup ends the transaction in one step. Removing it first could be interrupted
    /// halfway, and the next launch would then restore from what is left of it.
    private func disposeRecovery() throws {
        let committedURL = backupURL
            .deletingPathExtension()
            .appendingPathExtension("committed")
        try fileManager.moveItem(at: backupURL, to: committedURL)
        try? fileManager.removeItem(at: committedURL)
    }

    func rollback() throws {
        let backup = try loadBackup()
        let restoreURL = backupURL.appendingPathComponent("Restore", isDirectory: true)
        let displacedURL = backupURL.appendingPathComponent("Displaced", isDirectory: true)
        try removeIfPresent(restoreURL)
        try removeIfPresent(displacedURL)
        try fileManager.createDirectory(at: restoreURL, withIntermediateDirectories: true)

        // Every copy is checked and staged before the first live file is touched.
        var changedPaths: [String] = []
        for path in backup.savedPaths {
            let sourceURL = try url(for: path, in: backup.filesURL)
            guard fileManager.fileExists(atPath: sourceURL.path) else {
                throw CloudSyncError.invalidConversationData
            }
            let liveURL = try url(for: path, in: documentsURL)
            guard !fileManager.contentsEqual(atPath: sourceURL.path, andPath: liveURL.path) else { continue }
            try copyVerified(from: sourceURL, to: restoreURL.appendingPathComponent(path))
            changedPaths.append(path)
        }
        for path in changedPaths + backup.absentPaths {
            try restoreItem(
                destinationURL: url(for: path, in: documentsURL),
                stagedURL: restoreURL.appendingPathComponent(path),
                displacedURL: displacedURL.appendingPathComponent(path)
            )
        }
        try disposeRecovery()
    }
}

// MARK: - Private

private nonisolated extension ConversationLocalTransaction {
    init(fileManager: FileManager, documentsURL: URL, backupURL: URL) {
        self.fileManager = fileManager
        self.documentsURL = documentsURL
        self.backupURL = backupURL
    }

    static func transactionsDirectory(documentsURL: URL) -> URL {
        documentsURL
            .appendingPathComponent("ConversationRecovery", isDirectory: true)
            .appendingPathComponent("Transactions", isDirectory: true)
    }

    static func filesDirectory(in backupURL: URL) -> URL {
        backupURL.appendingPathComponent("Files", isDirectory: true)
    }

    func url(for path: String, in baseURL: URL) throws -> URL {
        guard path.hasPrefix("Attachments/") else { return baseURL.appendingPathComponent(path) }
        return try AttachmentFileResolver(fileManager: fileManager, baseURL: baseURL).resolve(relativePath: path)
    }

    func copyVerified(from sourceURL: URL, to destinationURL: URL) throws {
        try fileManager.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        guard fileManager.contentsEqual(atPath: sourceURL.path, andPath: destinationURL.path) else {
            throw CloudSyncError.invalidConversationData
        }
    }

    private func loadBackup() throws -> Backup {
        let data = try Data(contentsOf: backupURL.appendingPathComponent("Manifest.json"))
        let decoder = JSONDecoder()
        guard let version = try decoder.decode(ManifestHeader.self, from: data).version else {
            return try unversionedBackup(decoder.decode(UnversionedManifest.self, from: data))
        }
        guard version == Self.manifestVersion else { throw CloudSyncError.invalidConversationData }
        let manifest = try decoder.decode(Manifest.self, from: data)
        return Backup(
            filesURL: Self.filesDirectory(in: backupURL),
            savedPaths: manifest.savedPaths,
            absentPaths: manifest.absentPaths
        )
    }

    private func unversionedBackup(_ manifest: UnversionedManifest) throws -> Backup {
        var savedPaths: [String] = []
        var absentPaths: [String] = []
        for path in manifest.itemNames + manifest.attachmentPaths {
            if fileManager.fileExists(atPath: try url(for: path, in: backupURL).path) {
                savedPaths.append(path)
            } else {
                absentPaths.append(path)
            }
        }
        return Backup(filesURL: backupURL, savedPaths: savedPaths, absentPaths: absentPaths)
    }

    func verify(_ verification: Verification) throws {
        let decoder = SyncJSONCoding.makeDecoder()
        try verifyConversations(verification, decoder: decoder)
        try verifyPendingMutations(verification, decoder: decoder)
        try verifyPendingDeletions(verification)
        try verifyAttachments(verification)
        try verifyEmptyDirectories(verification)
    }

    func verifyConversations(_ verification: Verification, decoder: JSONDecoder) throws {
        for (id, expected) in verification.conversations {
            let url = documentsURL.appendingPathComponent("Conversations/\(id.uuidString).json")
            let decoded = try decoder.decode(Conversation.self, from: Data(contentsOf: url))
            try decoded.validateContextMetadata()
            guard decoded == expected else { throw CloudSyncError.invalidConversationData }
        }
        for id in verification.absentConversationIds {
            let url = documentsURL.appendingPathComponent("Conversations/\(id.uuidString).json")
            guard !fileManager.fileExists(atPath: url.path) else {
                throw CloudSyncError.invalidConversationData
            }
        }
        if verification.exactConversationSet {
            let ids = Set(try decodedConversations(
                in: documentsURL.appendingPathComponent("Conversations", isDirectory: true),
                decoder: decoder
            ).map(\.id))
            guard ids == Set(verification.conversations.keys) else {
                throw CloudSyncError.invalidConversationData
            }
        }
    }

    func verifyPendingMutations(_ verification: Verification, decoder: JSONDecoder) throws {
        for (id, expected) in verification.pendingMutationBases {
            let url = documentsURL.appendingPathComponent("ConversationPendingMutations/\(id.uuidString).json")
            let decoded = try decoder.decode(Conversation.self, from: Data(contentsOf: url))
            try decoded.validateContextMetadata()
            guard decoded == expected else { throw CloudSyncError.invalidConversationData }
        }
        for id in verification.absentPendingMutationIds {
            let url = documentsURL.appendingPathComponent("ConversationPendingMutations/\(id.uuidString).json")
            guard !fileManager.fileExists(atPath: url.path) else {
                throw CloudSyncError.invalidConversationData
            }
        }
    }

    func verifyPendingDeletions(_ verification: Verification) throws {
        for id in verification.absentPendingDeletionIds {
            let url = documentsURL.appendingPathComponent("ConversationPendingDeletions/\(id.uuidString).json")
            guard !fileManager.fileExists(atPath: url.path) else {
                throw CloudSyncError.invalidConversationData
            }
        }
    }

    func verifyAttachments(_ verification: Verification) throws {
        let resolver = AttachmentFileResolver(fileManager: fileManager, baseURL: documentsURL)
        for (key, expected) in verification.attachments {
            let url = try resolver.resolve(relativePath: ConversationAttachmentPath.relativePath(for: key))
            guard try Data(contentsOf: url) == expected else { throw CloudSyncError.missingAttachment }
        }
        for key in verification.absentAttachmentKeys {
            let url = try resolver.resolve(relativePath: ConversationAttachmentPath.relativePath(for: key))
            guard !fileManager.fileExists(atPath: url.path) else { throw CloudSyncError.missingAttachment }
        }
    }

    func verifyEmptyDirectories(_ verification: Verification) throws {
        if verification.emptyConversations {
            try requireEmptyDirectory(named: "Conversations")
        }
        if verification.emptyPendingMutations {
            try requireEmptyDirectory(named: "ConversationPendingMutations")
        }
        if verification.emptyAttachments {
            try requireEmptyDirectory(named: "Attachments")
        }
    }

    func verifyCurrentStore() throws {
        let decoder = SyncJSONCoding.makeDecoder()
        let conversations = try decodedConversations(
            in: documentsURL.appendingPathComponent("Conversations", isDirectory: true),
            decoder: decoder
        )
        _ = try decodedConversations(
            in: documentsURL.appendingPathComponent("ConversationPendingMutations", isDirectory: true),
            decoder: decoder
        )
        let resolver = AttachmentFileResolver(fileManager: fileManager, baseURL: documentsURL)
        for conversation in conversations {
            for attachment in conversation.messages.flatMap(\.attachments) {
                guard let key = try ConversationAttachmentPath.key(for: attachment) else {
                    throw CloudSyncError.missingAttachment
                }
                let url = try resolver.resolve(relativePath: ConversationAttachmentPath.relativePath(for: key))
                _ = try Data(contentsOf: url)
            }
        }
    }

    func decodedConversations(in directory: URL, decoder: JSONDecoder) throws -> [Conversation] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ).filter { $0.pathExtension == "json" }.map { url in
            let conversation = try decoder.decode(Conversation.self, from: Data(contentsOf: url))
            try conversation.validateContextMetadata()
            guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) == conversation.id else {
                throw CloudSyncError.invalidConversationData
            }
            return conversation
        }
    }

    func requireEmptyDirectory(named name: String) throws {
        let url = documentsURL.appendingPathComponent(name, isDirectory: true)
        guard fileManager.fileExists(atPath: url.path) else { return }
        guard try fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil).isEmpty else {
            throw CloudSyncError.invalidConversationData
        }
    }

    func restoreItem(
        destinationURL: URL,
        stagedURL: URL,
        displacedURL: URL
    ) throws {
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.createDirectory(
                at: displacedURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.moveItem(at: destinationURL, to: displacedURL)
        }
        do {
            if fileManager.fileExists(atPath: stagedURL.path) {
                try fileManager.createDirectory(
                    at: destinationURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fileManager.moveItem(at: stagedURL, to: destinationURL)
            }
            try removeIfPresent(displacedURL)
        } catch {
            if fileManager.fileExists(atPath: displacedURL.path) {
                try fileManager.moveItem(at: displacedURL, to: destinationURL)
            }
            throw error
        }
    }

    func removeIfPresent(_ url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }
}
