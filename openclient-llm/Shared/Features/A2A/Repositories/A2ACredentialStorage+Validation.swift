//
//  A2ACredentialStorage+Validation.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension A2ACredentialStorage {
    func staticCandidateIsUsable(
        _ credential: A2AAgentCredential,
        id: String,
        identity: A2ACredentialIdentity
    ) -> Bool {
        guard staticCredentialBaseIsUsable(credential, identity: identity) else { return false }
        guard let credentialKey = credential.credentialKey else { return true }
        if credentialKey == identity.storageKey { return true }
        let agents = settingsManager.getA2AAgents()
        return provenanceEstablishes(
            agentID: id,
            credentialKey: credentialKey,
            identity: identity,
            agents: agents
        )
    }

    func staticCredentialIsUsable(
        _ credential: A2AAgentCredential,
        identity: A2ACredentialIdentity
    ) -> Bool {
        guard staticCredentialBaseIsUsable(credential, identity: identity) else { return false }
        guard let credentialKey = credential.credentialKey else { return true }
        return credentialKey == identity.storageKey || provenanceEstablishes(
            agentID: identity.storageKey,
            credentialKey: credentialKey,
            identity: identity,
            agents: settingsManager.getA2AAgents()
        )
    }

    func staticCredentialBaseIsUsable(
        _ credential: A2AAgentCredential,
        identity: A2ACredentialIdentity
    ) -> Bool {
        !credential.token.isEmpty && normalizedOrigin(credential.origin) == identity.origin
    }

    func oidcCandidateIsUsable(
        _ credentials: A2AAgentOIDCCredentials,
        entry: A2AOIDCMigrationEntry,
        identity: A2ACredentialIdentity,
        canonicalMetadata: A2AAgentOAuthMetadata?
    ) -> Bool {
        oidcCredentialsAreUsable(
            credentials,
            identity: identity,
            metadata: metadataForPromotion(entry, canonicalMetadata: canonicalMetadata, identity: identity)
        )
    }

    func oidcCredentialsAreUsable(
        _ credentials: A2AAgentOIDCCredentials,
        identity: A2ACredentialIdentity,
        metadata: A2AAgentOAuthMetadata?
    ) -> Bool {
        guard oidcCredentialsMatch(credentials, identity: identity), !credentials.accessToken.isEmpty else {
            return false
        }
        if let expirationDate = credentials.expirationDate,
           expirationDate.timeIntervalSinceNow <= A2AAgentOIDCAuthManager.refreshSkew {
            guard let refreshToken = credentials.refreshToken, !refreshToken.isEmpty,
                  let metadata, metadataIsUsable(metadata, identity: identity) else { return false }
        }
        return true
    }

    func oidcCredentialsMatch(
        _ credentials: A2AAgentOIDCCredentials,
        identity: A2ACredentialIdentity
    ) -> Bool {
        guard case .openIDConnect(let issuer, _) = identity.scheme,
              normalizedOrigin(credentials.origin) == identity.origin else { return false }
        return A2AOIDCIssuer.normalized(credentials.issuer) == issuer
    }

    func metadataForPromotion(
        _ entry: A2AOIDCMigrationEntry,
        canonicalMetadata: A2AAgentOAuthMetadata?,
        identity: A2ACredentialIdentity
    ) -> A2AAgentOAuthMetadata? {
        if let metadata = entry.metadata, metadataIsUsable(metadata, identity: identity) { return metadata }
        if let canonicalMetadata, metadataIsUsable(canonicalMetadata, identity: identity) { return canonicalMetadata }
        return nil
    }

    func metadataIsUsable(
        _ metadata: A2AAgentOAuthMetadata,
        identity: A2ACredentialIdentity
    ) -> Bool {
        guard metadataMatches(metadata, identity: identity),
              usableURL(metadata.issuer),
              usableURL(metadata.authorizationEndpoint),
              usableURL(metadata.tokenEndpoint) else { return false }
        if let revocationEndpoint = metadata.revocationEndpoint { return usableURL(revocationEndpoint) }
        return true
    }

    func usableURL(_ value: String) -> Bool {
        guard let url = URL(string: value),
              let scheme = url.scheme, !scheme.isEmpty,
              let host = url.host, !host.isEmpty else { return false }
        return A2AOIDCDiscovery.isSecureTransport(url)
    }

    func normalizedOrigin(_ value: String) -> String? {
        guard let url = URL(string: value) else { return nil }
        let origin = A2AAgentOrigin.originString(from: url)
        return origin.isEmpty ? nil : origin
    }

    func credentialValue(_ read: KeychainRead<A2AAgentOIDCCredentials>) -> A2AAgentOIDCCredentials? {
        guard case .found(let credentials) = read else { return nil }
        return credentials
    }

    func oidcReadMatches(
        _ read: KeychainRead<A2AAgentOIDCCredentials>,
        _ expected: A2AAgentOIDCCredentials?
    ) -> Bool {
        switch (read, expected) {
        case (.found(let current), .some(let value)): return current == value
        case (.notFound, .none): return true
        default: return false
        }
    }

    func staticReadMatches(
        _ read: KeychainRead<A2AAgentCredential>,
        _ expected: KeychainRead<A2AAgentCredential>
    ) -> Bool {
        switch (read, expected) {
        case (.found(let lhs), .found(let rhs)): return lhs == rhs
        case (.notFound, .notFound): return true
        case (.failed, .failed): return true
        default: return false
        }
    }

    func unambiguousStaticFallback(
        _ entries: [(String, A2AAgentCredential)]
    ) -> A2AAgentCredential? {
        guard let first = entries.first else { return nil }
        guard entries.allSatisfy({ $0.1 == first.1 }) else { return nil }
        return first.1
    }

    func unambiguousOIDCFallback(
        _ entries: [A2AOIDCMigrationEntry]
    ) -> A2AAgentOIDCCredentials? {
        guard let first = entries.first, case .found(let credentials) = first.read else { return nil }
        guard entries.allSatisfy({ entry in
            guard case .found(let value) = entry.read else { return false }
            return value == credentials
        }) else { return nil }
        return credentials
    }

    func distinctStaticCredentials(
        _ entries: [(String, A2AAgentCredential)]
    ) -> [A2AAgentCredential] {
        var result: [A2AAgentCredential] = []
        for entry in entries where !result.contains(entry.1) { result.append(entry.1) }
        return result
    }

    func distinctOIDCCredentials(
        _ entries: [A2AOIDCMigrationEntry]
    ) -> [A2AAgentOIDCCredentials] {
        var result: [A2AAgentOIDCCredentials] = []
        for entry in entries {
            guard case .found(let credentials) = entry.read, !result.contains(credentials) else { continue }
            result.append(credentials)
        }
        return result
    }
}
