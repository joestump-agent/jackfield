//
//  ConversationSectionTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 01/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConversationSectionTests: XCTestCase {
    // MARK: - Tests — group pinned

    func test_group_pinnedConversationAppearsInPinnedSection() {
        // Given
        let pinned = Conversation(modelId: "gpt-4", isPinned: true)
        let unpinned = Conversation(modelId: "gpt-4", isPinned: false)

        // When
        let sections = ConversationSection.group([pinned, unpinned])

        // Then
        let pinnedSection = sections.first(where: { $0.period == .pinned })
        XCTAssertNotNil(pinnedSection)
        XCTAssertEqual(pinnedSection?.conversations.count, 1)
        XCTAssertEqual(pinnedSection?.conversations.first?.id, pinned.id)
    }

    func test_group_noPinnedConversations_noPinnedSection() {
        // Given
        let conversations = [
            Conversation(modelId: "gpt-4", isPinned: false),
            Conversation(modelId: "llama3", isPinned: false)
        ]

        // When
        let sections = ConversationSection.group(conversations)

        // Then
        let pinnedSection = sections.first(where: { $0.period == .pinned })
        XCTAssertNil(pinnedSection)
    }

    func test_group_pinnedSectionIsFirst() {
        // Given
        let pinned = Conversation(modelId: "gpt-4", isPinned: true)

        // When
        let sections = ConversationSection.group([pinned])

        // Then
        XCTAssertEqual(sections.first?.period, .pinned)
    }

    func test_group_pinnedConversationNotInOtherSections() {
        // Given
        let pinned = Conversation(modelId: "gpt-4", isPinned: true)

        // When
        let sections = ConversationSection.group([pinned])

        // Then
        let nonPinnedSections = sections.filter { $0.period != .pinned }
        XCTAssertTrue(nonPinnedSections.allSatisfy { section in
            !section.conversations.contains(where: { $0.id == pinned.id })
        })
    }

    // MARK: - Tests — group by date

    func test_group_emptyInput_returnsEmptySections() {
        XCTAssertTrue(ConversationSection.group([]).isEmpty)
    }

    func test_group_todayConversationAppearsInTodaySection() {
        // Given
        let conversation = Conversation(modelId: "gpt-4", updatedAt: Date())

        // When
        let sections = ConversationSection.group([conversation])

        // Then
        let todaySection = sections.first(where: { $0.period == .today })
        XCTAssertNotNil(todaySection)
        XCTAssertEqual(todaySection?.conversations.first?.id, conversation.id)
    }

    // MARK: - Tests — period

    func test_period_countsDaysFromTheGivenNow() throws {
        // Given: noon on a Tuesday, in a fixed calendar.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12)))
        func date(day: Int, hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
        }

        // When / Then
        XCTAssertEqual(
            ConversationSection.period(for: try date(day: 15, hour: 0), now: now, calendar: calendar), .today
        )
        XCTAssertEqual(
            ConversationSection.period(for: try date(day: 14, hour: 23), now: now, calendar: calendar), .yesterday
        )
        XCTAssertEqual(
            ConversationSection.period(for: try date(day: 9, hour: 13), now: now, calendar: calendar), .thisWeek
        )
        XCTAssertEqual(
            ConversationSection.period(for: try date(day: 8, hour: 11), now: now, calendar: calendar), .earlier
        )
    }
}
