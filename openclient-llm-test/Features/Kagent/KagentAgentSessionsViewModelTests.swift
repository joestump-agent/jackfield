//
//  KagentAgentSessionsViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The chat list of one agent: which sessions it reads, their order, and its states.
@MainActor
final class KagentAgentSessionsViewModelTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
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

    // MARK: - Loading

    func test_viewAppeared_listsThisAgentsSessions_updatedLastFirst_andUndatedOnesAfterInServerOrder() async {
        // Given: the server lists the oldest session first, with two it did not date.
        repository.willList(sessions: [
            session("oldest", updatedAt: Date(timeIntervalSince1970: 1_797_300_000)),
            session("undated-1", updatedAt: nil),
            session("newest", updatedAt: Date(timeIntervalSince1970: 1_797_363_424)),
            session("undated-2", updatedAt: nil),
            session("middle", updatedAt: Date(timeIntervalSince1970: 1_797_350_000))
        ])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .loading)
        await waitUntil { sut.state != .loading }
        XCTAssertEqual(loadedIDs(sut), ["newest", "middle", "oldest", "undated-1", "undated-2"])
        XCTAssertEqual(repository.recordedListedAgentIDs, [agent.id])
        XCTAssertFalse(sut.isRefreshing)
    }

    func test_newestFirst_sessionsUpdatedAtTheSameTime_keepTheServerOrder() {
        // Given
        let updatedAt = Date(timeIntervalSince1970: 1_797_363_424)
        let sessions = [session("a", updatedAt: updatedAt), session("b", updatedAt: updatedAt)]

        // When / Then
        XCTAssertEqual(KagentAgentSessionsViewModel.newestFirst(sessions).map(\.id), ["a", "b"])
    }

    func test_viewAppeared_noSessions_showsEmpty() async {
        // Given
        repository.willList(sessions: [])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .empty }
        XCTAssertTrue(sut.sections.isEmpty)
    }

    func test_viewAppeared_signedOut_showsSignedOutWithoutRequest() {
        // Given
        let sut = makeSUT(isSignedIn: false)

        // When
        sut.send(.viewAppeared)

        // Then
        XCTAssertEqual(sut.state, .signedOut)
        XCTAssertTrue(repository.recordedCalls.isEmpty)
    }

    func test_viewAppeared_tokenRefused_showsSignedOut() async {
        // Given
        repository.willFailListSessions(with: .unauthenticated)
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state == .signedOut }
    }

    func test_viewAppeared_serverFails_showsTheLocalizedFailure_andRetryLoadsAgain() async {
        // Given
        repository.willFailListSessions(with: .unavailable)
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .failed(KagentError.unavailable.localizedDescription) }

        // When
        repository.willList(sessions: [session("back", updatedAt: nil)])
        sut.send(.retryTapped)

        // Then: the failure gives way to the spinner, then to the list.
        XCTAssertEqual(sut.state, .loading)
        await waitUntil { sut.state != .loading }
        XCTAssertEqual(loadedIDs(sut), ["back"])
    }

    // MARK: - Coming back to the list

    func test_viewAppearedAgain_refreshesOverTheListOnScreen_andListsTheChatStartedMeanwhile() async {
        // Given: the list is on screen, then a chat opened from it creates a session.
        let first = session("first", updatedAt: Date(timeIntervalSince1970: 1_797_300_000))
        repository.willList(sessions: [first])
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.state == .loaded([first]) }
        let started = session("started", updatedAt: Date(timeIntervalSince1970: 1_797_363_424))
        repository.willList(sessions: [first, started])

        // When: the chat is closed and the list appears again.
        sut.send(.viewAppeared)

        // Then: the list stays while it is read again, and then shows the new chat first.
        XCTAssertTrue(sut.isRefreshing)
        XCTAssertEqual(sut.state, .loaded([first]))
        await waitUntil { !sut.isRefreshing }
        XCTAssertEqual(loadedIDs(sut), ["started", "first"])
        // What is running is read with the list each time, so the rows can mark it.
        XCTAssertEqual(repository.recordedCalls, ["listSessions", "activeSessions", "listSessions", "activeSessions"])
    }

    func test_refresh_returnsOnceTheLoadSettled() async {
        // Given
        repository.willList(sessions: [session("a", updatedAt: nil)])
        let sut = makeSUT()

        // When
        await sut.refresh()

        // Then
        XCTAssertEqual(loadedIDs(sut), ["a"])
        XCTAssertFalse(sut.isRefreshing)
    }

    // MARK: - Lifecycle

    func test_viewAppeared_sessionsKeepTheirLifecycleSoRowsCanBadgeThem() async {
        // Given: one failed session with a reason and one suspended with a resume in progress.
        let failed = KagentSessionSummary(
            id: "failed", agentID: agent.id, name: "failed", state: .failed, operation: .revert,
            updatedAt: nil, failureMessage: "the runtime exited with code 137"
        )
        let suspended = KagentSessionSummary(
            id: "suspended", agentID: agent.id, name: "suspended", state: .suspended, operation: .resume,
            updatedAt: nil, failureMessage: nil
        )
        repository.willList(sessions: [failed, suspended])
        let sut = makeSUT()

        // When
        sut.send(.viewAppeared)

        // Then
        await waitUntil { sut.state != .loading }
        guard case .loaded(let sessions) = sut.state else { return XCTFail("Expected the list to load") }
        XCTAssertEqual(sessions.first(where: { $0.id == "failed" })?.lifecycleBadge, String(localized: "Restoring"))
        XCTAssertEqual(
            sessions.first(where: { $0.id == "failed" })?.displayFailureMessage,
            "the runtime exited with code 137"
        )
        XCTAssertEqual(
            sessions.first(where: { $0.id == "suspended" })?.lifecycleBadge, String(localized: "Resuming")
        )
    }

    // MARK: - Deleting

    func test_deleteRequested_deletesTheSessionOnTheServer_andItsRowLeavesTheList() async {
        // Given
        repository.willList(sessions: [session("gone", updatedAt: nil), session("kept", updatedAt: nil)])
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "gone", state: .working, taskIDs: ["task-1"])],
            for: agent.id
        )
        let sut = makeSUT()
        await sut.refresh()
        XCTAssertEqual(sut.activity(sessionID: "gone")?.state, .working)

        // When
        sut.send(.deleteRequested(sessionID: "gone"))
        XCTAssertTrue(sut.isDeleting(sessionID: "gone"))

        // Then: the row and what ran in it leave once the server agrees.
        await waitUntil { !sut.isDeleting(sessionID: "gone") }
        XCTAssertEqual(repository.recordedDeletedSessionIDs, ["gone"])
        XCTAssertEqual(loadedIDs(sut), ["kept"])
        XCTAssertNil(sut.activity(sessionID: "gone"))
        XCTAssertNil(sut.actionFailure)
    }

    func test_deleteRequested_lastSession_showsEmpty() async {
        // Given
        repository.willList(sessions: [session("only", updatedAt: nil)])
        let sut = makeSUT()
        await sut.refresh()

        // When
        sut.send(.deleteRequested(sessionID: "only"))
        await waitUntil { sut.state == .empty }

        // Then
        XCTAssertTrue(sut.sections.isEmpty)
    }

    func test_deleteRequested_serverRefuses_keepsTheRowAndReportsTheFailure() async {
        // Given
        repository.willList(sessions: [session("kept", updatedAt: nil)])
        repository.willFailDeleteSession(with: .permissionDenied)
        let sut = makeSUT()
        await sut.refresh()

        // When
        sut.send(.deleteRequested(sessionID: "kept"))

        // Then: the chat is still on the server, so it is still listed, and the refusal is shown.
        await waitUntil { sut.actionFailure != nil }
        XCTAssertEqual(sut.actionFailure, .delete(KagentError.permissionDenied.localizedDescription))
        XCTAssertEqual(loadedIDs(sut), ["kept"])
        sut.actionFailure = nil
        XCTAssertNil(sut.actionFailure)
    }

    func test_deleteRequested_sessionAlreadyGoneOnTheServer_isNotAFailure() async {
        // Given
        repository.willList(sessions: [session("kept", updatedAt: nil)])
        repository.willFailDeleteSession(with: .notFound)
        let sut = makeSUT()
        await sut.refresh()

        // When
        sut.send(.deleteRequested(sessionID: "kept"))
        await waitUntil { sut.state == .empty }

        // Then
        XCTAssertNil(sut.actionFailure)
    }

    func test_deleteRequested_sessionNotListed_asksNothing() {
        // Given
        repository.willList(sessions: [session("kept", updatedAt: nil)])
        let sut = makeSUT()
        sut.send(.viewAppeared)

        // When: nothing is on screen yet
        sut.send(.deleteRequested(sessionID: "kept"))

        // Then
        XCTAssertEqual(repository.recordedDeletedSessionIDs, [])
    }

    // MARK: - Stopping

    func test_stopRequested_cancelsEveryTurnTheSessionHolds_andReadsAgainWhatIsRunning() async {
        // Given: the server says the chat holds a running turn and one parked on a question.
        repository.willList(sessions: [session("busy", updatedAt: nil)])
        let unfinished = [
            KagentActiveSession(sessionID: "busy", state: .working, taskIDs: ["task-1", "task-2"])
        ]
        repository.willReport(activeSessions: unfinished, for: agent.id)
        // The server takes its time over the first cancel, so the list reads what runs only afterwards.
        repository.willHoldCancel()
        let sut = makeSUT()
        await sut.refresh()
        XCTAssertEqual(repository.recordedCalls, ["listSessions", "activeSessions"])

        // When
        sut.send(.stopRequested(sessionID: "busy"))
        XCTAssertTrue(sut.isStopping(sessionID: "busy"))
        await waitUntil { repository.recordedCancelledRuns.count == 1 }
        repository.willReport(activeSessions: [], for: agent.id)
        repository.releaseCancel()

        // Then: each task is cancelled, and the row's mark follows what the server says next.
        await waitUntil { !sut.isStopping(sessionID: "busy") }
        // The tasks are cancelled in no particular order.
        XCTAssertEqual(Set(repository.recordedCancelledRuns.map(\.taskID)), ["task-1", "task-2"])
        XCTAssertEqual(Set(repository.recordedCancelledRuns.map(\.sessionID)), ["busy"])
        XCTAssertNil(sut.activity(sessionID: "busy"))
        XCTAssertEqual(loadedIDs(sut), ["busy"])
        XCTAssertNil(sut.actionFailure)
    }

    func test_stopRequested_serverDidNotConfirmTheStop_reportsThatTheRunMayGoOn() async {
        // Given
        repository.willList(sessions: [session("busy", updatedAt: nil)])
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "busy", state: .working, taskIDs: ["task-1"])],
            for: agent.id
        )
        repository.willFailCancel(with: .unavailable)
        let sut = makeSUT()
        await sut.refresh()

        // When
        sut.send(.stopRequested(sessionID: "busy"))
        await waitUntil { sut.actionFailure != nil }

        // Then
        XCTAssertEqual(sut.actionFailure, .stop(String(localized: "The agent may still be running on the server.")))
    }

    func test_stopRequested_turnEndedBeforeTheStop_isNotAFailure() async {
        // Given
        repository.willList(sessions: [session("busy", updatedAt: nil)])
        repository.willReport(
            activeSessions: [KagentActiveSession(sessionID: "busy", state: .inputRequired, taskIDs: ["task-1"])],
            for: agent.id
        )
        repository.willAnswerCancel(with: .completed)
        let sut = makeSUT()
        await sut.refresh()

        // When
        sut.send(.stopRequested(sessionID: "busy"))
        await waitUntil { !sut.isStopping(sessionID: "busy") }

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns.count, 1)
        XCTAssertNil(sut.actionFailure)
    }

    func test_stopRequested_sessionWithNoTaskKnown_cancelsNothing() {
        // Given
        repository.willList(sessions: [session("idle", updatedAt: nil)])
        let sut = makeSUT()
        sut.send(.viewAppeared)
        repository.willReport(activeSessions: [], for: agent.id)
        sut.send(.refreshTapped)

        // When
        sut.send(.stopRequested(sessionID: "idle"))

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns, [])
    }

    // MARK: - Private

    private func makeSUT(isSignedIn: Bool = true) -> KagentAgentSessionsViewModel {
        KagentAgentSessionsViewModel(agent: agent, repository: repository, isSignedIn: { isSignedIn })
    }

    private func session(_ id: String, updatedAt: Date?) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: agent.id, name: id, state: .ready, updatedAt: updatedAt, failureMessage: nil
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
