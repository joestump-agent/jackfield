//
//  ChatTargetAgentsModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The Agents section of the chat's target picker: what it shows for the configuration, the
/// sign-in, and the agents of the signed-in kagent server.
@MainActor
final class ChatTargetAgentsModelTests: XCTestCase {
    // MARK: - Properties

    private let agents = [
        KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
        KagentAgentSummary(id: "kagent/ops", namespace: "kagent", name: "ops")
    ]

    // MARK: - Helpers

    /// Yields until `condition` holds, or fails after a wall-clock bound.
    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }

    private func configuredSettings() -> MockSettingsManager {
        let settings = MockSettingsManager()
        settings.kagentServerConfiguration = KagentServerConfiguration(
            serverURL: "https://kagent.example.com",
            issuerURL: "https://identity.example.com",
            clientID: "jackfield"
        )
        return settings
    }

    // MARK: - Tests — Visibility

    func test_load_withoutAKagentServerConfigured_hidesTheSection() {
        // Given
        let settings = MockSettingsManager()
        settings.kagentServerConfiguration = .empty
        let sut = ChatTargetAgentsModel(
            settingsManager: settings,
            makeRepository: { ScriptedKagentRepository() },
            a2aAgentStore: StubA2AAgentStore(),
            isSignedIn: { true }
        )

        // When
        sut.load()

        // Then
        XCTAssertEqual(sut.state, .unconfigured)
        XCTAssertFalse(sut.isSectionVisible)
    }

    func test_load_signedOut_offersTheSignIn() {
        // Given
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { ScriptedKagentRepository() },
            a2aAgentStore: StubA2AAgentStore(),
            isSignedIn: { false }
        )

        // When
        sut.load()

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        XCTAssertTrue(sut.isSectionVisible)
    }

    // MARK: - Tests — Loading

    func test_load_signedIn_readsTheAgentsOfTheServer() async throws {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: agents)
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { repository },
            a2aAgentStore: StubA2AAgentStore(),
            isSignedIn: { true }
        )

        // When
        sut.load()
        await waitUntil {
            if case .loaded = sut.state { return true }
            return false
        }

        // Then
        XCTAssertEqual(sut.state, .loaded(agents.map(ChatTargetAgent.kagent)))
        XCTAssertTrue(sut.isSectionVisible)
    }

    func test_load_again_withoutForce_doesNotReadTheAgentsTwice() async throws {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: agents)
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { repository },
            a2aAgentStore: StubA2AAgentStore(),
            isSignedIn: { true }
        )
        sut.load()
        await waitUntil {
            if case .loaded = sut.state { return true }
            return false
        }

        // When
        sut.load()
        await Task.yield()

        // Then: the second read is skipped while the agents are already in hand.
        XCTAssertEqual(repository.recordedCalls.filter { $0 == "listAgents" }.count, 1)
    }

    func test_load_withForce_rereadsTheAgents() async throws {
        // Given
        let repository = ScriptedKagentRepository()
        repository.willList(agents: agents)
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { repository },
            a2aAgentStore: StubA2AAgentStore(),
            isSignedIn: { true }
        )
        sut.load()
        await waitUntil {
            if case .loaded = sut.state { return true }
            return false
        }

        // When
        sut.load(force: true)
        await waitUntil { repository.recordedCalls.filter { $0 == "listAgents" }.count == 2 }

        // Then
        XCTAssertEqual(repository.recordedCalls.filter { $0 == "listAgents" }.count, 2)
    }

    func test_load_whenTheReadFails_reportsTheFailure() async throws {
        // Given
        let repository = FailingListAgentsKagentRepository()
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { repository },
            a2aAgentStore: StubA2AAgentStore(),
            isSignedIn: { true }
        )

        // When
        sut.load()
        await waitUntil {
            if case .failed = sut.state { return true }
            return false
        }

        // Then
        guard case .failed(let message) = sut.state else {
            XCTFail("Expected a failed state")
            return
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertTrue(sut.isSectionVisible)
    }

    // MARK: - Tests — Sign-in

    func test_signInTapped_completingIt_loadsTheAgents() async throws {
        // Given: the section starts signed out, and the sign-in it runs brings one about.
        var signedIn = false
        let repository = ScriptedKagentRepository()
        repository.willList(agents: agents)
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { repository },
            a2aAgentStore: StubA2AAgentStore(),
            isSignedIn: { signedIn },
            performSignIn: { signedIn = true }
        )
        sut.load()
        XCTAssertEqual(sut.state, .signedOut)

        // When
        sut.signInTapped()
        await waitUntil {
            if case .loaded = sut.state { return true }
            return false
        }

        // Then
        XCTAssertTrue(signedIn)
        XCTAssertEqual(sut.state, .loaded(agents.map(ChatTargetAgent.kagent)))
        XCTAssertFalse(sut.isSigningIn)
    }

    func test_signInTapped_cancelledIt_keepsTheSectionOnSignIn() async throws {
        // Given
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { ScriptedKagentRepository() },
            isSignedIn: { false },
            performSignIn: { throw KagentAuthError.signInCancelled }
        )
        sut.load()

        // When
        sut.signInTapped()
        await waitUntil { !sut.isSigningIn }

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        XCTAssertFalse(sut.isSigningIn)
    }

    func test_signInTapped_failingIt_reportsTheFailure() async throws {
        // Given
        let sut = ChatTargetAgentsModel(
            settingsManager: configuredSettings(),
            makeRepository: { ScriptedKagentRepository() },
            isSignedIn: { false },
            performSignIn: { throw KagentAuthError.signInFailed }
        )
        sut.load()

        // When
        sut.signInTapped()
        await waitUntil {
            if case .failed = sut.state { return true }
            return false
        }

        // Then
        guard case .failed = sut.state else {
            XCTFail("Expected a failed state")
            return
        }
    }
}

// MARK: - FailingListAgentsKagentRepository

/// A kagent repository whose only working call is `listAgents`, which fails with a given error.
/// Safety: only used within serialized @MainActor test methods.
private final class FailingListAgentsKagentRepository: KagentRepository, @unchecked Sendable {
    func currentUser() async throws -> KagentUser { KagentUser(id: "user-1", label: "joe") }

    func listAgents(namespace: String?) async throws -> [KagentAgentSummary] {
        throw KagentError.unavailable
    }

    func getAgent(id: String) async throws -> KagentAgentDetail { throw KagentError.notFound }

    func listSessions(agentID: String?) async throws -> [KagentSessionSummary] { [] }

    func getSession(id: String) async throws -> KagentSessionSummary { throw KagentError.notFound }

    func createSession(agentID: String, name: String) async throws -> KagentSessionSummary {
        throw KagentError.notFound
    }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream {
        throw KagentError.notFound
    }

    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        throw KagentError.notFound
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        throw KagentError.notFound
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? { nil }
}
