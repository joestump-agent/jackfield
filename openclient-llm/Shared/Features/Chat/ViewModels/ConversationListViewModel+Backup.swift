//
//  ConversationListViewModel+Backup.swift
//  openclient-llm
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension ConversationListViewModel {
    // MARK: - Types

    enum BackupActivity: Equatable {
        case exporting
        case importing
    }

    // MARK: - Backup

    /// Runs one export or import at a time, off the main actor, and follows its progress. `work` gets the function it
    /// reports its progress with.
    func runBackup(
        _ activity: BackupActivity, _ work: @escaping @MainActor (@escaping @Sendable (Double) -> Void) async -> Void
    ) {
        guard backupTask == nil else { return }
        backupActivity = activity
        let (fractions, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let progressTask = Task { [weak self] in
            for await fraction in fractions {
                // What follows the last step, such as storing the chats, has no measure of its own.
                self?.backupProgress = fraction < 1 ? fraction : nil
            }
        }
        backupTask = Task {
            await work { continuation.yield($0) }
            continuation.finish()
            await progressTask.value
            backupTask = nil
            backupActivity = nil
            backupProgress = nil
            isCancellingBackup = false
        }
    }

    /// Asks the export or import to stop. It ends when it has removed what it wrote, or, when all of an import was
    /// stored already, with its result.
    func cancelBackup() {
        guard let backupTask else { return }
        isCancellingBackup = true
        backupTask.cancel()
    }

    func discardBackupFile() {
        if let backupFile { exportBackupUseCase.discard(backupFile) }
        backupFile = nil
    }
}
