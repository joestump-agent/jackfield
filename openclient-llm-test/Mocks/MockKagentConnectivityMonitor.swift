//
//  MockKagentConnectivityMonitor.swift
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
final class MockKagentConnectivityMonitor: KagentConnectivityMonitoring {
    // MARK: - Properties

    let events: AsyncStream<KagentConnectivityEvent>
    private let continuation: AsyncStream<KagentConnectivityEvent>.Continuation

    /// Whether the owner began the watch, which is how a test knows it subscribed.
    private(set) var isWatching = false

    // MARK: - Init

    init() {
        let (stream, continuation) = AsyncStream<KagentConnectivityEvent>.makeStream()
        events = stream
        self.continuation = continuation
    }

    // MARK: - KagentConnectivityMonitoring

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
