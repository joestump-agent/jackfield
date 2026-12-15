//
//  ScheduledTaskTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class ScheduledTaskTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: components) ?? .distantPast
    }

    // MARK: - CronExpression

    func test_nextFireDate_everyFifteenMinutes_advancesToNextSlot() throws {
        let cron = try CronExpression("*/15 * * * *")

        XCTAssertEqual(
            cron.nextFireDate(after: date(2026, 12, 14, 9, 7), calendar: calendar), date(2026, 12, 14, 9, 15)
        )
        XCTAssertEqual(
            cron.nextFireDate(after: date(2026, 12, 14, 9, 15), calendar: calendar), date(2026, 12, 14, 9, 30)
        )
    }

    func test_nextFireDate_weekdayRange_skipsWeekend() throws {
        let cron = try CronExpression("30 9 * * 1-5")

        let friday = try XCTUnwrap(cron.nextFireDate(after: date(2026, 12, 11, 10), calendar: calendar))
        let afterFriday = try XCTUnwrap(cron.nextFireDate(after: friday, calendar: calendar))
        XCTAssertEqual(friday, date(2026, 12, 14, 9, 30))
        XCTAssertEqual(afterFriday, date(2026, 12, 15, 9, 30))
    }

    func test_nextFireDate_listsAndSteps_matchAllMembers() throws {
        let cron = try CronExpression("0 8,18 1 * 0")

        XCTAssertEqual(cron.nextFireDate(after: date(2026, 12, 31, 12), calendar: calendar), date(2027, 1, 1, 8))
        XCTAssertEqual(cron.nextFireDate(after: date(2027, 1, 1, 8), calendar: calendar), date(2027, 1, 1, 18))
    }

    func test_nextFireDate_sundayAsSeven_isAccepted() throws {
        let cron = try CronExpression("0 12 * * 7")

        XCTAssertEqual(cron.nextFireDate(after: date(2026, 12, 14, 12), calendar: calendar), date(2026, 12, 20, 12))
    }

    func test_nextFireDate_onlyDayOfMonthAndDayOfWeekRestricted_usesEither() throws {
        let cron = try CronExpression("0 12 1 * 1")

        XCTAssertEqual(cron.nextFireDate(after: date(2026, 12, 1, 12), calendar: calendar), date(2026, 12, 7, 12))
    }

    func test_init_daylightSavingHour_isSkipped() throws {
        let cron = try CronExpression("30 2 * * *")

        let fire = try XCTUnwrap(cron.nextFireDate(after: date(2027, 3, 13, 3), calendar: calendar))
        XCTAssertEqual(fire, date(2027, 3, 15, 2, 30))
    }

    func test_init_invalidExpressions_throws() {
        for expression in ["", "* * * *", "60 * * * *", "* 24 * * *", "* * 0 * *", "* * * 13 *", "* * * * 8",
                           "5-1 * * * *", "a * * * *", "*/0 * * * *", "* * * * */", "-5 * * * *", "1-x * * * *",
                           "1-2-3 * * * *", "+5 * * * *", "1, * * * *"] {
            XCTAssertThrowsError(try CronExpression(expression), expression)
        }
    }

    func test_nextFireDate_stepFromStarInDayField_staysUnrestricted() throws {
        // "*/2" in day-of-month is unrestricted, so day-of-week alone decides: Mondays only.
        let cron = try CronExpression("0 9 */2 * 1")

        XCTAssertEqual(cron.nextFireDate(after: date(2026, 12, 14, 10), calendar: calendar), date(2026, 12, 21, 9))
    }

    func test_nextFireDate_yearlySchedule_findsNextYear() throws {
        let cron = try CronExpression("15 6 29 2 *")

        XCTAssertEqual(cron.nextFireDate(after: date(2026, 12, 14), calendar: calendar), date(2028, 2, 29, 6, 15))
    }

    func test_nextFireDate_fallBackHour_firesOnceAtTheFirstOccurrence() throws {
        let cron = try CronExpression("30 1 * * *")

        let fire = try XCTUnwrap(cron.nextFireDate(after: date(2026, 11, 1, 0), calendar: calendar))
        XCTAssertEqual(fire, date(2026, 11, 1, 1, 30))
        XCTAssertEqual(cron.nextFireDate(after: fire, calendar: calendar), date(2026, 11, 2, 1, 30))
    }

    func test_nextFireDate_unreachableSchedule_returnsNil() throws {
        let cron = try CronExpression("0 0 30 2 *")

        XCTAssertNil(cron.nextFireDate(after: date(2026, 12, 14), calendar: calendar))
    }

    // MARK: - ScheduledTask.nextRunDate

    func test_nextRunDate_oneShot_beforeFireAt_waitsForIt() {
        let task = ScheduledTask(prompt: "Hi", schedule: .oneShot(fireAt: date(2026, 12, 25, 9)))

        XCTAssertEqual(task.nextRunDate(at: date(2026, 12, 20), calendar: calendar), date(2026, 12, 25, 9))
    }

    func test_nextRunDate_oneShot_missedWhileAway_runsNow() {
        let task = ScheduledTask(prompt: "Hi", schedule: .oneShot(fireAt: date(2026, 12, 10, 9)))
        let now = date(2026, 12, 14, 11)

        XCTAssertEqual(task.nextRunDate(at: now, calendar: calendar), now)
    }

    func test_nextRunDate_oneShot_afterRun_neverFiresAgain() {
        let task = ScheduledTask(
            prompt: "Hi", schedule: .oneShot(fireAt: date(2026, 12, 10, 9)), lastRunDate: date(2026, 12, 10, 9)
        )

        XCTAssertNil(task.nextRunDate(at: date(2026, 12, 14), calendar: calendar))
    }

    func test_nextRunDate_recurring_missedSeveralSlots_catchesUpOnceThenResumesGrid() throws {
        let task = ScheduledTask(
            prompt: "Hi", schedule: .cron(expression: "0 * * * *"), createdAt: date(2026, 12, 13),
            lastRunDate: date(2026, 12, 13, 6)
        )
        let now = date(2026, 12, 14, 11, 20)

        XCTAssertEqual(task.nextRunDate(at: now, calendar: calendar), now)
        XCTAssertTrue(task.isDue(at: now, calendar: calendar))
        let afterRun = ScheduledTask(
            id: task.id, prompt: "Hi", schedule: task.schedule, createdAt: task.createdAt, lastRunDate: now
        )
        let nextTick = now.addingTimeInterval(15)
        XCTAssertEqual(afterRun.nextRunDate(at: nextTick, calendar: calendar), date(2026, 12, 14, 12))
        XCTAssertFalse(afterRun.isDue(at: nextTick, calendar: calendar))
        XCTAssertTrue(afterRun.isDue(at: date(2026, 12, 14, 12), calendar: calendar))
    }

    func test_nextRunDate_recurring_neverRun_waitsForFirstSlotAfterCreation() {
        let task = ScheduledTask(
            prompt: "Hi", schedule: .cron(expression: "0 9 * * *"), createdAt: date(2026, 12, 14, 10)
        )
        let now = date(2026, 12, 14, 10, 1)

        XCTAssertEqual(task.nextRunDate(at: now, calendar: calendar), date(2026, 12, 15, 9))
        XCTAssertFalse(task.isDue(at: now, calendar: calendar))
    }

    // MARK: - ScheduledTask.isDue

    func test_isDue_oneShot_onlyFromFireAtUntilItRuns() {
        let fireAt = date(2026, 12, 25, 9)
        let task = ScheduledTask(prompt: "Hi", schedule: .oneShot(fireAt: fireAt))
        var ran = task
        ran.lastRunDate = fireAt

        XCTAssertFalse(task.isDue(at: fireAt.addingTimeInterval(-1), calendar: calendar))
        XCTAssertTrue(task.isDue(at: fireAt, calendar: calendar))
        XCTAssertTrue(task.isDue(at: fireAt.addingTimeInterval(86_400), calendar: calendar))
        XCTAssertFalse(ran.isDue(at: fireAt.addingTimeInterval(86_400), calendar: calendar))
    }

    func test_nextRunDate_invalidCronExpression_returnsNil() {
        let task = ScheduledTask(prompt: "Hi", schedule: .cron(expression: "nope"))

        XCTAssertNil(task.nextRunDate(at: date(2026, 12, 14), calendar: calendar))
    }

    // MARK: - Codable

    func test_codable_roundTrip_preservesScheduleVariants() throws {
        let tasks = [
            ScheduledTask(prompt: "Once", conversationID: UUID(), schedule: .oneShot(fireAt: date(2026, 12, 25, 9))),
            ScheduledTask(prompt: "Daily", schedule: .cron(expression: "0 9 * * *"), lastRunDate: date(2026, 12, 24))
        ]

        let decoded = try JSONDecoder().decode([ScheduledTask].self, from: JSONEncoder().encode(tasks))

        XCTAssertEqual(decoded, tasks)
    }
}
