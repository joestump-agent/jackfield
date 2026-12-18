//
//  KagentSessionActivityMarkTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// Which mark a chat-list row draws for a session that holds an unfinished task, and how that
/// mark and the session's lifecycle badge give way to each other.
@MainActor
final class KagentSessionActivityMarkTests: XCTestCase {
    // MARK: - Marks

    func test_activityMark_noUnfinishedTask_isNil() {
        // Given / When / Then
        XCTAssertNil(session("s", state: .ready).activityMark(for: nil))
    }

    func test_activityMark_taskRunning_isRunning() {
        // Given
        for state in [KagentTurnState.submitted, .working] {
            // When / Then
            XCTAssertEqual(
                session("s", state: .ready).activityMark(for: KagentActiveSession(sessionID: "s", state: state)),
                .running
            )
        }
    }

    func test_activityMark_taskWaitingForTheUser_isWaiting() {
        // Given / When / Then
        XCTAssertEqual(
            session("s", state: .ready).activityMark(for: KagentActiveSession(sessionID: "s", state: .inputRequired)),
            .waiting
        )
    }

    func test_activityMark_taskInAnyOtherState_showsNothing() {
        // Given: every state that is neither running nor waiting for the user, however the list got it.
        let finished: [KagentTurnState] = [.completed, .failed, .cancelled, .rejected, .interrupted, .unknown]

        // When / Then
        for state in finished {
            XCTAssertNil(
                session("s", state: .ready).activityMark(for: KagentActiveSession(sessionID: "s", state: state)),
                "A task \(state) should show no mark"
            )
        }
    }

    // MARK: - Lifecycle badge

    func test_activityMark_sessionFailedOrGoingAway_keepsItsLifecycleBadgeOverEitherMark() {
        // Given
        let gone = [
            session("failed", state: .failed),
            session("restoring", state: .failed, operation: .revert),
            session("deleting", state: .deleting, operation: .delete),
            session("deleting-while-ready", state: .ready, operation: .delete),
            session("deleted", state: .deleted)
        ]

        // When / Then
        for summary in gone {
            for task in [KagentTurnState.working, .inputRequired] {
                let mark = summary.activityMark(for: KagentActiveSession(sessionID: summary.id, state: task))
                XCTAssertNil(mark, "\(summary.id) should keep its badge for a task \(task)")
                XCTAssertNotNil(summary.lifecycleBadge, "\(summary.id) should have a badge to keep")
            }
        }
    }

    func test_activityMark_sessionWithAnyOtherBadge_showsTheMarkInsteadOfTheBadge() {
        // Given
        let living = [
            session("creating", state: .creating, operation: .create),
            session("suspending", state: .suspended, operation: .suspend),
            session("resuming", state: .suspended, operation: .resume)
        ]

        // When / Then
        for summary in living {
            for task in [KagentTurnState.working, .inputRequired] {
                XCTAssertNotNil(
                    summary.activityMark(for: KagentActiveSession(sessionID: summary.id, state: task)),
                    "\(summary.id) should be marked for a task \(task)"
                )
            }
        }
    }

    // MARK: - Private

    private func session(_ id: String, state: KagentSessionState, operation: KagentSessionOperation = .noOperation)
        -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: "kagent/coder", name: id, state: state, operation: operation, updatedAt: nil,
            failureMessage: nil
        )
    }
}
