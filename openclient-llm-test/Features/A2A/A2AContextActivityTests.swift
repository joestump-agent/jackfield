//
//  A2AContextActivityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// Deriving the running and waiting marks per A2A context from its tasks' states: two contexts of
/// one agent each read as running or waiting on their own, a waiting task outranks a queued one,
/// and a settled context reads as no activity.
final class A2AContextActivityTests: XCTestCase {
    // MARK: - Helpers

    private func task(id: String, context: String, state: A2ATaskState) -> A2ATask {
        A2ATask(
            id: id, contextID: context,
            status: A2ATaskStatus(state: state, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
    }

    // MARK: - One context

    func test_derive_oneContextWorking_isRunning() {
        // Given
        let tasks = [task(id: "t1", context: "c1", state: .working)]

        // When
        let activity = A2AContextActivity.derive(contextID: "c1", from: tasks)

        // Then
        XCTAssertEqual(activity?.kind, .running)
        XCTAssertEqual(activity?.taskIDs, ["t1"])
        XCTAssertTrue(activity?.isRunning == true)
    }

    func test_derive_oneContextInputRequired_isWaiting() {
        // Given
        let tasks = [task(id: "t1", context: "c1", state: .inputRequired)]

        // When
        let activity = A2AContextActivity.derive(contextID: "c1", from: tasks)

        // Then
        XCTAssertEqual(activity?.kind, .waiting)
        XCTAssertTrue(activity?.isWaitingForUser == true)
    }

    func test_derive_aWaitingTaskOutranksAQueuedOne() {
        // Given: one task parked on a question, another queued behind it.
        let tasks = [
            task(id: "t1", context: "c1", state: .working),
            task(id: "t2", context: "c1", state: .inputRequired)
        ]

        // When
        let activity = A2AContextActivity.derive(contextID: "c1", from: tasks)

        // Then: the mark the row shows is the waiting one, because the agent wants the user.
        XCTAssertEqual(activity?.kind, .waiting)
        XCTAssertEqual(activity?.taskIDs, ["t1", "t2"])
    }

    func test_derive_aSettledContext_isNil() {
        // Given: a task that completed, and one that was cancelled.
        let tasks = [
            task(id: "t1", context: "c1", state: .completed),
            task(id: "t2", context: "c1", state: .canceled)
        ]

        // When
        let activity = A2AContextActivity.derive(contextID: "c1", from: tasks)

        // Then
        XCTAssertNil(activity)
    }

    func test_derive_anUnspecifiedTask_claimsNothing() {
        // Given: a task the protocol left unspecified, which reads as neither running nor waiting.
        let tasks = [task(id: "t1", context: "c1", state: .unspecified)]

        // When
        let activity = A2AContextActivity.derive(contextID: "c1", from: tasks)

        // Then
        XCTAssertNil(activity)
    }

    func test_derive_anUnspecifiedTaskAlongsideAWorkingOne_isRunningAndCarriesBoth() {
        // Given
        let tasks = [
            task(id: "t1", context: "c1", state: .working),
            task(id: "t2", context: "c1", state: .unspecified)
        ]

        // When
        let activity = A2AContextActivity.derive(contextID: "c1", from: tasks)

        // Then
        XCTAssertEqual(activity?.kind, .running)
        XCTAssertEqual(activity?.taskIDs, ["t1", "t2"])
    }

    // MARK: - Many contexts

    func test_derive_manyTasks_groupsEachContextOnItsOwn() {
        // Given: two contexts of one agent, one working and one waiting, and a settled one.
        let tasks = [
            task(id: "t1", context: "c1", state: .working),
            task(id: "t2", context: "c2", state: .inputRequired),
            task(id: "t3", context: "c3", state: .completed)
        ]

        // When
        let activity = A2AContextActivity.derive(from: tasks)

        // Then: each running context has its own mark, and the settled one has none.
        XCTAssertEqual(activity["c1"]?.kind, .running)
        XCTAssertEqual(activity["c2"]?.kind, .waiting)
        XCTAssertNil(activity["c3"])
    }

    func test_derive_tasksWithoutAContext_areIgnored() {
        // Given: a task with no context id.
        let tasks = [task(id: "t1", context: "", state: .working)]

        // When
        let activity = A2AContextActivity.derive(from: tasks)

        // Then
        XCTAssertTrue(activity.isEmpty)
    }
}
