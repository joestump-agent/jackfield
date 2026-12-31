//
//  ConversationExportFileRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Writes the file a shared chat is handed over as, and removes the readable copies sharing leaves.
///
/// Each export gets a folder of its own, so two chats with one title never replace each other's
/// file. The system copies the file for the receiver but never says when it is done, so an export
/// is removed by age, and all of them at launch.
nonisolated struct ConversationExportFileRepository: Sendable {
    // MARK: - Properties

    static let directoryName = "ConversationExports"
    static let leftoversRemovedKey = "conversationExportLeftoversRemoved_v1"
    private static let lifetime: TimeInterval = 60 * 60

    private let temporaryDirectory: URL
    private let defaultsSuiteName: String?
    private let exportConversationUseCase: ExportConversationUseCase

    private var exportsDirectory: URL {
        temporaryDirectory.appending(path: Self.directoryName, directoryHint: .isDirectory)
    }

    // MARK: - Init

    init(
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        attachmentRepository: AttachmentRepositoryProtocol = AttachmentRepository(),
        defaultsSuiteName: String? = nil
    ) {
        self.temporaryDirectory = temporaryDirectory
        self.defaultsSuiteName = defaultsSuiteName
        exportConversationUseCase = ExportConversationUseCase(attachmentRepository: attachmentRepository)
    }

    // MARK: - Public

    @concurrent
    func write(_ file: ConversationExportFile) async throws -> URL {
        let data = try exportConversationUseCase.execute(file.conversation, agentBindings: file.agentBindings)
        try Task.checkCancellation()
        let url = try makeFile(named: file.fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Where to write one export: a file, not written yet, in a new folder of its own.
    func makeFile(named fileName: String) throws -> URL {
        removeExports(madeBefore: Date().addingTimeInterval(-Self.lifetime))
        let directory = exportsDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: fileName, directoryHint: .notDirectory)
    }

    /// Removes a file `makeFile` named, with its folder.
    func remove(_ file: URL) {
        let directory = file.deletingLastPathComponent()
        guard directory.deletingLastPathComponent().lastPathComponent == Self.directoryName else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Removes the exports of earlier runs and, once, the ones versions before this type wrote
    /// straight into the temporary directory for every history row they drew. An export made since
    /// `launch` stays: this runs at a low priority, so one can be on its way to a receiver by then.
    @concurrent
    func removeLeftovers(from launch: Date) async {
        removeExports(madeBefore: launch)
        let userDefaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? AppDataLocation.defaults
        guard !userDefaults.bool(forKey: Self.leftoversRemovedKey) else { return }
        for url in contents(of: temporaryDirectory) where url.pathExtension == "json" && isExport(url) {
            try? FileManager.default.removeItem(at: url)
        }
        userDefaults.set(true, forKey: Self.leftoversRemovedKey)
    }

    // MARK: - Private

    private func removeExports(madeBefore date: Date) {
        for url in contents(of: exportsDirectory) {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            guard let modified = values?.contentModificationDate, modified < date else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func contents(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
    }

    /// Whether a file ends as an export does. The temporary directory of the Mac build without the
    /// App Sandbox is shared with other apps, so a name alone is no reason to delete anything. An
    /// export's keys are sorted, which puts the format's name in the last few lines.
    private func isExport(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: end > 256 ? end - 256 : 0)) != nil,
              let tail = try? handle.readToEnd() else { return false }
        return tail.range(of: Data("\"\(ConversationExportDocument.formatIdentifier)\"".utf8)) != nil
    }
}
