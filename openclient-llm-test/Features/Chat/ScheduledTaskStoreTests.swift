//
//  ScheduledTaskStoreTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class ScheduledTaskStoreTests: XCTestCase {
    private var fileURL: URL!

    override func setUp() async throws {
        try await super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScheduledTaskStoreTests-\(UUID().uuidString).json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: fileURL)
        fileURL = nil
        try await super.tearDown()
    }

    func test_tasks_missingFile_returnsEmpty() async throws {
        let store = ScheduledTaskStore(fileURL: fileURL)

        let tasks = try await store.tasks()

        XCTAssertEqual(tasks, [])
    }

    func test_save_newAndExistingTasks_upsertsAndPersistsAcrossInstances() async throws {
        let store = ScheduledTaskStore(fileURL: fileURL)
        let task = ScheduledTask(prompt: "First", schedule: .cron(expression: "0 9 * * *"))
        try await store.save(task)
        try await store.save(ScheduledTask(prompt: "Other", schedule: .cron(expression: "0 9 * * *")))

        var updated = task
        updated.lastRunDate = Date(timeIntervalSince1970: 1_800_000_000)
        try await store.save(updated)

        let reloaded = try await ScheduledTaskStore(fileURL: fileURL).tasks()
        XCTAssertEqual(reloaded.count, 2)
        XCTAssertEqual(reloaded.first { $0.id == task.id }?.lastRunDate, updated.lastRunDate)
    }

    func test_delete_existingTask_removesItFromDisk() async throws {
        let store = ScheduledTaskStore(fileURL: fileURL)
        let task = ScheduledTask(prompt: "First", schedule: .oneShot(fireAt: Date()))
        try await store.save(task)

        let deleted = try await store.delete(id: task.id)
        let missing = try await store.delete(id: task.id)

        XCTAssertTrue(deleted)
        XCTAssertFalse(missing)
        let tasks = try await store.tasks()
        XCTAssertEqual(tasks, [])
    }

    func test_tasks_corruptFile_throwsInsteadOfDroppingData() async throws {
        try Data("not json".utf8).write(to: fileURL)

        do {
            _ = try await ScheduledTaskStore(fileURL: fileURL).tasks()
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error is ScheduledTaskStoreError)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }
}
