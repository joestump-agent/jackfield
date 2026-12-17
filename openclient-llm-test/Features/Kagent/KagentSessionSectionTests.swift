//
//  KagentSessionSectionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// The day sections and dates of an agent's chat list.
@MainActor
final class KagentSessionSectionTests: XCTestCase {
    // MARK: - Properties

    private var calendar = Calendar(identifier: .gregorian)
    private var now = Date()

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        now = try date(day: 15, hour: 12)
    }

    // MARK: - Tests

    func test_group_putsEachSessionUnderItsDay_inTheChatsOrder_keepingTheOrderGiven() throws {
        // Given: sessions newest first, with one the server did not date.
        let sessions = [
            try session("today-late", day: 15, hour: 11),
            try session("today-early", day: 15, hour: 1),
            try session("yesterday", day: 14, hour: 20),
            try session("this-week", day: 11, hour: 9),
            try session("earlier", day: 1, hour: 9),
            session("undated", updatedAt: nil)
        ]

        // When
        let sections = KagentSessionSection.group(sessions, now: now, calendar: calendar)

        // Then
        XCTAssertEqual(sections.map(\.period), [.today, .yesterday, .thisWeek, .earlier])
        XCTAssertEqual(sections.map { $0.sessions.map(\.id) }, [
            ["today-late", "today-early"], ["yesterday"], ["this-week"], ["earlier", "undated"]
        ])
    }

    func test_group_leavesOutEmptyDays() throws {
        // When
        let sections = KagentSessionSection.group([try session("old", day: 1, hour: 9)], now: now, calendar: calendar)

        // Then
        XCTAssertEqual(sections.map(\.period), [.earlier])
        XCTAssertTrue(KagentSessionSection.group([], now: now, calendar: calendar).isEmpty)
    }

    func test_dateLabel_yesterday_readsYesterday_likeTheChatsHistory() throws {
        // When
        let label = KagentSessionRow.dateLabel(for: try date(day: 14, hour: 20), now: now, calendar: calendar)

        // Then
        XCTAssertEqual(label, String(localized: "Yesterday"))
    }

    // MARK: - Private

    private func date(day: Int, hour: Int) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
    }

    private func session(_ id: String, day: Int, hour: Int) throws -> KagentSessionSummary {
        session(id, updatedAt: try date(day: day, hour: hour))
    }

    private func session(_ id: String, updatedAt: Date?) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: "kagent/coder", name: id, state: .ready, updatedAt: updatedAt, failureMessage: nil
        )
    }
}
