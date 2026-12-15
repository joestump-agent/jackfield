//
//  CronToolsTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class CronToolsTests: XCTestCase {
    private var store: ScheduledTaskStore!
    private var fileURL: URL!
    private let currentChatID = UUID()
    private let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))

    override func setUp() async throws {
        try await super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CronToolsTests-\(UUID().uuidString).json")
        store = ScheduledTaskStore(fileURL: fileURL)
    }

    override func tearDown() async throws {
        store = nil
        try? FileManager.default.removeItem(at: fileURL)
        try await super.tearDown()
    }

    private var create: CronCreateTool {
        CronCreateTool(store: store, defaultConversationID: currentChatID, now: { [clock] in clock.now })
    }

    private var list: CronListTool {
        CronListTool(store: store, now: { [clock] in clock.now })
    }

    private func arguments(_ object: [String: String]) -> String {
        let data = (try? JSONEncoder().encode(object)) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    private func localDateText(_ date: Date) -> String {
        CronToolFormatting.dateText(date)
    }

    // MARK: - cron_create

    func test_execute_oneShot_savesTaskRunningInTheCurrentChat() async throws {
        let result = try await create.execute(arguments: arguments([
            "prompt": "  Draft the weekly note  ", "fire_at": "2080-01-01T09:00"
        ]))

        let tasks = try await store.tasks()
        let task = try XCTUnwrap(tasks.first)
        XCTAssertEqual(task.prompt, "Draft the weekly note")
        XCTAssertEqual(task.conversationID, currentChatID)
        let fireAt = try XCTUnwrap(CronToolFormatting.fireDate(from: "2080-01-01T09:00"))
        XCTAssertEqual(task.schedule, .oneShot(fireAt: fireAt))
        XCTAssertTrue(result.text.contains(task.id.uuidString))
        XCTAssertTrue(result.text.contains(localDateText(fireAt)))
    }

    func test_execute_cronWithExplicitConversation_savesRecurringTask() async throws {
        let conversationID = UUID()

        _ = try await create.execute(arguments: arguments([
            "prompt": "Morning briefing", "cron": "0 9 * * 1-5", "conversation_id": conversationID.uuidString
        ]))

        let stored = try await store.tasks()
        let task = try XCTUnwrap(stored.first)
        XCTAssertEqual(task.conversationID, conversationID)
        XCTAssertEqual(task.schedule, .cron(expression: "0 9 * * 1-5"))
        XCTAssertNil(task.lastRunDate)
    }

    func test_execute_cronWithoutConversation_startsANewChatPerRun() async throws {
        let result = try await CronCreateTool(store: store, now: { [clock] in clock.now })
            .execute(arguments: arguments(["prompt": "Nightly check", "cron": "0 2 * * *"]))

        let stored = try await store.tasks()
        let task = try XCTUnwrap(stored.first)
        XCTAssertNil(task.conversationID)
        let continuation = String(localized: "The first run starts a new chat; later runs continue it.")
        XCTAssertTrue(result.text.contains(continuation))
    }

    func test_execute_zonedISO8601_acceptsOffsets() async throws {
        _ = try await create.execute(arguments: arguments(["prompt": "Go", "fire_at": "2080-06-01T09:00:00+02:00"]))

        let stored = try await store.tasks()
        let task = try XCTUnwrap(stored.first)
        XCTAssertEqual(
            task.schedule,
            .oneShot(fireAt: try XCTUnwrap(ISO8601DateFormatter().date(from: "2080-06-01T09:00:00+02:00")))
        )
    }

    func test_execute_invalidArguments_throwWithoutSaving() async throws {
        let cases: [[String: String]] = [
            [:],
            ["prompt": " ", "cron": "* * * * *"],
            ["prompt": "Go"],
            ["prompt": "Go", "cron": "0 9 * * *", "fire_at": "2080-01-01T09:00"],
            ["prompt": "Go", "fire_at": "tomorrow"],
            ["prompt": "Go", "cron": "every day"],
            ["prompt": "Go", "cron": "0 0 30 2 *"],
            ["prompt": "Go", "cron": "0 9 * * *", "conversation_id": "not-a-uuid"]
        ]
        for object in cases {
            do {
                _ = try await create.execute(arguments: arguments(object))
                XCTFail("Expected an error for \(object)")
            } catch {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }

        let tasks = try await store.tasks()
        XCTAssertEqual(tasks, [])
    }

    func test_execute_promptTooLong_throws() async {
        let prompt = String(repeating: "a", count: CronToolFormatting.maximumPromptLength + 1)

        let tool = create
        do {
            _ = try await tool.execute(arguments: arguments(["prompt": prompt, "cron": "0 9 * * *"]))
            XCTFail("Expected an error")
        } catch {}
    }

    func test_execute_taskLimitReached_throws() async throws {
        for index in 0..<ScheduledTaskStore.maximumTasks {
            try await store.save(ScheduledTask(prompt: "Task \(index)", schedule: .cron(expression: "0 9 * * *")))
        }

        let tool = create
        do {
            _ = try await tool.execute(arguments: arguments(["prompt": "One more", "cron": "0 9 * * *"]))
            XCTFail("Expected an error")
        } catch {}
        let count = try await store.tasks().count
        XCTAssertEqual(count, ScheduledTaskStore.maximumTasks)
    }

    func test_validateForAuthorization_invalidArguments_rejectsBeforeAsking() {
        XCTAssertThrowsError(try create.validateForAuthorization(arguments: arguments(["prompt": "Go"])))
        XCTAssertNoThrow(try create.validateForAuthorization(
            arguments: arguments(["prompt": "Go", "cron": "0 9 * * *"])
        ))
    }

    // MARK: - cron_list

    func test_list_noTasks_saysSo() async throws {
        let result = try await list.execute(arguments: "{}")

        XCTAssertEqual(result.text, String(localized: "No scheduled tasks."))
    }

    func test_list_tasks_showsIDScheduleNextRunAndPrompt() async throws {
        let tomorrow = clock.now.addingTimeInterval(86_400)
        let oneShot = ScheduledTask(prompt: "One  \n shot with plenty of words", schedule: .oneShot(fireAt: tomorrow))
        let recurring = ScheduledTask(
            prompt: "Recurring", schedule: .cron(expression: "0 9 * * *"),
            createdAt: clock.now.addingTimeInterval(-86_400), lastRunDate: clock.now.addingTimeInterval(-3_600)
        )
        let finished = ScheduledTask(prompt: "Done", schedule: .oneShot(fireAt: clock.now), lastRunDate: clock.now)
        try await store.save(oneShot)
        try await store.save(recurring)
        try await store.save(finished)

        let result = try await list.execute(arguments: "{}")

        let lines = result.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].contains(oneShot.id.uuidString))
        XCTAssertTrue(lines[0].contains("One shot with plenty of words"))
        XCTAssertTrue(lines[0].contains(localDateText(tomorrow)))
        XCTAssertTrue(lines[1].contains("'0 9 * * *'"))
        let nextNine = try XCTUnwrap(try CronExpression("0 9 * * *").nextFireDate(after: clock.now))
        XCTAssertGreaterThan(nextNine, clock.now)
        XCTAssertTrue(lines[1].contains(String(localized: "next run \(localDateText(nextNine))")))
        let lastRun = localDateText(clock.now.addingTimeInterval(-3_600))
        XCTAssertTrue(lines[1].contains(String(localized: "last run \(lastRun)")))
        XCTAssertTrue(lines[2].contains(String(localized: "finished")))
    }

    // MARK: - cron_delete

    func test_delete_existingTask_removesItAndCancelsItsRun() async throws {
        let scheduler = MockScheduledTaskCancelling()
        let task = ScheduledTask(prompt: "Go", schedule: .cron(expression: "0 9 * * *"))
        try await store.save(task)

        let result = try await CronDeleteTool(store: store, scheduler: scheduler)
            .execute(arguments: arguments(["task_id": task.id.uuidString]))

        let remaining = try await store.tasks()
        XCTAssertEqual(remaining, [])
        XCTAssertEqual(scheduler.cancelledTaskIDs, [task.id])
        XCTAssertEqual(result.text, String(localized: "Scheduled task \(task.id.uuidString) deleted."))
    }

    func test_delete_unknownTask_reportsWithoutThrowing() async throws {
        let id = UUID()

        let result = try await CronDeleteTool(store: store, scheduler: MockScheduledTaskCancelling())
            .execute(arguments: arguments(["task_id": id.uuidString]))

        XCTAssertEqual(result.text, String(localized: "No scheduled task with ID \(id.uuidString)."))
    }

    func test_delete_invalidTaskID_throws() async {
        let tool = CronDeleteTool(store: store, scheduler: MockScheduledTaskCancelling())

        do {
            _ = try await tool.execute(arguments: arguments(["task_id": "nope"]))
            XCTFail("Expected an error")
        } catch {}
        XCTAssertThrowsError(try tool.validateForAuthorization(arguments: "{}"))
    }
}

// MARK: - Support

@MainActor
final class MockScheduledTaskCancelling: ScheduledTaskCancelling {
    private(set) var cancelledTaskIDs: [UUID] = []

    func cancelRun(taskID: UUID) {
        cancelledTaskIDs.append(taskID)
    }
}

/// Safety: Only read or written from serialized @MainActor test methods.
final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}
