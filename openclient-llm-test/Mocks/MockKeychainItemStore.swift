//
//  MockKeychainItemStore.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// An in-memory Keychain that counts its reads.
@MainActor
final class MockKeychainItemStore: KeychainItemStoreProtocol {
    var items: [String: Data] = [:]
    var failsReads = false
    var failsWrites = false
    /// Writes report success but keep nothing.
    var dropsWrites = false
    private(set) var readCount = 0
    /// Runs once, after the next read took its value and before it returns.
    var onNextRead: (() -> Void)?
    /// Runs once, before the next write takes effect.
    var onNextWrite: (() -> Void)?

    func readData(forKey key: String) -> KeychainRead<Data> {
        readCount += 1
        let result: KeychainRead<Data> = failsReads ? .failed : items[key].map { .found($0) } ?? .notFound
        let hook = onNextRead
        onNextRead = nil
        hook?()
        return result
    }

    func readItems(accountPrefix: String?) -> KeychainRead<[StoredKeychainItem]> {
        readCount += 1
        guard !failsReads else { return .failed }
        return .found(items.filter { $0.key.hasPrefix(accountPrefix ?? "") }.map {
            StoredKeychainItem(account: $0.key, data: $0.value)
        })
    }

    func setData(_ data: Data, forKey key: String, accessibility: CFString) -> Bool {
        let hook = onNextWrite
        onNextWrite = nil
        hook?()
        guard !failsWrites else { return false }
        if !dropsWrites { items[key] = data }
        return true
    }

    func deleteItem(forKey key: String) -> Bool {
        items[key] = nil
        return true
    }
}
