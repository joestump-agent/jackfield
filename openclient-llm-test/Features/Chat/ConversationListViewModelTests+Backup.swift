//
//  ConversationListViewModelTests+Backup.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension ConversationListViewModelTests {
    // MARK: - Tests — Backup

    func test_send_exportBackupTapped_storesTheFileUntilItIsConsumed() async throws {
        // Given
        let backupFile = URL(filePath: "/tmp/exported.json")
        mockLoadConversations.result = .success([])
        mockFetchModels.result = .success([])
        mockExportBackup.result = .success(backupFile)
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.exportBackupTapped)
        await waitUntil {
            guard case .loaded(let loadedState) = self.sut.state else { return false }
            return loadedState.backupFile == backupFile
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertEqual(mockExportBackup.executeCallCount, 1)
        XCTAssertEqual(loadedState.backupFile, backupFile)
        XCTAssertTrue(mockExportBackup.discardedFiles.isEmpty)

        // When
        sut.send(.backupFileConsumed)

        // Then
        XCTAssertNil(sut.backupFile)
        XCTAssertEqual(mockExportBackup.discardedFiles, [backupFile])
    }

    func test_send_importBackup_reloadsConversationsAndStoresResult() async throws {
        // Given
        let importedConversation = Conversation(modelId: "gpt-4")
        let importedFolder = ConversationFolder(id: UUID(), name: "Restored", updatedAt: .now)
        let result = ImportConversationsResult(
            importedConversationCount: 1,
            importedFolderCount: 1,
            restoredAttachmentCount: 2,
            skippedAttachmentCount: 0
        )
        mockLoadConversations.result = .success([])
        mockFetchModels.result = .success([])
        mockImportConversations.result = .success(result)
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))
        mockLoadConversations.result = .success([importedConversation])
        mockFolders.snapshot = .init(folders: [importedFolder], memberships: [])

        // When
        let backupFile = URL(filePath: "/tmp/chosen.json")
        sut.send(.importBackup(backupFile))
        await waitUntil {
            guard case .loaded(let loadedState) = self.sut.state else { return false }
            return loadedState.importResult == result
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertEqual(mockImportConversations.importedFiles, [backupFile])
        XCTAssertEqual(loadedState.conversations, [importedConversation])
        XCTAssertEqual(loadedState.folders, [importedFolder])
        XCTAssertEqual(loadedState.importResult, result)
    }

    func test_send_importBackup_whenImportFails_setsError() async throws {
        // Given
        mockLoadConversations.result = .success([])
        mockFetchModels.result = .success([])
        mockImportConversations.result = .failure(NSError(domain: "test", code: 1))
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.importBackup(URL(filePath: "/tmp/invalid.json")))
        await waitUntil {
            guard case .loaded(let loadedState) = self.sut.state else { return false }
            return loadedState.errorMessage != nil
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertNotNil(loadedState.errorMessage)
        XCTAssertNil(loadedState.importResult)
    }

    func test_send_importResultConsumed_clearsResult() async throws {
        // Given
        mockLoadConversations.result = .success([])
        mockFetchModels.result = .success([])
        mockImportConversations.result = .success(
            ImportConversationsResult(
                importedConversationCount: 1,
                restoredAttachmentCount: 0,
                skippedAttachmentCount: 0
            )
        )
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))
        sut.send(.importBackup(URL(filePath: "/tmp/chosen.json")))
        await waitUntil {
            guard case .loaded(let loadedState) = self.sut.state else { return false }
            return loadedState.importResult != nil
        }

        // When
        sut.send(.importResultConsumed)

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            return XCTFail("Expected loaded state")
        }
        XCTAssertNil(loadedState.importResult)
    }

    // MARK: - Tests — Progress and Cancel

    func test_send_exportBackupTapped_showsProgressAndRunsOneAtATime() async {
        // Given
        let gate = TestAsyncGate()
        mockExportBackup.gate = gate
        mockExportBackup.progress = [0.25, 0.5]
        sut = makeViewModel(state: .loaded(.init()))

        // When
        sut.send(.exportBackupTapped)
        sut.send(.importBackup(URL(filePath: "/tmp/chosen.json")))
        await waitUntil { self.sut.backupProgress == 0.5 }

        // Then
        XCTAssertEqual(sut.backupActivity, .exporting)
        XCTAssertEqual(sut.backupProgress, 0.5)

        // When
        await gate.open()
        await sut.backupTask?.value

        // Then
        XCTAssertNil(sut.backupActivity)
        XCTAssertNil(sut.backupProgress)
        XCTAssertNil(sut.backupTask)
        XCTAssertNotNil(sut.backupFile)
        XCTAssertTrue(mockImportConversations.importedFiles.isEmpty)
    }

    func test_send_backupCancelled_exportThatStillFinished_discardsItsFile() async {
        // Given
        let file = URL(filePath: "/tmp/exported.json")
        let gate = TestAsyncGate()
        mockExportBackup.gate = gate
        mockExportBackup.result = .success(file)
        sut = makeViewModel(state: .loaded(.init()))
        sut.send(.exportBackupTapped)

        // When
        sut.send(.backupCancelled)
        XCTAssertTrue(sut.isCancellingBackup)
        await gate.open()
        await sut.backupTask?.value

        // Then
        XCTAssertNil(sut.backupFile)
        XCTAssertEqual(mockExportBackup.discardedFiles, [file])
        XCTAssertNil(sut.errorMessage)
        XCTAssertFalse(sut.isCancellingBackup)
    }

    func test_send_backupCancelled_import_endsWithoutResultOrError() async {
        // Given
        let gate = TestAsyncGate()
        mockImportConversations.gate = gate
        sut = makeViewModel(state: .loaded(.init()))
        sut.send(.importBackup(URL(filePath: "/tmp/chosen.json")))

        // When
        sut.send(.backupCancelled)
        await gate.open()
        await sut.backupTask?.value

        // Then
        XCTAssertNil(sut.importResult)
        XCTAssertNil(sut.errorMessage)
        XCTAssertNil(sut.backupActivity)
    }

    func test_send_backupCancelled_afterTheImportWasStored_showsWhatItBrought() async {
        // Given
        let stored = Conversation(modelId: "gpt-4")
        let gate = TestAsyncGate()
        mockImportConversations.gate = gate
        mockImportConversations.ignoresCancellation = true
        mockLoadConversations.result = .success([stored])
        sut = makeViewModel(state: .loaded(.init()))
        sut.send(.importBackup(URL(filePath: "/tmp/chosen.json")))

        // When
        sut.send(.backupCancelled)
        await gate.open()
        await sut.backupTask?.value

        // Then
        XCTAssertNotNil(sut.importResult)
        XCTAssertEqual(sut.conversations, [stored])
    }
}
