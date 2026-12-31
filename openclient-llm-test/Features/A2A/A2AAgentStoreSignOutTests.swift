//
//  A2AAgentStoreSignOutTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/31/26.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Signing out and removing while the authorization server takes its time, or never answers.
@MainActor
final class A2AAgentStoreSignOutTests: XCTestCase {
    private var settings: MockSettingsManager!
    private var keychain: MockKeychainManager!

    override func setUp() async throws {
        try await super.setUp()
        settings = MockSettingsManager()
        keychain = MockKeychainManager()
        RevocationServer.reset()
    }

    override func tearDown() async throws {
        RevocationServer.reset()
        keychain = nil
        settings = nil
        try await super.tearDown()
    }

    // MARK: - Tests — A server that never answers

    func test_signOut_serverNeverAnswers_leavesTheAppUsableAndKeepsTheSignIn() async throws {
        // Given
        let store = makeStore(revocationTimeout: .milliseconds(500))
        let agent = await store.save(makeAgent("one"))
        let other = await store.save(makeAgent("other", host: "other.example.com"))
        signIn(agent)
        signIn(other)
        store.refreshAgents()

        // When
        let signOut = Task { await store.signOut(agentID: agent.id) }
        await waitUntil { RevocationServer.waitingCount == 1 }

        // Then: this runs on the main actor while the server has not answered.
        XCTAssertEqual(RevocationServer.waitingCount, 1)
        XCTAssertEqual(store.listAgents().map(\.id), [agent.id, other.id])
        let otherHeader = try await store.header(for: other)
        XCTAssertEqual(otherHeader?.value, "Bearer access-other")
        // And: nothing is sent with a token that is being revoked.
        await assertNeedsSignIn(agent, in: store)
        XCTAssertEqual(RevocationServer.waitingCount, 1)

        // Then: it fails in the end, and the sign-in is there for another attempt.
        let signedOut = await signOut.value
        XCTAssertTrue(signedOut.isEmpty)
        XCTAssertTrue(store.isSignedIn(agent))
        let header = try await store.header(for: agent)
        XCTAssertEqual(header?.value, "Bearer access-one")
    }

    func test_delete_serverNeverAnswers_keepsTheAgentAndAnnouncesNothing() async throws {
        // Given
        let store = makeStore(revocationTimeout: .milliseconds(200))
        let agent = await store.save(makeAgent("one"))
        signIn(agent)
        let deletions = DeletionRecorder(store: store)

        // When
        let isRemoved = await store.delete(agentID: agent.id)

        // Then
        XCTAssertFalse(isRemoved)
        XCTAssertEqual(store.listAgents().map(\.id), [agent.id])
        XCTAssertNotNil(keychain.getA2AAgentOIDCCredentials(agentID: try XCTUnwrap(agent.credentialKey)))
        XCTAssertTrue(deletions.listedIDs.isEmpty)

        // When: the server answers the next attempt.
        RevocationServer.answers = true
        let isRemovedNow = await store.delete(agentID: agent.id)

        // Then: it is announced once, with the agent gone.
        XCTAssertTrue(isRemovedNow)
        XCTAssertNil(keychain.getA2AAgentOIDCCredentials(agentID: try XCTUnwrap(agent.credentialKey)))
        XCTAssertEqual(deletions.listedIDs, [[]])
    }

    func test_save_replacingASignInTheServerNeverRevokes_keepsTheOldAgent() async throws {
        // Given
        let store = makeStore(revocationTimeout: .milliseconds(200))
        let agent = await store.save(makeAgent("one"))
        signIn(agent)

        // When: the card now names another sign-in provider.
        let saved = await store.save(makeAgent("one", issuer: "https://new-id.example.com"))

        // Then
        XCTAssertEqual(saved.credentialIdentity, agent.credentialIdentity)
        XCTAssertEqual(store.listAgents(), [agent])
        XCTAssertTrue(store.isSignedIn(agent))
    }

    // MARK: - Tests — Order

    func test_deleteDuringASignOut_waitsForItAndRevokesOnce() async throws {
        // Given
        let store = makeStore()
        let agent = await store.save(makeAgent("one"))
        signIn(agent)
        let deletions = DeletionRecorder(store: store)

        // When
        let signOut = Task { await store.signOut(agentID: agent.id) }
        await waitUntil { RevocationServer.waitingCount == 1 }
        let delete = Task { await store.delete(agentID: agent.id) }
        await Task.yield()
        XCTAssertEqual(store.listAgents().map(\.id), [agent.id])
        RevocationServer.answerWaiting()

        // Then
        let signedOut = await signOut.value
        let isRemoved = await delete.value
        XCTAssertEqual(signedOut.map(\.id), [agent.id])
        XCTAssertTrue(isRemoved)
        XCTAssertEqual(RevocationServer.requestCount, 1)
        XCTAssertEqual(deletions.listedIDs, [[]])
    }

    // MARK: - Tests — Agents pages

