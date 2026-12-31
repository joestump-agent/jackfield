//
//  WorkCounter.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Counts expensive work so tests can assert how often it runs instead of how long it takes.
///
/// A test runs code inside `WorkCounter.$recorder.withValue(recorder)`; only work done by that task
/// and the tasks it starts is counted, so other tests and the test host do not disturb the count.
/// Release builds record nothing.
nonisolated enum WorkCounter {
    // MARK: - Supporting Types

    enum Work: Hashable, Sendable {
        case keychainRead
        case conversationDecode
        case toolRegistryBuild
        case generatedImageDecode
        case markdownRender
    }

#if DEBUG
    final class Recorder: Sendable {
        private let counts = LockedBox<[Work: Int]>([:])
        private let mainThreadCounts = LockedBox<[Work: Int]>([:])

        func count(of work: Work) -> Int {
            counts.withValue { $0[work, default: 0] }
        }

        /// How much of `work` ran on the main thread.
        func mainThreadCount(of work: Work) -> Int {
            mainThreadCounts.withValue { $0[work, default: 0] }
        }

        fileprivate func add(_ work: Work) {
            counts.withValue { $0[work, default: 0] += 1 }
            guard Thread.isMainThread else { return }
            mainThreadCounts.withValue { $0[work, default: 0] += 1 }
        }
    }

    // MARK: - Properties

    @TaskLocal static var recorder: Recorder?
#endif

    // MARK: - Public

    static func record(_ work: Work) {
#if DEBUG
        recorder?.add(work)
#endif
    }

    /// Records `work` and returns `value`, to count an existing expression in place.
    static func counted<Value>(_ work: Work, _ value: Value) -> Value {
        record(work)
        return value
    }
}
