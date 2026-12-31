//
//  KeychainManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

typealias KeychainOIDCRevocationHandler = (String, A2AAgentOIDCCredentials) async -> Bool
protocol KeychainManagerProtocol: Sendable {
    func getServerBaseURL() -> String
    func setServerBaseURL(_ value: String)
    func getAPIKey() -> String
    func setAPIKey(_ value: String)
    func getCustomHeaders() -> [ServerHTTPHeader]
    func getChatIDHeaderName() -> String?
    func getSpeechServerAPIKey() -> String
    @discardableResult func setSpeechServerAPIKey(_ value: String) -> Bool
    @discardableResult func setServerConfiguration(
        serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader], chatIDHeaderName: String?
    ) -> Bool
    func getIsMemoryCloudSyncEnabled() -> Bool
    func setIsMemoryCloudSyncEnabled(_ value: Bool)
    func getMemoryCloudNamespace() -> String
    func setMemoryCloudNamespace(_ value: String)
    func getMCPAuthorizationScope() -> String?
    @discardableResult func setMCPAuthorizationScope(_ value: String) -> Bool
    func getMCPServerBearerToken(serverId: String) -> String?
    @discardableResult func setMCPServerBearerToken(_ value: String, serverId: String) -> Bool
    func deleteMCPServerBearerToken(serverId: String)
    func getMCPServerOAuthCredentials(serverId: String) -> MCPServerOAuthCredentials?
    @discardableResult func setMCPServerOAuthCredentials(
        accessToken: String, refreshToken: String?, serverId: String
    ) -> Bool
    func deleteMCPServerOAuthCredentials(serverId: String)
    func getMCPServerOAuthClient(serverId: String) -> MCPServerOAuthClient?
    @discardableResult func setMCPServerOAuthClient(
        clientID: String, clientSecret: String?, serverId: String
    ) -> Bool
    func deleteMCPServerOAuthClient(serverId: String)
    func deleteLegacyKagentCredentials()
    func readA2AAgentCredential(agentID: String) -> KeychainRead<A2AAgentCredential>
    @discardableResult func setA2AAgentCredential(_ credential: A2AAgentCredential, agentID: String) -> Bool
    func deleteA2AAgentCredential(agentID: String)
    func readA2AAgentOIDCCredentials(agentID: String) -> KeychainRead<A2AAgentOIDCCredentials>
    @discardableResult func setA2AAgentOIDCCredentials(_ credential: A2AAgentOIDCCredentials, agentID: String) -> Bool
    func deleteA2AAgentOIDCCredentials(agentID: String)
    @discardableResult func deleteMCPServerBearerTokenChecked(serverId: String) -> Bool
    @discardableResult func deleteMCPServerOAuthCredentialsChecked(serverId: String) -> Bool
    @discardableResult func deleteMCPServerOAuthClientChecked(serverId: String) -> Bool
    @discardableResult func deleteMCPServerSecretsChecked(serverId: String) -> Bool
    @discardableResult func deleteA2AAgentCredentialChecked(agentID: String) -> Bool
    @discardableResult func deleteA2AAgentOIDCCredentialsChecked(agentID: String) -> Bool
    @discardableResult func deleteLegacyKagentCredentialsChecked() -> Bool
    @discardableResult func deleteAllChecked(revokeOIDC: KeychainOIDCRevocationHandler?) async -> Bool
    func deleteAll()
}

extension KeychainManagerProtocol {
    // Existing conformers remain source-compatible; checked operations fail closed until they
    // implement the new requirements.
    @discardableResult func deleteMCPServerBearerTokenChecked(serverId: String) -> Bool { false }
    @discardableResult func deleteMCPServerOAuthCredentialsChecked(serverId: String) -> Bool { false }
    @discardableResult func deleteMCPServerOAuthClientChecked(serverId: String) -> Bool { false }
    @discardableResult func deleteA2AAgentCredentialChecked(agentID: String) -> Bool { false }
    @discardableResult func deleteA2AAgentOIDCCredentialsChecked(agentID: String) -> Bool { false }
    @discardableResult func deleteLegacyKagentCredentialsChecked() -> Bool { false }
    @discardableResult
    func deleteMCPServerSecretsChecked(serverId: String) -> Bool {
        return deleteMCPServerBearerTokenChecked(serverId: serverId) &&
            deleteMCPServerOAuthCredentialsChecked(serverId: serverId) &&
            deleteMCPServerOAuthClientChecked(serverId: serverId)
    }
    @discardableResult func deleteAllChecked() async -> Bool { await deleteAllChecked(revokeOIDC: nil) }
    @discardableResult
    func deleteAllChecked(revokeOIDC: KeychainOIDCRevocationHandler?) async -> Bool { false }
    func deleteMCPServerSecrets(serverId: String) {
        deleteMCPServerBearerToken(serverId: serverId)
        deleteMCPServerOAuthCredentials(serverId: serverId)
        deleteMCPServerOAuthClient(serverId: serverId)
    }