    func test_signOutOnThePage_showsProgressIgnoresASecondTapAndReportsTheFailure() async {
        // Given
        let store = makeStore(revocationTimeout: .milliseconds(500))
        let agent = await store.save(makeAgent("one"))
        signIn(agent)
        let sut = makeViewModel(store)
        sut.send(.viewAppeared)
        XCTAssertTrue(sut.offersSignOut(for: agent))

        // When
        sut.send(.signOut(agentID: agent.id))
        sut.send(.signOut(agentID: agent.id))
        sut.send(.delete(agentID: agent.id))
        await waitUntil { RevocationServer.waitingCount == 1 }

        // Then: the page works on while the server has not answered.
        XCTAssertTrue(sut.isEnding(agent.id))
        XCTAssertEqual(sut.signInStatus(for: agent), String(localized: "Signing out..."))
        sut.send(.addURLChanged("https://agent.example.com"))
        XCTAssertEqual(sut.enteredURL, "https://agent.example.com")
        XCTAssertEqual(RevocationServer.waitingCount, 1)

        // Then: the failure is reported, and Sign Out is offered again.
        await waitUntil { !sut.isEnding(agent.id) }
        XCTAssertNotNil(sut.endFailures[agent.id])
        XCTAssertTrue(sut.signOutAgentNames.isEmpty)
        XCTAssertTrue(sut.offersSignOut(for: agent))
        XCTAssertEqual(RevocationServer.requestCount, 1)

        // When: the server answers the next attempt.
        RevocationServer.answers = true
        sut.send(.signOut(agentID: agent.id))
        await waitUntil { !sut.isEnding(agent.id) }

        // Then
        XCTAssertNil(sut.endFailures[agent.id])
        XCTAssertEqual(sut.signOutAgentNames, [agent.name])
        XCTAssertFalse(sut.offersSignOut(for: agent))
    }

    func test_removeOnThePage_listsTheAgentUntilItIsGone() async {
        // Given
        let store = makeStore()
        let agent = await store.save(makeAgent("one"))
        signIn(agent)
        let sut = makeViewModel(store)
        sut.send(.viewAppeared)

        // When
        sut.send(.delete(agentID: agent.id))
        await waitUntil { RevocationServer.waitingCount == 1 }

        // Then
        XCTAssertEqual(sut.signInStatus(for: agent), String(localized: "Removing..."))
        XCTAssertNotNil(sut.entry(agentID: agent.id))

        // When
        RevocationServer.answerWaiting()
        await waitUntil { !sut.isEnding(agent.id) }

        // Then
        XCTAssertNil(sut.entry(agentID: agent.id))
        XCTAssertNil(sut.endFailures[agent.id])
    }

    // MARK: - Helpers

    private func makeStore(revocationTimeout: Duration = .seconds(12)) -> A2AAgentStore {
        A2AAgentStore(
            settingsManager: settings,
            keychainManager: keychain,
            revokeSession: RevocationServer.session,
            revocationTimeout: revocationTimeout
        )
    }

    private func makeViewModel(_ store: A2AAgentStore) -> A2AServersViewModel {
        A2AServersViewModel(
            catalog: A2AAgentCatalog(settingsManager: settings, store: store),
            store: store,
            keychainManager: keychain
        )
    }

    private func makeAgent(
        _ name: String, host: String = "agent.example.com", issuer: String = "https://id.example.com"
    ) -> A2AAgentRecord {
        A2AAgentRecord(
            cardURL: "https://\(host)/.well-known/agent-card.json",
            endpointURL: "https://\(host)/rpc",
            tenant: "",
            name: name,
            description: "",
            skills: [],
            authentication: .openIDConnect,
            cardOpenIDConnectURL: "\(issuer)/.well-known/openid-configuration"
        )
    }

    private func signIn(_ agent: A2AAgentRecord) {
        let key = agent.credentialKey ?? agent.id
        settings.setA2AAgentOAuthMetadata(A2AAgentOAuthMetadata(
            issuer: "https://id.example.com",
            authorizationEndpoint: "https://id.example.com/authorize",
            tokenEndpoint: "https://id.example.com/token",
            revocationEndpoint: "https://id.example.com/revoke"
        ), agentID: key)
        keychain.setA2AAgentOIDCCredentials(A2AAgentOIDCCredentials(
            accessToken: "access-\(agent.name)", refreshToken: "refresh-\(agent.name)", expirationDate: nil,
            origin: agent.endpointOrigin ?? "", issuer: "https://id.example.com"
        ), agentID: key)
    }

    private func assertNeedsSignIn(
        _ agent: A2AAgentRecord, in store: A2AAgentStore, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await store.header(for: agent)
            XCTFail("Expected the agent to need sign-in", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? A2AError, .authenticationRequired, file: file, line: line)
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

// MARK: - DeletionRecorder

/// What the store lists each time it announces a deletion.
@MainActor
private final class DeletionRecorder {
    private(set) var listedIDs: [[String]] = []
    private nonisolated(unsafe) var observer: (any NSObjectProtocol)?

    init(store: A2AAgentStore) {
        observer = NotificationCenter.default.addObserver(
            forName: .a2aAgentDidDelete, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.listedIDs.append(store.listAgents().map(\.id)) }
        }
    }

    deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }
}

// MARK: - RevocationServer

/// A revocation endpoint that answers only when it is told to.
private final class RevocationServer: URLProtocol {
    private struct State {
        var answers = false
        var requestCount = 0
        var waiting: [RevocationServer] = []
    }

    private static let state = LockedBox(State())

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Self.self]
        return URLSession(configuration: configuration)
    }

    static var answers: Bool {
        get { state.withValue { $0.answers } }
        set { state.withValue { $0.answers = newValue } }
    }

    static var requestCount: Int { state.withValue { $0.requestCount } }
    static var waitingCount: Int { state.withValue { $0.waiting.count } }

    static func reset() { state.withValue { $0 = State() } }

    static func answerWaiting() {
        let waiting = state.withValue { state in
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.answer() }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let answersNow = Self.state.withValue { state in
            state.requestCount += 1
            if !state.answers { state.waiting.append(self) }
            return state.answers
        }
        if answersNow { answer() }
    }

    override func stopLoading() {
        Self.state.withValue { state in state.waiting.removeAll { $0 === self } }
    }

    private func answer() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
