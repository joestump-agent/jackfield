//
//  KagentSessionSummaryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// How a session summary maps its lifecycle for the chat list and the chat.
@MainActor
final class KagentSessionSummaryTests: XCTestCase {
    // MARK: - Chat-list badge

    func test_lifecycleBadge_readyIdleSession_hasNone() {
        // Given
        let session = summary(state: .ready)

        // Then
        XCTAssertNil(session.lifecycleBadge)
    }

    func test_lifecycleBadge_statesThatAreNotReady_nameThemselves() {
        // Given / When / Then
        XCTAssertEqual(summary(state: .creating).lifecycleBadge, String(localized: "Creating"))
        XCTAssertEqual(summary(state: .suspended).lifecycleBadge, String(localized: "Suspended"))
        XCTAssertEqual(summary(state: .failed).lifecycleBadge, String(localized: "Failed"))
        XCTAssertEqual(summary(state: .deleting).lifecycleBadge, String(localized: "Deleting"))
        XCTAssertEqual(summary(state: .deleted).lifecycleBadge, String(localized: "Deleted"))
        XCTAssertNil(summary(state: .unknown).lifecycleBadge)
    }

    func test_lifecycleBadge_operationInProgress_namesTheOperation() {
        // Given: an operation says more than the resting state, and a ready session with one
        // running is not ready yet.
        XCTAssertEqual(
            summary(state: .suspended, operation: .resume).lifecycleBadge, String(localized: "Resuming")
        )
        XCTAssertEqual(
            summary(state: .ready, operation: .suspend).lifecycleBadge, String(localized: "Suspending")
        )
        XCTAssertEqual(
            summary(state: .failed, operation: .revert).lifecycleBadge, String(localized: "Restoring")
        )
        XCTAssertEqual(
            summary(state: .ready, operation: .delete).lifecycleBadge, String(localized: "Deleting")
        )
    }

    func test_lifecycleBadge_deletingState_outranksTheOperation() {
        // Given: a session the server already marks deleting says Deleting whatever it runs.
        let session = summary(state: .deleting, operation: .revert)

        // Then
        XCTAssertEqual(session.lifecycleBadge, String(localized: "Deleting"))
    }

    func test_lifecycleBadge_unknownOperation_fallsBackToTheState() {
        // Given
        let session = summary(state: .failed, operation: .unknown)

        // Then
        XCTAssertEqual(session.lifecycleBadge, String(localized: "Failed"))
    }

    // MARK: - Refusal and notice

    func test_refusesMessages_failedDeletingAndDeletedSessions_isTrue() {
        // Given / When / Then
        XCTAssertTrue(summary(state: .failed).refusesMessages)
        XCTAssertTrue(summary(state: .deleting).refusesMessages)
        XCTAssertTrue(summary(state: .deleted).refusesMessages)
    }

    func test_refusesMessages_statesTheChatMayStillWorkWith_isFalse() {
        // Given: whether the server wakes a suspended or creating session for a message is not
        // settled, and an unknown state says nothing, so none of them hides the composer.
        // When / Then
        XCTAssertFalse(summary(state: .ready).refusesMessages)
        XCTAssertFalse(summary(state: .creating).refusesMessages)
        XCTAssertFalse(summary(state: .suspended).refusesMessages)
        XCTAssertFalse(summary(state: .unknown).refusesMessages)
        XCTAssertFalse(summary(state: .ready, operation: .resume).refusesMessages)
    }

    func test_refusesMessages_readySessionWithDeleteInProgress_isTrue() {
        // Given: the state has not caught up, but the session is going away.
        let session = summary(state: .ready, operation: .delete)

        // Then
        XCTAssertTrue(session.refusesMessages)
    }

    func test_lifecycleNotice_refusingStates_sayWhatTheyAre() {
        // Given / When / Then
        XCTAssertEqual(
            summary(state: .deleting).lifecycleNotice?.text,
            String(localized: "This chat is being deleted.")
        )
        XCTAssertEqual(
            summary(state: .deleted).lifecycleNotice?.text,
            String(localized: "This chat has been deleted.")
        )
        XCTAssertEqual(summary(state: .failed).lifecycleNotice?.text, String(localized: "This chat failed."))
        XCTAssertEqual(
            summary(state: .failed, operation: .revert).lifecycleNotice?.text,
            String(localized: "This chat failed. The server is restoring its last snapshot.")
        )
    }

    func test_lifecycleNotice_statesThatKeepTheComposer_areNil() {
        // Given / When / Then
        XCTAssertNil(summary(state: .ready).lifecycleNotice)
        XCTAssertNil(summary(state: .creating).lifecycleNotice)
        XCTAssertNil(summary(state: .suspended, operation: .resume).lifecycleNotice)
        XCTAssertNil(summary(state: .unknown).lifecycleNotice)
    }

    func test_lifecycleNotice_failedSession_carriesTheReasonAndOnlyThatCarriesOne() {
        // Given / When
        let failed = summary(state: .failed, failureMessage: "Crashed on boot")

        // Then
        XCTAssertEqual(failed.lifecycleNotice?.failureReason, "Crashed on boot")
        XCTAssertNil(summary(state: .deleting, failureMessage: "Old reason").lifecycleNotice?.failureReason)
    }

    // MARK: - Failure reason

    func test_displayFailureMessage_nonFailedSessions_haveNone() {
        // Given: the app shows the reason only where it still explains a problem.
        let session = summary(state: .suspended, failureMessage: "Crashed on boot")

        // Then
        XCTAssertNil(session.displayFailureMessage)
    }

    func test_displayFailureMessage_shortReason_readsAsGiven() {
        // When
        let shown = summary(state: .failed, failureMessage: "Crashed on boot").displayFailureMessage

        // Then
        XCTAssertEqual(shown, "Crashed on boot")
    }

    func test_displayFailureMessage_overlongReason_isCutWithThreePeriods() {
        // Given
        let reason = String(repeating: "x", count: KagentSessionSummary.failureMessageLimit + 40)

        // When
        let shown = summary(state: .failed, failureMessage: reason).displayFailureMessage

        // Then
        XCTAssertEqual(shown?.count, KagentSessionSummary.failureMessageLimit + 3)
        XCTAssertTrue(shown?.hasSuffix("...") ?? false)
    }

    func test_displayFailureMessage_controlAndBidirectionalCharacters_areFoldedAway() {
        // Given
        let shown = summary(
            state: .failed, failureMessage: "line\u{000A}one \u{202E}hide\u{202C}"
        ).displayFailureMessage

        // Then: one plain line, and no text that can flip the reading order.
        XCTAssertEqual(shown, "line one hide")
    }

    func test_displayFailureMessage_blankReason_isNil() {
        // Given: a reason of nothing but control characters says nothing.
        let shown = summary(state: .failed, failureMessage: " \u{0000}\u{202E} ").displayFailureMessage

        // Then
        XCTAssertNil(shown)
    }

    // MARK: - Private

    private func summary(
        state: KagentSessionState, operation: KagentSessionOperation = .noOperation, failureMessage: String? = nil
    ) -> KagentSessionSummary {
        KagentSessionSummary(
            id: "s-1", agentID: "kagent/coder", name: "Drafting", state: state, operation: operation,
            updatedAt: nil, failureMessage: failureMessage
        )
    }
}
