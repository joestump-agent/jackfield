//
//  A2ACredentialStorageTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 23/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2ACredentialStorageTests: XCTestCase {
    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!
    private var storage: A2ACredentialStorage!

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        storage = A2ACredentialStorage(settingsManager: settings, keychainManager: keychain)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    func test_migrate_staticLegacyEntry_becomesTheSharedEntry() throws {
        // Given: a record that held its credential under an older key.
        let agent = try legacyRecord()
        let identity = try XCTUnwrap(agent.credentialIdentity)
        let credentialKey = try XCTUnwrap(agent.credentialKey)
        settings.setA2AAgents([agent])
        keychain.setA2AAgentCredential(
            A2AAgentCredential(token: "legacy-secret", origin: "https://agent.example.com"),
            agentID: "legacy-key"
        )

        // When
        storage.migrate(agents: [agent])
        let credential = storage.staticCredential(identity: identity, credentialKey: credentialKey)

        // Then: the secret is read from the shared key and the old entry is gone.
        XCTAssertEqual(credential?.token, "legacy-secret")
        XCTAssertEqual(credential?.credentialKey, credentialKey)
        XCTAssertNil(keychain.a2aAgentCredentials["legacy-key"])
    }

    func test_migrate_OIDCLegacyEntry_becomesTheSharedEntry() throws {
        // Given: a record that held its sign-in under an older key.
        let agent = try legacyRecord(openIDConnect: true)
        let identity = try XCTUnwrap(agent.credentialIdentity)
        let credentialKey = try XCTUnwrap(agent.credentialKey)
        settings.setA2AAgents([agent])
        let metadata = A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: nil
        )
        let credentials = A2AAgentOIDCCredentials(
            accessToken: "legacy-access", refreshToken: "refresh-legacy", expirationDate: nil,
            origin: "https://agent.example.com", issuer: "https://id.example.com"
        )
        keychain.setA2AAgentOIDCCredentials(credentials, agentID: "legacy-key")
        settings.setA2AAgentOAuthMetadata(metadata, agentID: "legacy-key")

        // When
        storage.migrate(agents: [agent])
        let stored = storage.oidcCredentials(identity: identity, credentialKey: credentialKey)

        // Then
        XCTAssertEqual(stored, credentials)
        XCTAssertEqual(settings.getA2AAgentOAuthMetadata(agentID: credentialKey), metadata)
        XCTAssertNil(keychain.a2aAgentOIDCCredentials["legacy-key"])
        XCTAssertNil(settings.getA2AAgentOAuthMetadata(agentID: "legacy-key"))
    }

    private func legacyRecord(openIDConnect: Bool = false) throws -> A2AAgentRecord {
        let record = A2AAgentRecord(
            id: "random-id",
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: openIDConnect ? .openIDConnect : .bearerToken,
            securitySchemeName: openIDConnect ? nil : "bearer",
            cardOpenIDConnectURL: openIDConnect
                ? "https://id.example.com/.well-known/openid-configuration" : nil
        )
        let identity = try XCTUnwrap(record.credentialIdentity)
        return A2AAgentRecord(
            id: "random-id",
            cardURL: record.cardURL,
            endpointURL: record.endpointURL,
            tenant: "",
            name: "Agent",
            description: "",
            skills: [],
            authentication: record.authentication,
            securitySchemeName: record.securitySchemeName,
            cardOpenIDConnectURL: record.cardOpenIDConnectURL,
            legacyCredentialKeys: ["random-id": "legacy-key"],
            legacyCredentialProvenance: [
                A2ACredentialKeyProvenance(
                    agentID: "random-id", credentialKey: "legacy-key", identityKey: identity.storageKey
                )
            ]
        )
    }

    func test_legacyIDs_fingerprintOnlyProvenanceFromAnotherIssuer_doesNotSelectIt() throws {
        let fixture = try makeFixture()
        settings.setA2AAgents([fixture.agent, fixture.otherAgent])
        settings.setA2ACredentialProvenanceState(A2ACredentialProvenanceState(provenance: [
            A2ACredentialKeyProvenance(
                agentID: fixture.otherAgent.id,
                credentialKey: "legacy-shared",
                identityKey: fixture.fingerprint
            )
        ]))

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey
        )

        XCTAssertFalse(ids.contains("legacy-shared"))
    }

    func test_legacyIDs_legacyKeyWithScopedProvenanceFromAnotherIssuer_doesNotSelectIt() throws {
        let fixture = try makeFixture()
        settings.setA2AAgents([fixture.agent, fixture.otherAgent])
        settings.setA2ACredentialProvenanceState(A2ACredentialProvenanceState(provenance: [
            A2ACredentialKeyProvenance(
                agentID: fixture.agent.legacyIDs[0],
                credentialKey: "legacy-shared",
                identityKey: fixture.legacyIdentityKey
            ),
            A2ACredentialKeyProvenance(
                agentID: fixture.otherAgent.id,
                credentialKey: "legacy-shared",
                identityKey: fixture.fingerprint
            )
        ]))

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey
        )

        XCTAssertFalse(ids.contains("legacy-shared"))
    }

    func test_legacyIDs_canonicalProvenanceForMatchingIdentity_selectsIt() throws {
        let fixture = try makeFixture()
        settings.setA2AAgents([fixture.agent, fixture.otherAgent])
        settings.setA2ACredentialProvenanceState(A2ACredentialProvenanceState(provenance: [
            A2ACredentialKeyProvenance(
                agentID: fixture.agent.legacyIDs[0],
                credentialKey: "legacy-matching",
                identityKey: fixture.identity.storageKey
            )
        ]))

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey
        )

        XCTAssertTrue(ids.contains("legacy-matching"))
    }

    func test_legacyIDs_legacyKeyWithScopedProvenanceForMatchingIdentity_selectsIt() throws {
        let fixture = try makeFixture()
        settings.setA2AAgents([fixture.agent, fixture.otherAgent])
        settings.setA2ACredentialProvenanceState(A2ACredentialProvenanceState(provenance: [
            A2ACredentialKeyProvenance(
                agentID: fixture.agent.legacyIDs[0],
                credentialKey: "legacy-matching",
                identityKey: fixture.legacyIdentityKey
            ),
            A2ACredentialKeyProvenance(
                agentID: fixture.agent.legacyIDs[0],
                credentialKey: "legacy-matching",
                identityKey: fixture.fingerprint
            )
        ]))

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey
        )

        XCTAssertTrue(ids.contains("legacy-matching"))
    }

    func test_legacyIDs_unrelatedAdditionalAgent_doesNotSelectItsAliases() throws {
        let fixture = try makeFixture()
        settings.setA2AAgents([fixture.agent])

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey,
            additionalAgents: [fixture.otherAgent]
        )

        XCTAssertFalse(ids.contains(fixture.otherAgent.id))
        XCTAssertFalse(ids.contains(fixture.otherAgent.derivedID))
    }

    func test_legacyIDs_canonicalProvenanceForUnrelatedAgent_doesNotSelectIt() throws {
        let fixture = try makeFixture()
        settings.setA2AAgents([fixture.agent, fixture.otherAgent])
        settings.setA2ACredentialProvenanceState(A2ACredentialProvenanceState(provenance: [
            A2ACredentialKeyProvenance(
                agentID: fixture.otherAgent.id,
                credentialKey: "legacy-other",
                identityKey: fixture.identity.storageKey
            )
        ]))

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey
        )

        XCTAssertFalse(ids.contains("legacy-other"))
        XCTAssertFalse(ids.contains(fixture.otherAgent.id))
    }

    func test_legacyIDs_canonicalProvenanceWithSharedLegacyAlias_doesNotSelectIt() throws {
        let fixture = try makeFixture()
        let otherAgent = makeAgent(
            id: "agent-b",
            cardSuffix: "b",
            issuer: "https://id-b.example.com/.well-known/openid-configuration",
            scopes: ["openid", "profile"],
            legacyIDs: [fixture.agent.legacyIDs[0]]
        )
        settings.setA2AAgents([fixture.agent, otherAgent])
        settings.setA2ACredentialProvenanceState(A2ACredentialProvenanceState(provenance: [
            A2ACredentialKeyProvenance(
                agentID: fixture.agent.legacyIDs[0],
                credentialKey: "legacy-matching",
                identityKey: fixture.identity.storageKey
            )
        ]))

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey
        )

        XCTAssertFalse(ids.contains("legacy-matching"))
    }

    func test_legacyIDs_unrelatedRecordKeySet_doesNotSelectIt() throws {
        let fixture = try makeFixture()
        let otherAgent = makeAgent(
            id: "agent-b",
            cardSuffix: "b",
            issuer: "https://id-b.example.com/.well-known/openid-configuration",
            scopes: ["openid", "profile"],
            legacyIDs: ["agent-b-legacy"],
            legacyCredentialKeySets: [fixture.identity.storageKey: ["legacy-other"]]
        )
        settings.setA2AAgents([fixture.agent, otherAgent])

        let ids = storage.legacyIDs(
            identity: fixture.identity,
            credentialKey: fixture.identity.storageKey
        )

        XCTAssertFalse(ids.contains("legacy-other"))
        XCTAssertFalse(ids.contains("agent-b-legacy"))
    }

    private func makeFixture() throws -> ProvenanceFixture {
        let scopes = ["openid", "profile"]
        let agent = makeAgent(
            id: "agent-a",
            cardSuffix: "a",
            issuer: "https://id-a.example.com/.well-known/openid-configuration",
            scopes: scopes,
            legacyIDs: ["agent-a-legacy"]
        )
        let otherAgent = makeAgent(
            id: "agent-b",
            cardSuffix: "b",
            issuer: "https://id-b.example.com/.well-known/openid-configuration",
            scopes: scopes
        )
        let identity = try XCTUnwrap(agent.credentialIdentity)
        guard case .openIDConnect(let issuer, let effectiveScopes) = identity.scheme else {
            throw A2AError.authenticationRequired
        }
        return ProvenanceFixture(
            agent: agent,
            otherAgent: otherAgent,
            identity: identity,
            fingerprint: A2AOIDCScopes.fingerprint(effectiveScopes),
            legacyIdentityKey: legacyIdentityKey(origin: identity.origin, issuer: issuer)
        )
    }

    private func makeAgent(
        id: String,
        cardSuffix: String,
        issuer: String,
        scopes: [String],
        legacyIDs: [String] = [],
        legacyCredentialKeySets: [String: [String]]? = nil
    ) -> A2AAgentRecord {
        A2AAgentRecord(
            id: id,
            cardURL: "https://agent.example.com/.well-known/agent-card-\(cardSuffix).json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "",
            name: "Agent \(cardSuffix)",
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: issuer,
            scopes: scopes,
            legacyIDs: legacyIDs,
            legacyCredentialKeySets: legacyCredentialKeySets
        )
    }

    private func legacyIdentityKey(origin: String, issuer: String) -> String {
        [origin, "openIDConnect", issuer]
            .map { "\($0.utf8.count):\($0)" }
            .joined(separator: "|")
    }

    private struct ProvenanceFixture {
        let agent: A2AAgentRecord
        let otherAgent: A2AAgentRecord
        let identity: A2ACredentialIdentity
        let fingerprint: String
        let legacyIdentityKey: String
    }
}
