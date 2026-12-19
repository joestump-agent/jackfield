//
//  A2UIBatchError.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// One message of an applied A2UI batch that failed, with where it failed.
///
/// Batches are non-transactional: a failing message is reported here and the rest of the batch
/// still applies, as the A2UI protocol requires.
nonisolated struct A2UIBatchError: Error, LocalizedError, Sendable {
    /// Position of the failing message in the batch.
    let messageIndex: Int
    /// The surface the message targeted, when the message named one.
    let surfaceID: String?
    /// Why the message failed, from the parser or the processor.
    let reason: String

    var errorDescription: String? {
        "A2UI message \(messageIndex) failed: \(reason)"
    }
}
