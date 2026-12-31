//
//  MockImportConversationsUseCase.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: Tests set the properties before each awaited execution. `execute` only changes what a lock guards.
nonisolated final class MockImportConversationsUseCase: ImportConversationsUseCaseProtocol, @unchecked Sendable {
    // MARK: - Properties

    var result = Result<ImportConversationsResult, Error>.success(
        ImportConversationsResult(
            importedConversationCount: 0,
            restoredAttachmentCount: 0,
            skippedAttachmentCount: 0
        )
    )
    /// Holds each import until it is opened. A cancelled one then throws, unless `ignoresCancellation` is set, which is
    /// an import whose chats were stored before the cancellation arrived.
    var gate: TestAsyncGate?
    var ignoresCancellation = false
    private let files = LockedBox([URL]())

    var importedFiles: [URL] { files.withValue { $0 } }

    // MARK: - Execute

    @concurrent
    func execute(
        contentsOf file: URL, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ImportConversationsResult {
        files.withValue { $0.append(file) }
        await gate?.wait()
        if !ignoresCancellation { try Task.checkCancellation() }
        return try result.get()
    }
}
