//
//  KagentAgentsTabViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentAgentsTabViewModelTests: XCTestCase {
    // MARK: - Tests

    func test_send_viewAppeared_whileLoading_showsLoadingThenAgents() async {
        // Given
        let agents = Self.agents
        let repository = StubKagentRepository(result: .success(agents))
        let sut = makeSUT(repository: repository, isSignedIn: true)

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .loading)
        await waitUntil { sut.state == .loaded(agents) }
        XCTAssertEqual(sut.isRefreshing, false)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 1)
    }

    func test_send_viewAppeared_whenSignedOut_showsSignedOutWithoutRequest() async {
        // Given
        let repository = StubKagentRepository(result: .success(Self.agents))
        let sut = makeSUT(repository: repository, isSignedIn: false)

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 0)
    }

    func test_send_refreshTapped_afterSignOut_showsSignedOutAndClearsAgents() async {
        // Given
        let repository = StubKagentRepository(result: .success(Self.agents))
        let isSignedIn = SignedInFlag(value: true)
        let sut = makeSUT(repository: repository, signedInFlag: isSignedIn)
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded(Self.agents) }

        // When
        isSignedIn.value = false
        sut.send(.refreshTapped)

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        XCTAssertEqual(sut.isRefreshing, false)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 1)
    }

    func test_send_viewAppeared_emptyList_showsEmpty() async {
        // Given
        let sut = makeSUT(repository: StubKagentRepository(result: .success([])), isSignedIn: true)

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .empty }
    }

    func test_send_viewAppeared_kagentFailure_showsLocalizedFailure() async {
        // Given
        let sut = makeSUT(
            repository: StubKagentRepository(result: .failure(KagentError.unavailable)),
            isSignedIn: true
        )

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .failed(KagentError.unavailable.localizedDescription) }
    }

    func test_send_viewAppeared_rejectedToken_showsSignedOut() async {
        // Given
        let sut = makeSUT(
            repository: StubKagentRepository(result: .failure(KagentError.unauthenticated)),
            isSignedIn: true
        )

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .signedOut }
    }

    func test_send_viewAppeared_unknownError_showsGenericFailure() async {
        // Given
        struct Unexpected: Error {}
        let sut = makeSUT(repository: StubKagentRepository(result: .failure(Unexpected())), isSignedIn: true)

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .failed(String(localized: "The agents could not be loaded. Try again.")) }
    }

    func test_send_retryTapped_afterFailure_reloads() async {
        // Given
        let repository = StubKagentRepository(result: .failure(KagentError.unavailable))
        let sut = makeSUT(repository: repository, isSignedIn: true)
        sut.send(.viewAppeared)
        await waitUntil {
            if case .failed = sut.state { return true }
            return false
        }

        // When
        await repository.setResult(.success(Self.agents))
        sut.send(.retryTapped)

        // Then
        XCTAssertEqual(sut.isRefreshing, true)
        await waitUntil { sut.state == .loaded(Self.agents) }
        XCTAssertEqual(sut.isRefreshing, false)
    }

    func test_refresh_whileLoaded_refreshesAndReturnsWhenSettled() async {
        // Given
        let repository = StubKagentRepository(result: .success(Self.agents))
        let sut = makeSUT(repository: repository, isSignedIn: true)
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded(Self.agents) }
        let other = [KagentAgentSummary(id: "default/other", namespace: "default", name: "Other")]
        await repository.setResult(.success(other))
        // When
        await sut.refresh()

        // Then
        XCTAssertEqual(sut.state, .loaded(other))
        XCTAssertEqual(sut.isRefreshing, false)
        let callCount = await repository.listAgentsCallCount
        XCTAssertEqual(callCount, 2)
    }

    // MARK: - Private

    private static let agents = [
        KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    private func makeSUT(
        repository: any KagentRepository,
        isSignedIn: Bool = true
    ) -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(repository: repository, isSignedIn: { isSignedIn })
    }

    private func makeSUT(
        repository: any KagentRepository,
        signedInFlag: SignedInFlag
    ) -> KagentAgentsTabViewModel {
        KagentAgentsTabViewModel(repository: repository, isSignedIn: { signedInFlag.value })
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not met")
    }
}

/// A signed-in flag the test flips, for a session that ends while the tab is open.
@MainActor
private final class SignedInFlag {
    var value: Bool

    init(value: Bool) {
        self.value = value
    }
}

/// Answers `listAgents` with a scripted result and counts the calls. An actor, so a load that
/// outlives its test cannot race the assertion.
private actor StubKagentRepository: KagentRepository {
    private(set) var listAgentsCallCount = 0
    private var result: Result<[KagentAgentSummary], any Error>

    init(result: Result<[KagentAgentSummary], any Error>) {
        self.result = result
    }

    func setResult(_ newResult: Result<[KagentAgentSummary], any Error>) {
        result = newResult
    }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] {
        listAgentsCallCount += 1
        return try result.get()
    }

    func currentUser() async throws -> KagentUser { throw StubError.unexpectedCall }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw StubError.unexpectedCall }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] { throw StubError.unexpectedCall }

    func getSession(id: String) async throws -> KagentSessionSummary { throw StubError.unexpectedCall }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        throw StubError.unexpectedCall
    }

    func streamTurn(sessionID: String, agentID: String, text: String) async throws -> KagentTurnStream {
        throw StubError.unexpectedCall
    }
}

private enum StubError: Error {
    case unexpectedCall
}
