//
//  KagentChatListActivityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// Which of an agent's chats the chat list shows as running or waiting for an answer, and when
/// that is read again.
@MainActor
final class KagentChatListActivityTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private let isSignedIn = SignInFlag()
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
    }

    override func tearDown() async throws {
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Reading with the list

    func test_viewAppeared_readsTheRunningAndWaitingSessionsWithTheList() async {
        // Given
        repository.willList(sessions: [session("running"), session("waiting"), session("idle")])
        repository.willReport(activeSessions: [
            KagentActiveSession(sessionID: "running", state: .working),
            KagentActiveSession(sessionID: "waiting", state: .inputRequired)
        ], for: agent.id)
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { !sut.isRefreshing && sut.state != .loading }

        // Then
        XCTAssertEqual(sut.activity(sessionID: "running"), KagentActiveSession(sessionID: "running", state: .working))
        XCTAssertEqual(
            sut.activity(sessionID: "waiting"), KagentActiveSession(sessionID: "waiting", state: .inputRequired)
        )
        XCTAssertNil(sut.activity(sessionID: "idle"))
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs, [agent.id])
    }

    func test_activity_sessionWithARunAndAQuestion_runningComesFirst() async {
        // Given: the question is listed before the run, so the order alone does not decide it.
        repository.willList(sessions: [session("both")])
        repository.willReport(activeSessions: [
            KagentActiveSession(sessionID: "both", state: .inputRequired),
            KagentActiveSession(sessionID: "both", state: .working)
        ], for: agent.id)
        let sut = makeSUT()
        sut.send(.viewAppeared)

        // When
        await waitUntil { sut.activity(sessionID: "both") != nil }

        // Then: the run going on is kept, as the repository and the Agents tab keep it.
        XCTAssertEqual(sut.activity(sessionID: "both")?.state, .working)
    }

    func test_viewAppeared_listFails_asksNothingAboutWhatIsRunning() async {
        // Given
        repository.willFailListSessions(with: .unavailable)
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .failed(KagentError.unavailable.localizedDescription) }

        // Then
        XCTAssertFalse(repository.recordedCalls.contains("activeSessions"))
        XCTAssertTrue(sut.activeSessions.isEmpty)
    }

    func test_viewAppeared_signedOut_asksNothingAndKeepsNoMarks() async {
        // Given
        let sut = makeSUT(signedIn: false)

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertTrue(repository.recordedCalls.isEmpty)
        XCTAssertTrue(sut.activeSessions.isEmpty)
        XCTAssertNil(sut.activity(sessionID: "running"))
    }

    func test_viewAppeared_signedOutAfterAMarkWasRead_clearsTheMarkAndAsksNothing() async {
        // Given: the list has read a session the agent is working in.
        repository.willList(sessions: [session("running")])
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "running", state: .working)], for: agent.id
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.activity(sessionID: "running") != nil }
        isSignedIn.value = false
        let asksBefore = repository.recordedCalls.count

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        XCTAssertTrue(sut.activeSessions.isEmpty)
        XCTAssertNil(sut.activity(sessionID: "running"))
        XCTAssertEqual(repository.recordedCalls.count, asksBefore)
    }

    // MARK: - Reading again

    func test_refreshTapped_readsAgain_soAFinishedRunIsNoLongerMarked() async {
        // Given
        repository.willList(sessions: [session("running"), session("waiting")])
        repository.willReport(activeSessions: [
            KagentActiveSession(sessionID: "running", state: .working),
            KagentActiveSession(sessionID: "waiting", state: .inputRequired)
        ], for: agent.id)
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.activity(sessionID: "running") != nil }
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "waiting", state: .working)], for: agent.id
        )

        // When
        sut.send(.refreshTapped)

        // Then
        await waitUntil { !sut.isRefreshing }
        XCTAssertNil(sut.activity(sessionID: "running"))
        XCTAssertEqual(sut.activity(sessionID: "waiting")?.state, .working)
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs, [agent.id, agent.id])
    }

    func test_refresh_whatIsRunningReadFails_keepsTheAnswerTheListHad() async {
        // Given
        repository.willList(sessions: [session("running")])
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "running", state: .working)], for: agent.id
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.activity(sessionID: "running") != nil }
        repository.willFailActiveSessions(agentID: agent.id, with: .unavailable)

        // When
        sut.send(.refreshTapped)

        // Then: the list is still a list, and the run is not reported stopped.
        await waitUntil { !sut.isRefreshing }
        XCTAssertEqual(loadedIDs(sut), ["running"])
        XCTAssertEqual(sut.activity(sessionID: "running")?.state, .working)
    }

    func test_refresh_waitsForWhatIsRunningToBeRead() async {
        // Given: the list arrives at once, and the server holds the read of what is running.
        repository.willList(sessions: [session("running")])
        repository.willHoldActiveSessions()
        let sut = makeSUT()
        let returned = ReturnProbe()
        Task {
            await sut.refresh()
            returned.hasReturned = true
        }
        await waitUntil { sut.state != .loading }

        // Then: the list is on screen, and the refresh has not returned over the held read.
        await waitUntil { repository.recordedActiveSessionAgentIDs == [agent.id] }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(returned.hasReturned)

        // When
        await repository.releaseActiveSessions()
        await waitUntil { returned.hasReturned }

        // Then
        XCTAssertFalse(sut.isRefreshing)
        XCTAssertEqual(loadedIDs(sut), ["running"])
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs, [agent.id])
    }

    // MARK: - Private

    private func makeSUT(signedIn: Bool = true) -> KagentAgentSessionsViewModel {
        isSignedIn.value = signedIn
        return KagentAgentSessionsViewModel(agent: agent, repository: repository, isSignedIn: { self.isSignedIn.value })
    }

    private func session(_ id: String) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: agent.id, name: id, state: .ready, updatedAt: Date(timeIntervalSince1970: 1_797_300_000),
            failureMessage: nil
        )
    }

    private func loadedIDs(_ sut: KagentAgentSessionsViewModel) -> [String] {
        guard case .loaded(let sessions) = sut.state else { return [] }
        return sessions.map(\.id)
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The view model did not reach the expected state", file: file, line: line)
    }
}

/// Whether a refresh returned, written on the main actor only.
@MainActor
private final class ReturnProbe {
    var hasReturned = false
}

/// Whether the kagent session is signed in, changed on the main actor only.
@MainActor
private final class SignInFlag {
    var value = true
}
