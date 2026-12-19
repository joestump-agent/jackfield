//
//  KagentAgentRowTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// What VoiceOver reads for a row of the Agents tab, where the state of an agent's sessions is part
/// of the row's label.
@MainActor
final class KagentAgentRowTests: XCTestCase {
    // MARK: - Tests

    func test_accessibilityLabel_anIdleAgent_readsItsNameAndDetail() {
        // Given
        let agent = KagentAgentSummary(
            id: "default/reviewer", namespace: "default", name: "Reviewer", description: "Reviews pull requests."
        )

        // When
        let label = KagentAgentRow.accessibilityLabel(
            agent: agent, showsNamespace: true, activity: KagentAgentActivity(sessions: [])
        )

        // Then
        XCTAssertEqual(label, "Reviewer, default · Reviews pull requests.")
    }

    func test_accessibilityLabel_aRunningAgent_namesTheRun() {
        // Given
        let agent = KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer")
        let activity = KagentAgentActivity(sessions: [KagentActiveSession(sessionID: "s-1", state: .working)])

        // When
        let label = KagentAgentRow.accessibilityLabel(agent: agent, showsNamespace: false, activity: activity)

        // Then
        XCTAssertEqual(label, "Reviewer, running")
    }

    func test_accessibilityLabel_anAgentWithSeveralRuns_countsThem() {
        // Given
        let agent = KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer")
        let activity = KagentAgentActivity(sessions: [
            KagentActiveSession(sessionID: "s-1", state: .working),
            KagentActiveSession(sessionID: "s-2", state: .working)
        ])

        // When
        let label = KagentAgentRow.accessibilityLabel(agent: agent, showsNamespace: false, activity: activity)

        // Then
        XCTAssertEqual(label, "Reviewer, 2 running")
    }

    func test_accessibilityLabel_anAgentWaitingWithRunsGoing_readsAsWaiting() {
        // Given
        let agent = KagentAgentSummary(
            id: "default/reviewer", namespace: "default", name: "Reviewer", description: "Reviews pull requests."
        )
        let activity = KagentAgentActivity(sessions: [
            KagentActiveSession(sessionID: "s-1", state: .inputRequired),
            KagentActiveSession(sessionID: "s-2", state: .working)
        ])

        // When
        let label = KagentAgentRow.accessibilityLabel(agent: agent, showsNamespace: false, activity: activity)

        // Then: waiting comes right after the name, before the description.
        XCTAssertEqual(label, "Reviewer, waiting for you, Reviews pull requests.")
    }
}
