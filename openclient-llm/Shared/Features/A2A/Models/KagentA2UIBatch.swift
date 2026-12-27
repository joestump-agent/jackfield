//
//  KagentA2UIBatch.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentA2UIAppliedBatch

/// An A2UI batch a kagent chat fed its surface store, with the turn it arrived in: how many user
/// messages the transcript held when it came. The turns that stay are rebuilt from these when a
/// reply is dropped.
nonisolated struct KagentA2UIAppliedBatch: Equatable, Sendable {
    let turn: Int
    let batch: KagentA2UIBatch
}

// MARK: - KagentA2UIBatch

/// The A2UI messages of one data part, in the order the agent sent them. The list is not a
/// transactional unit: the surface store decodes and applies each in turn and reports the ones
/// that fail. The messages are agent-authored JSON, carried as data and never read as text.
nonisolated struct KagentA2UIBatch: Equatable, Sendable {
    /// Stable identity of the data part, under the artifact it arrived in.
    let id: String
    /// Each A2UI message as JSON.
    let messages: [Data]
    /// The ids of the surfaces this batch creates, in order. A batch that creates none only
    /// changes surfaces earlier batches made, so the chat shows no new row for it.
    let surfaceIDs: [String]
    /// The ids of the surfaces this batch deletes, in order. A deleted surface leaves its row.
    var deletedSurfaceIDs: [String] = []

    /// Whether the chat shows this batch as a row of its own.
    var createsSurface: Bool {
        !surfaceIDs.isEmpty
    }
}
