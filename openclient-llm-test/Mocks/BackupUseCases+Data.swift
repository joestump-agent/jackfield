//
//  BackupUseCases+Data.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

extension ExportBackupUseCase {
    /// Exports to a file, as the app does, and returns what is in it.
    func execute() async throws -> Data {
        let file = try await execute(onProgress: { _ in })
        defer { discard(file) }
        return try Data(contentsOf: file)
    }
}

extension ImportConversationsUseCase {
    /// Imports `data` from a file, as the app does.
    func execute(_ data: Data) async throws -> ImportConversationsResult {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try await execute(contentsOf: file, onProgress: { _ in })
    }
}
