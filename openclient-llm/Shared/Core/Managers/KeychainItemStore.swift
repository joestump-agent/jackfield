//
//  KeychainItemStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

struct StoredKeychainItem: Sendable {
    let account: String
    let data: Data?
}

/// The Keychain items of one service. Every call goes to the Keychain; `KeychainManager` keeps
/// what it read in a `KeychainCache`.
protocol KeychainItemStoreProtocol: Sendable {
    func readData(forKey key: String) -> KeychainRead<Data>
    func readItems(accountPrefix: String?) -> KeychainRead<[StoredKeychainItem]>
    func setData(_ data: Data, forKey key: String, accessibility: CFString) -> Bool
    /// Deletes an item and confirms with a read that it is gone.
    func deleteItem(forKey key: String) -> Bool
}

struct KeychainItemStore: KeychainItemStoreProtocol {
    let service: String

    /// Reads the raw bytes stored under a key, telling a genuinely absent entry apart from a
    /// failed read. A failed read is logged with its status; a missing entry is not.
    func readData(forKey key: String) -> KeychainRead<Data> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseDataProtectionKeychain as String: true
        ]

        var result: AnyObject?
        let status = WorkCounter.counted(.keychainRead, SecItemCopyMatching(query as CFDictionary, &result))

        guard status == errSecSuccess else {
            if status != errSecItemNotFound { logFailure("read", status: status) }
            return status == errSecItemNotFound ? .notFound : .failed
        }

        guard let data = result as? Data else { return .failed }
        return .found(data)
    }

    func readItems(accountPrefix: String?) -> KeychainRead<[StoredKeychainItem]> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecUseDataProtectionKeychain as String: true
        ]
        var result: AnyObject?
        let status = WorkCounter.counted(.keychainRead, SecItemCopyMatching(query as CFDictionary, &result))
        if status == errSecItemNotFound { return .found([]) }
        guard status == errSecSuccess else {
            logFailure("read items", status: status)
            return .failed
        }
        guard let items = result as? [[String: Any]] else { return .failed }
        var storedItems: [StoredKeychainItem] = []
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String else { return .failed }
            if let accountPrefix, !account.hasPrefix(accountPrefix) { continue }
            storedItems.append(StoredKeychainItem(
                account: account,
                data: item[kSecValueData as String] as? Data
            ))
        }
        return .found(storedItems)
    }

    func setData(
        _ data: Data, forKey key: String, accessibility: CFString
    ) -> Bool {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecUseDataProtectionKeychain as String: true
        ]
        let updateStatus = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else {
            logFailure("update", status: updateStatus)
            return false
        }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = accessibility
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            logFailure("add", status: addStatus)
            return false
        }
        return true
    }

    func deleteItem(forKey key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecUseDataProtectionKeychain as String: true
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            logFailure("delete", status: status)
            return false
        }
        // A successful SecItemDelete status alone is not enough: confirm that the item is gone.
        switch readData(forKey: key) {
        case .notFound:
            return true
        case .found, .failed:
            return false
        }
    }

    /// Logs the operation and its status code only, never the account or the value.
    /// errSecMissingEntitlement (-34018) means the build cannot use the data protection keychain.
    private func logFailure(_ operation: String, status: OSStatus) {
        let description = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        LogManager.error("Keychain \(operation) failed: OSStatus \(status) (\(description))")
    }
}