    @discardableResult
    func setServerConfiguration(serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader]) -> Bool {
        setServerConfiguration(
            serverBaseURL: serverBaseURL, apiKey: apiKey,
            customHeaders: customHeaders, chatIDHeaderName: getChatIDHeaderName()
        )
    }

    @discardableResult
    func setServerConfiguration(serverBaseURL: String, apiKey: String) -> Bool {
        setServerConfiguration(serverBaseURL: serverBaseURL, apiKey: apiKey, customHeaders: getCustomHeaders())
    }

    /// The credential stored for an agent, or nil when none is stored or the read failed.
    func getA2AAgentCredential(agentID: String) -> A2AAgentCredential? {
        guard case .found(let credential) = readA2AAgentCredential(agentID: agentID) else { return nil }
        return credential
    }

    /// The OpenID Connect credentials stored for an agent, or nil when none is stored or the
    /// read failed.
    func getA2AAgentOIDCCredentials(agentID: String) -> A2AAgentOIDCCredentials? {
        guard case .found(let credentials) = readA2AAgentOIDCCredentials(agentID: agentID) else { return nil }
        return credentials
    }
}

// Safety: All Keychain operations use thread-safe Security framework APIs.
// All stored properties are immutable (`let`).
final class KeychainManager: KeychainManagerProtocol, @unchecked Sendable {
    // MARK: - Properties

    private enum Keys {
        static let serverBaseURL = "wtf.stump.jackfield.serverBaseURL"
        static let apiKey = "wtf.stump.jackfield.apiKey"
        static let serverConfiguration = "wtf.stump.jackfield.serverConfiguration"
        static let mcpAuthorizationScope = "wtf.stump.jackfield.mcpAuthorizationScope"
        static let speechServerAPIKey = "wtf.stump.jackfield.speechServerAPIKey"
        static let mcpServerPrefix = "wtf.stump.jackfield.mcpServer."
        /// The kagent sign-in's access and refresh tokens. Nothing reads this item since agents
        /// moved to A2A; it is only deleted.
        static let legacyKagentCredentials = "wtf.stump.jackfield.kagent.credentials"
        static let a2aAgentCredentialPrefix = "wtf.stump.jackfield.a2aAgent."

        static func mcpServerKey(_ suffix: String, serverId: String) -> String {
            "\(mcpServerPrefix)\(serverId).\(suffix)"
        }

        static func a2aAgentKey(_ suffix: String, agentID: String) -> String {
            "\(a2aAgentCredentialPrefix)\(agentID).\(suffix)"
        }
    }

    private let service: String

    // MARK: - Init

    init(service: String = AppDataLocation.keychainService) {
        self.service = service
    }

    // MARK: - Public

    func getServerBaseURL() -> String {
        getServerConfiguration().serverBaseURL
    }

    func setServerBaseURL(_ value: String) {
        _ = setServerConfiguration(serverBaseURL: value, apiKey: getAPIKey())
    }

    func getAPIKey() -> String {
        getServerConfiguration().apiKey
    }

    func setAPIKey(_ value: String) {
        _ = setServerConfiguration(serverBaseURL: getServerBaseURL(), apiKey: value)
    }

    @discardableResult
    func setServerConfiguration(
        serverBaseURL: String, apiKey: String, customHeaders: [ServerHTTPHeader], chatIDHeaderName: String?
    ) -> Bool {
        guard ServerHTTPHeader.validationError(in: customHeaders, chatIDHeaderName: chatIDHeaderName) == nil else {
            return false
        }
        let existing = getData(forKey: Keys.serverConfiguration)
            .flatMap { try? JSONDecoder().decode(StoredServerConfiguration.self, from: $0) }
        // Another server must not receive the memories, so it starts with sync off and no namespace.
        let keepsServer = existing.map {
            MCPToolInfo.normalizedServerURL($0.serverBaseURL) == MCPToolInfo.normalizedServerURL(serverBaseURL)
        } ?? false
        let configuration = StoredServerConfiguration(
            serverBaseURL: serverBaseURL, apiKey: apiKey,
            customHeaders: customHeaders, chatIDHeaderName: chatIDHeaderName,
            memoryCloudSyncEnabled: keepsServer ? existing?.memoryCloudSyncEnabled : nil,
            memoryCloudNamespace: keepsServer ? existing?.memoryCloudNamespace : nil
        )
        guard let data = try? JSONEncoder().encode(configuration),
              setData(data, forKey: Keys.serverConfiguration) else { return false }
        deleteItem(forKey: Keys.serverBaseURL)
        deleteItem(forKey: Keys.apiKey)
        return true
    }

