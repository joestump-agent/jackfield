//
//  AgentTurnStream.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - AgentTurnStream

/// One A2A turn in progress, adapted to the existing agent-chat view model event shape.
nonisolated struct AgentTurnStream: Sendable {
    let events: AsyncStream<AgentTurnEvent>

    private let cancelStream: @Sendable () -> Void
    private let producingTask: Task<Void, Never>

    init(
        cancel: @escaping @Sendable () -> Void = {},
        produce: @escaping @Sendable (AsyncStream<AgentTurnEvent>.Continuation) async -> Void
    ) {
        cancelStream = cancel
        let (stream, continuation) = AsyncStream<AgentTurnEvent>.makeStream()
        events = stream
        producingTask = Task {
            await produce(continuation)
            continuation.finish()
        }
        continuation.onTermination = { [producingTask] _ in producingTask.cancel() }
    }

    func cancel() {
        cancelStream()
        producingTask.cancel()
    }
}
