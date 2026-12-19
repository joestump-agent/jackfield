//
//  KagentAgentActivityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// What a chat-list row shows beside an agent for the sessions it has not finished.
@MainActor
final class KagentAgentActivityTests: XCTestCase {
    // MARK: - Tests

    func test_init_noSessions_isIdle() {
        // When
        let activity = KagentAgentActivity(sessions: [])

        // Then
        XCTAssertTrue(activity.isIdle)
        XCTAssertEqual(activity.count, 0)
    }

    func test_init_oneRunningSession_showsRunningWithoutACount() {
        // When
        let activity = KagentAgentActivity(sessions: [KagentActiveSession(sessionID: "s-1", state: .working)])

        // Then
        XCTAssertFalse(activity.isIdle)
        XCTAssertFalse(activity.isWaiting)
        XCTAssertEqual(activity.runningCount, 1)
        XCTAssertEqual(activity.label, String(localized: "running"))
    }

    func test_init_severalRunningSessions_countsThem() {
        // Given: a submitted task is a run that has not started yet.
        let activity = KagentAgentActivity(sessions: [
            KagentActiveSession(sessionID: "s-1", state: .working),
            KagentActiveSession(sessionID: "s-2", state: .submitted),
            KagentActiveSession(sessionID: "s-3", state: .working)
        ])

        // Then
        XCTAssertEqual(activity.runningCount, 3)
        XCTAssertEqual(activity.label, String(localized: "3 running"))
        XCTAssertEqual(activity.count, 3)
    }

    func test_init_aSessionWaitingWithOthersRunning_showsWaitingFirst() {
        // Given
        let activity = KagentAgentActivity(sessions: [
            KagentActiveSession(sessionID: "s-1", state: .inputRequired),
            KagentActiveSession(sessionID: "s-2", state: .working),
            KagentActiveSession(sessionID: "s-3", state: .working)
        ])

        // Then: the waiting mark takes priority, and the badge counts both.
        XCTAssertTrue(activity.isWaiting)
        XCTAssertEqual(activity.waitingCount, 1)
        XCTAssertEqual(activity.runningCount, 2)
        XCTAssertEqual(activity.label, String(localized: "waiting for you"))
        XCTAssertEqual(activity.count, 3)
    }
}
