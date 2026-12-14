//
//  AgentLiveToolCall.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// A tool call that is executing in the current agent round and is not yet part of the persisted transcript.
nonisolated struct AgentLiveToolCall: Equatable, Sendable {
    // MARK: - Properties

    let toolCall: ToolCall
    var result: String?
}
