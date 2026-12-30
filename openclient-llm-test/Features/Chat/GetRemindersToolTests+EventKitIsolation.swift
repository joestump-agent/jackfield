//
//  GetRemindersToolTests+EventKitIsolation.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import EventKit
import XCTest
@testable import openclient_llm

extension GetRemindersToolTests {
    // MARK: - Tests - EventKit completion isolation

    func test_snapshot_offMainActor_returnsFieldsWithoutTrapping() async {
        // When: EventKit delivers its completion on a background queue, away from the main actor
        let snapshot = await Task.detached { () -> ReminderSnapshot in
            let reminder = EKReminder(eventStore: EKEventStore())
            reminder.title = "Ship the report"
            reminder.notes = "By Friday"
            return AppleRemindersProvider.snapshot(of: reminder)
        }.value

        // Then
        XCTAssertEqual(snapshot.title, "Ship the report")
        XCTAssertEqual(snapshot.listName, "")
        XCTAssertNil(snapshot.dueDateComponents)
        XCTAssertEqual(snapshot.notes, "By Friday")
    }
}
