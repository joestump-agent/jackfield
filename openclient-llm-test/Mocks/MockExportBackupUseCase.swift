//
//  MockExportBackupUseCase.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: Tests set the properties before each awaited execution. `execute` and `discard` only touch what a lock guards.
nonisolated final class MockExportBackupUseCase: ExportBackupUseCaseProtocol, @unchecked Sendable {
    // MARK: - Properties

    var result: Result<URL, Error> = .success(URL(filePath: "/dev/null"))
    /// Holds each export until it is opened, and lets a cancelled one end as the real one does.
    var gate: TestAsyncGate?
    var progress: [Double] = []
    private let calls = LockedBox((executed: 0, discarded: [URL]()))

    var executeCallCount: Int { calls.withValue { $0.executed } }
    var discardedFiles: [URL] { calls.withValue { $0.discarded } }

    // MARK: - Execute

    @concurrent
    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        calls.withValue { $0.executed += 1 }
        progress.forEach(onProgress)
        await gate?.wait()
        return try result.get()
    }

    func discard(_ file: URL) {
        calls.withValue { $0.discarded.append(file) }
    }
}
