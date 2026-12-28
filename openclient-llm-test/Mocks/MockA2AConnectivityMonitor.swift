//
//  MockA2AConnectivityMonitor.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// A connectivity monitor a test drives: the `wake` and `networkPathChanged` helpers are how
/// the real monitor's coalesced events arrive, and nothing watches the real system.
@MainActor
final class MockA2AConnectivityMonitor: A2AConnectivityMonitoring {
    // MARK: - Properties

    let events: AsyncStream<A2AConnectivityEvent>
    private let continuation: AsyncStream<A2AConnectivityEvent>.Continuation

    /// Whether the owner began the watch, which is how a test knows it subscribed.
    private(set) var isWatching = false

    // MARK: - Init

    init() {
        let (stream, continuation) = AsyncStream<A2AConnectivityEvent>.makeStream()
        events = stream
        self.continuation = continuation
    }

    // MARK: - A2AConnectivityMonitoring

    func start() {
        isWatching = true
    }

    func stop() {
        isWatching = false
    }

    // MARK: - Test helpers

    /// The Mac came back from sleep.
    func wake() {
        continuation.yield(.systemWoke)
    }

    /// A satisfied path moved to other interfaces, past the coalescing the real monitor applies.
    func networkPathChanged() {
        continuation.yield(.networkPathChanged)
    }
}