    func getCustomHeaders() -> [ServerHTTPHeader] {
        getServerConfiguration().customHeaders ?? []
    }

    func getChatIDHeaderName() -> String? {
        getServerConfiguration().chatIDHeaderName
    }

    func getIsMemoryCloudSyncEnabled() -> Bool {
        getServerConfiguration().memoryCloudSyncEnabled ?? false
    }

    func getSpeechServerAPIKey() -> String {
        getString(forKey: Keys.speechServerAPIKey) ?? ""
    }

    @discardableResult
    func setSpeechServerAPIKey(_ value: String) -> Bool {
        if value.isEmpty {
            return deleteItem(forKey: Keys.speechServerAPIKey)
        }
        return setString(value, forKey: Keys.speechServerAPIKey)
    }

    func setIsMemoryCloudSyncEnabled(_ value: Bool) {
        updateStoredConfiguration { $0.memoryCloudSyncEnabled = value }
    }

    func getMemoryCloudNamespace() -> String {
        getServerConfiguration().memoryCloudNamespace ?? ""
    }

    func setMemoryCloudNamespace(_ value: String) {
        updateStoredConfiguration { $0.memoryCloudNamespace = value }
    }

    func getMCPAuthorizationScope() -> String? {
        getString(forKey: Keys.mcpAuthorizationScope)
    }

    @discardableResult
    func setMCPAuthorizationScope(_ value: String) -> Bool {
        setString(value, forKey: Keys.mcpAuthorizationScope)
    }

    func getMCPServerBearerToken(serverId: String) -> String? {
        getString(forKey: Keys.mcpServerKey("bearerToken", serverId: serverId))
    }

    @discardableResult
    func setMCPServerBearerToken(_ value: String, serverId: String) -> Bool {
        setString(value, forKey: Keys.mcpServerKey("bearerToken", serverId: serverId))
    }

    func deleteMCPServerBearerToken(serverId: String) {
        _ = deleteMCPServerBearerTokenChecked(serverId: serverId)
    }
    @discardableResult
    func deleteMCPServerBearerTokenChecked(serverId: String) -> Bool {
        deleteItem(forKey: Keys.mcpServerKey("bearerToken", serverId: serverId))
    }

    func getMCPServerOAuthCredentials(serverId: String) -> MCPServerOAuthCredentials? {
        guard let accessToken = getString(forKey: Keys.mcpServerKey("oauthAccessToken", serverId: serverId))
        else { return nil }
        return MCPServerOAuthCredentials(
            accessToken: accessToken,
            refreshToken: getString(forKey: Keys.mcpServerKey("oauthRefreshToken", serverId: serverId))
        )
    }

    @discardableResult
    func setMCPServerOAuthCredentials(
        accessToken: String, refreshToken: String?, serverId: String
    ) -> Bool {
        guard setString(accessToken, forKey: Keys.mcpServerKey("oauthAccessToken", serverId: serverId))
        else { return false }
        if let refreshToken {
            guard setString(refreshToken, forKey: Keys.mcpServerKey("oauthRefreshToken", serverId: serverId))
            else { return false }
        } else {
            return deleteItem(forKey: Keys.mcpServerKey("oauthRefreshToken", serverId: serverId))
        }
        return true
    }

    func deleteMCPServerOAuthCredentials(serverId: String) {
        _ = deleteMCPServerOAuthCredentialsChecked(serverId: serverId)
    }
    @discardableResult
    func deleteMCPServerOAuthCredentialsChecked(serverId: String) -> Bool {
        let accessDeleted = deleteItem(forKey: Keys.mcpServerKey("oauthAccessToken", serverId: serverId))
        let refreshDeleted = deleteItem(forKey: Keys.mcpServerKey("oauthRefreshToken", serverId: serverId))
        return accessDeleted && refreshDeleted
    }

    func getMCPServerOAuthClient(serverId: String) -> MCPServerOAuthClient? {
        guard let clientID = getString(forKey: Keys.mcpServerKey("oauthClientId", serverId: serverId))
        else { return nil }
        return MCPServerOAuthClient(
            clientID: clientID,
            clientSecret: getString(forKey: Keys.mcpServerKey("oauthClientSecret", serverId: serverId))
        )
    }

