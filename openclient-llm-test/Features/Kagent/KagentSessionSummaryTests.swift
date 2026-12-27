//
//  KagentSessionSummaryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The session as a chat-list row reads it: the lifecycle badge, the notice a session that will
/// not take a message gives, the bounded failure reason, and the running/waiting mark an
/// unfinished task earns.
@MainActor
final class KagentSessionSummaryTests: XCTestCase {
    // MARK: - Tests — Lifecycle badge

    func test_lifecycleBadge_namingTheOperationOrTheState() {
        XCTAssertEqual(
            session(state: .ready, operation: .noOperation).lifecycleBadge, nil,
            "A ready session reads as usable"
        )
        XCTAssertEqual(session(state: .deleting).lifecycleBadge, String(localized: "Deleting"))
        XCTAssertEqual(session(state: .deleted).lifecycleBadge, String(localized: "Deleted"))
        XCTAssertEqual(session(state: .creating).lifecycleBadge, String(localized: "Creating"))
        XCTAssertEqual(session(state: .suspended).lifecycleBadge, String(localized: "Suspended"))
        XCTAssertEqual(session(state: .failed).lifecycleBadge, String(localized: "Failed"))
        // An operation in progress explains the session better than its resting state.
        XCTAssertEqual(session(state: .ready, operation: .delete).lifecycleBadge, String(localized: "Deleting"))
        XCTAssertEqual(session(state: .ready, operation: .resume).lifecycleBadge, String(localized: "Resuming"))
        XCTAssertEqual(session(state: .ready, operation: .revert).lifecycleBadge, String(localized: "Restoring"))
    }

    // MARK: - Tests — Refusing messages

    func test_refusesMessages_forAFailedOrGoingAwaySession() {
        XCTAssertTrue(session(state: .failed).refusesMessages)
        XCTAssertTrue(session(state: .deleting).refusesMessages)
        XCTAssertTrue(session(state: .deleted).refusesMessages)
        // A delete in progress ends the session wherever the state still reads.
        XCTAssertTrue(session(state: .ready, operation: .delete).refusesMessages)
        XCTAssertFalse(session(state: .ready).refusesMessages)
        XCTAssertFalse(session(state: .creating).refusesMessages)
        XCTAssertFalse(session(state: .suspended).refusesMessages)
    }

    // MARK: - Tests — Lifecycle notice

    func test_lifecycleNotice_sayingWhyTheSessionWillNotTakeAMessage() throws {
        let failed = session(state: .failed, failureMessage: "the runtime crashed")
        let failedNotice = try XCTUnwrap(failed.lifecycleNotice)
        XCTAssertEqual(failedNotice.text, String(localized: "This chat failed."))
        XCTAssertEqual(failedNotice.symbolName, "exclamationmark.triangle")
        XCTAssertEqual(failedNotice.failureReason, "the runtime crashed")

        let restoring = session(state: .failed, operation: .revert)
        XCTAssertEqual(
            try XCTUnwrap(restoring.lifecycleNotice).text,
            String(localized: "This chat failed. The server is restoring its last snapshot.")
        )

        XCTAssertEqual(session(state: .deleted).lifecycleNotice?.text, String(localized: "This chat has been deleted."))
        XCTAssertEqual(
            session(state: .deleting).lifecycleNotice?.text, String(localized: "This chat is being deleted.")
        )
        XCTAssertNil(session(state: .ready).lifecycleNotice)
    }

    // MARK: - Tests — Failure reason

    func test_displayFailureMessage_isFoldedToABoundedLine() throws {
        XCTAssertEqual(session(state: .failed, failureMessage: "one line").displayFailureMessage, "one line")
        XCTAssertNil(session(state: .ready, failureMessage: "ignored").displayFailureMessage)
        XCTAssertNil(session(state: .failed, failureMessage: nil).displayFailureMessage)

        let long = String(repeating: "x", count: 200)
        let folded = try XCTUnwrap(session(state: .failed, failureMessage: long).displayFailureMessage)
        XCTAssertEqual(folded.count, KagentSessionSummary.failureMessageLimit + 3)
        XCTAssertTrue(folded.hasSuffix("..."))
    }

    // MARK: - Tests — Activity mark

    func test_activityMark_namingTheStateOfAnUnfinishedTask() {
        let running = KagentActiveSession(sessionID: "sess-1", state: .working, taskIDs: ["task-1"])
        let waiting = KagentActiveSession(sessionID: "sess-1", state: .inputRequired)
        let settled = KagentActiveSession(sessionID: "sess-1", state: .completed)

        XCTAssertEqual(session(state: .ready).activityMark(for: running), .running)
        XCTAssertEqual(session(state: .ready).activityMark(for: waiting), .waiting)
        XCTAssertNil(session(state: .ready).activityMark(for: settled))
        XCTAssertNil(session(state: .ready).activityMark(for: nil))
        // The lifecycle badge wins over the mark when the session is going away or has failed.
        XCTAssertNil(session(state: .deleting).activityMark(for: running))
        XCTAssertNil(session(state: .deleted).activityMark(for: running))
        XCTAssertNil(session(state: .ready, operation: .delete).activityMark(for: running))
        XCTAssertNil(session(state: .failed).activityMark(for: waiting))
        // A resting session keeps its mark: what the session is doing now is what the reader wants.
        XCTAssertEqual(session(state: .creating).activityMark(for: running), .running)
        XCTAssertEqual(session(state: .suspended).activityMark(for: waiting), .waiting)
    }

    func test_activityMarkLabel_isTheWordsTheRowShows() {
        XCTAssertEqual(KagentSessionActivityMark.running.label, String(localized: "Running"))
        XCTAssertEqual(KagentSessionActivityMark.waiting.label, String(localized: "Waiting for you"))
    }

    // MARK: - Helpers

    private func session(
        state: KagentSessionState,
        operation: KagentSessionOperation = .noOperation,
        failureMessage: String? = nil
    ) -> KagentSessionSummary {
        KagentSessionSummary(
            id: "sess-1", agentID: "kagent/coder", name: "Coder", state: state,
            operation: operation, updatedAt: nil, failureMessage: failureMessage
        )
    }
}