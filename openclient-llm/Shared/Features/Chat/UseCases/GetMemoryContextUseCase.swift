//
//  GetMemoryContextUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 16/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol GetMemoryContextUseCaseProtocol: Sendable {
    func execute() -> String
}

struct GetMemoryContextUseCase: GetMemoryContextUseCaseProtocol {
    // MARK: - Properties

    private let manager: MemoryManagerProtocol

    // MARK: - Init

    init(manager: MemoryManagerProtocol = MemoryManager()) {
        self.manager = manager
    }

    // MARK: - Execute

    func execute() -> String {
        let enabledItems = enabledItemsDeduplicatedByID()
        guard !enabledItems.isEmpty else { return "" }

        let lines = enabledItems.map { "- \($0.content)" }.joined(separator: "\n")
        return "## Memory\n\(lines)"
    }

    /// Filters to enabled items and drops duplicate ids so a local item and a remote
    /// LiteLLM entry mirrored under the same id contribute a single line.
    private func enabledItemsDeduplicatedByID() -> [MemoryItem] {
        var seenIDs = Set<UUID>()
        return manager.getItems().filter { item in
            item.isEnabled && seenIDs.insert(item.id).inserted
        }
    }
}