    @discardableResult
    func setMCPServerOAuthClient(clientID: String, clientSecret: String?, serverId: String) -> Bool {
        guard setString(clientID, forKey: Keys.mcpServerKey("oauthClientId", serverId: serverId)) else {
            return false
        }
        if let clientSecret {
            guard setString(clientSecret, forKey: Keys.mcpServerKey("oauthClientSecret", serverId: serverId))
            else { return false }
        } else {
            return deleteItem(forKey: Keys.mcpServerKey("oauthClientSecret", serverId: serverId))
        }
        return true
    }

    func deleteMCPServerOAuthClient(serverId: String) {
        _ = deleteMCPServerOAuthClientChecked(serverId: serverId)
    }
    @discardableResult
    func deleteMCPServerOAuthClientChecked(serverId: String) -> Bool {
        let clientDeleted = deleteItem(forKey: Keys.mcpServerKey("oauthClientId", serverId: serverId))
        let secretDeleted = deleteItem(forKey: Keys.mcpServerKey("oauthClientSecret", serverId: serverId))
        return clientDeleted && secretDeleted
    }

    func deleteLegacyKagentCredentials() {
        _ = deleteLegacyKagentCredentialsChecked()
    }
    @discardableResult
    func deleteLegacyKagentCredentialsChecked() -> Bool {
        deleteItem(forKey: Keys.legacyKagentCredentials)
    }

    func readA2AAgentCredential(agentID: String) -> KeychainRead<A2AAgentCredential> {
        switch readData(forKey: Keys.a2aAgentKey("credential", agentID: agentID)) {
        case .notFound:
            return .notFound
        case .failed:
            return .failed
        case .found(let data):
            guard let credential = try? JSONDecoder().decode(A2AAgentCredential.self, from: data) else {
                return .failed
            }
            return .found(credential)
        }
    }

    @discardableResult
    func setA2AAgentCredential(_ credential: A2AAgentCredential, agentID: String) -> Bool {
        guard let data = try? JSONEncoder().encode(credential) else { return false }
        return setData(
            data,
            forKey: Keys.a2aAgentKey("credential", agentID: agentID),
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        )
    }

    func deleteA2AAgentCredential(agentID: String) {
        _ = deleteA2AAgentCredentialChecked(agentID: agentID)
    }
    @discardableResult
    func deleteA2AAgentCredentialChecked(agentID: String) -> Bool {
        deleteItem(forKey: Keys.a2aAgentKey("credential", agentID: agentID))
    }

    func readA2AAgentOIDCCredentials(agentID: String) -> KeychainRead<A2AAgentOIDCCredentials> {
        switch readData(forKey: Keys.a2aAgentKey("oidc", agentID: agentID)) {
        case .notFound:
            return .notFound
        case .failed:
            return .failed
        case .found(let data):
            guard let credentials = try? JSONDecoder().decode(A2AAgentOIDCCredentials.self, from: data) else {
                return .failed
            }
            return .found(credentials)
        }
    }

    @discardableResult
    func setA2AAgentOIDCCredentials(_ credential: A2AAgentOIDCCredentials, agentID: String) -> Bool {
        guard let data = try? JSONEncoder().encode(credential) else { return false }
        return setData(
            data,
            forKey: Keys.a2aAgentKey("oidc", agentID: agentID),
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        )
    }

    func deleteA2AAgentOIDCCredentials(agentID: String) {
        _ = deleteA2AAgentOIDCCredentialsChecked(agentID: agentID)
    }
    @discardableResult
    func deleteA2AAgentOIDCCredentialsChecked(agentID: String) -> Bool {
        deleteItem(forKey: Keys.a2aAgentKey("oidc", agentID: agentID))
    }

    func deleteAll() {
        _ = deleteAllItems()
    }
    /// Revokes all stored A2A OIDC credentials before any local item is deleted. If revocation
    /// cannot be performed or fails, the checked operation returns false and retains the items.
    @discardableResult
    func deleteAllChecked(revokeOIDC: KeychainOIDCRevocationHandler?) async -> Bool {
        switch readA2AOIDCEntries() {
        case .failed:
            return false
        case .notFound:
            break
        case .found(let entries):
            if !entries.isEmpty {
                guard let revokeOIDC else { return false }
                for entry in entries {
                    guard await revokeOIDC(entry.agentID, entry.credentials) else { return false }
                }
            }
        }
        return deleteAllItems()
    }
}

// MARK: - Private

