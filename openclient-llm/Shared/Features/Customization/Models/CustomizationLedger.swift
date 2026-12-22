//
//  CustomizationLedger.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Ledger Record
//
// A local-only record stored per conversation ID that tracks per-field user ownership
// (title, tags, project) and whether the automatic customization run has completed.
// User edits (renames, tag updates, folder moves) set the corresponding user ownership flag.
//
// @joestump 12/22/2026 - Created for conversation metadata customization.

nonisolated struct CustomizationLedgerRecord: Codable, Equatable, Sendable {
    // MARK: - Constants

    static let fileName = "CustomizationLedger.json"
    static let recordsDirectory = "CustomizationLedger"

    // MARK: - Properties

    let conversationId: UUID
    let isTitleUserOwned: Bool
    let areTagsUserOwned: Bool
    let isProjectUserOwned: Bool
    let automaticRunCompleted: Bool
    let updatedAt: Date

    // MARK: - Init

    init(
        conversationId: UUID,
        isTitleUserOwned: Bool = false,
        areTagsUserOwned: Bool = false,
        isProjectUserOwned: Bool = false,
        automaticRunCompleted: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.conversationId = conversationId
        self.isTitleUserOwned = isTitleUserOwned
        self.areTagsUserOwned = areTagsUserOwned
        self.isProjectUserOwned = isProjectUserOwned
        self.automaticRunCompleted = automaticRunCompleted
        self.updatedAt = updatedAt
    }
}
