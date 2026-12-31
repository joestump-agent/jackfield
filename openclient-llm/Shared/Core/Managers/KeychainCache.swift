//
//  KeychainCache.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import Synchronization

/// Keeps values read from the Keychain in memory, so that checks which run for every streamed
/// token do not query it again.
///
/// It only ever holds what a successful read returned. A failed read and an absent item are not
/// kept, so the next read asks the Keychain again. A write or a delete drops the item instead of
/// storing the new value, so reading a value back to confirm a write still reads the Keychain.
nonisolated final class KeychainCache: Sendable {
    static let shared = KeychainCache()

    private struct Key: Hashable {
        let service: String
        let account: String
    }

    private struct State {
        var values: [Key: any Sendable] = [:]
        /// Counts the starts and ends of changes. A read that overlaps one may have returned the
        /// old value, so it is not kept.
        var revision = 0
        var changesInProgress = 0
    }

    private let state = Mutex(State())

    /// Returns the kept value, or runs `load` and keeps what it finds. The lock is not held while
    /// `load` runs.
    func read<Value: Sendable>(
        service: String, account: String, load: () -> KeychainRead<Value>
    ) -> KeychainRead<Value> {
        let key = Key(service: service, account: account)
        let (kept, revision) = state.withLock { ($0.values[key], $0.revision) }
        if let value = kept as? Value { return .found(value) }
        let result = load()
        guard case .found(let value) = result else { return result }
        state.withLock {
            guard $0.changesInProgress == 0, $0.revision == revision else { return }
            $0.values[key] = value
        }
        return result
    }

    /// Runs a change to one item, or to every item of the service when `account` is nil. The
    /// values it affects are dropped first, and nothing is kept until the change has finished.
    func invalidate<Result>(service: String, account: String? = nil, during change: () -> Result) -> Result {
        state.withLock {
            if let account {
                $0.values[Key(service: service, account: account)] = nil
            } else {
                $0.values = $0.values.filter { $0.key.service != service }
            }
            $0.revision += 1
            $0.changesInProgress += 1
        }
        defer {
            state.withLock {
                $0.revision += 1
                $0.changesInProgress -= 1
            }
        }
        return change()
    }
}