private extension KeychainManager {
    struct StoredServerConfiguration: Codable {
        let serverBaseURL: String
        let apiKey: String
        var customHeaders: [ServerHTTPHeader]?
        var chatIDHeaderName: String?
        var memoryCloudSyncEnabled: Bool?
        var memoryCloudNamespace: String?
    }

    func getServerConfiguration() -> StoredServerConfiguration {
        if let data = getData(forKey: Keys.serverConfiguration),
           let configuration = try? JSONDecoder().decode(StoredServerConfiguration.self, from: data) {
            return configuration
        }
        let legacyConfiguration = StoredServerConfiguration(
            serverBaseURL: getString(forKey: Keys.serverBaseURL) ?? "",
            apiKey: getString(forKey: Keys.apiKey) ?? ""
        )
        if !legacyConfiguration.serverBaseURL.isEmpty || !legacyConfiguration.apiKey.isEmpty {
            _ = setServerConfiguration(
                serverBaseURL: legacyConfiguration.serverBaseURL,
                apiKey: legacyConfiguration.apiKey,
                customHeaders: [], chatIDHeaderName: nil
            )
        }
        return legacyConfiguration
    }

    /// Re-saves the stored server configuration after mutating it, so per-server options
    /// that are not part of the endpoint/credential fields survive an edit.
    func updateStoredConfiguration(_ mutate: (inout StoredServerConfiguration) -> Void) {
        var configuration = getServerConfiguration()
        mutate(&configuration)
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        _ = setData(data, forKey: Keys.serverConfiguration)
    }

    func getString(forKey key: String) -> String? {
        guard let data = getData(forKey: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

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

    func getData(forKey key: String) -> Data? {
        guard case .found(let data) = readData(forKey: key) else { return nil }
        return data
    }

    /// Logs the operation and its status code only, never the account or the value.
    /// errSecMissingEntitlement (-34018) means the build cannot use the data protection keychain.
    func logFailure(_ operation: String, status: OSStatus) {
        let description = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        LogManager.error("Keychain \(operation) failed: OSStatus \(status) (\(description))")
    }

    func setString(_ value: String, forKey key: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        return setData(data, forKey: key)
    }

    func setData(
        _ data: Data, forKey key: String, accessibility: CFString = kSecAttrAccessibleAfterFirstUnlock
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

    struct StoredKeychainItem: Sendable {
        let account: String
        let data: Data?
    }
    struct A2AOIDCEntry: Sendable {
        let agentID: String
        let credentials: A2AAgentOIDCCredentials
    }
    @discardableResult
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
    @discardableResult
    func deleteItems(accountPrefix: String) -> Bool {
        switch readItems(accountPrefix: accountPrefix) {
        case .notFound:
            return true
        case .failed:
            return false
        case .found(let items):
            for item in items {
                guard deleteItem(forKey: item.account) else { return false }
            }
        }
        switch readItems(accountPrefix: accountPrefix) {
        case .found(let remaining):
            return remaining.isEmpty
        case .notFound:
            return true
        case .failed:
            return false
        }
    }

    func readItems(accountPrefix: String? = nil) -> KeychainRead<[StoredKeychainItem]> {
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
    func readA2AOIDCEntries() -> KeychainRead<[A2AOIDCEntry]> {
        switch readItems(accountPrefix: Keys.a2aAgentCredentialPrefix) {
        case .failed:
            return .failed
        case .notFound:
            return .found([])
        case .found(let items):
            var entries: [A2AOIDCEntry] = []
            for item in items where item.account.hasSuffix(".oidc") {
                guard let data = item.data,
                      let credentials = try? JSONDecoder().decode(A2AAgentOIDCCredentials.self, from: data) else {
                    return .failed
                }
                let agentID = item.account
                    .dropFirst(Keys.a2aAgentCredentialPrefix.count)
                    .dropLast(".oidc".count)
                guard !agentID.isEmpty else { return .failed }
                entries.append(A2AOIDCEntry(agentID: String(agentID), credentials: credentials))
            }
            return .found(entries)
        }
    }
    @discardableResult
    func deleteAllItems() -> Bool {
        let fixedKeys = [
            Keys.serverBaseURL,
            Keys.apiKey,
            Keys.serverConfiguration,
            Keys.mcpAuthorizationScope,
            Keys.legacyKagentCredentials,
            Keys.speechServerAPIKey
        ]
        var result = true
        for key in fixedKeys {
            result = deleteItem(forKey: key) && result
        }
        result = deleteItems(accountPrefix: Keys.mcpServerPrefix) && result
        result = deleteItems(accountPrefix: Keys.a2aAgentCredentialPrefix) && result
        return result
    }
}
